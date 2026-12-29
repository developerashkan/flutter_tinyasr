import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'catalog.dart';
import 'platform.dart';
import 'types.dart';

/// Reports how many bytes of a download have arrived.
typedef TinyAsrProgress = void Function(int received, int total);

/// Downloads models once and keeps them on the device.
///
/// Every file is checked against the SHA-256 in [TinyAsrModels] before it is used, whatever server it came from.
class TinyAsrModelStore {
  /// [directory] defaults to a folder in the app's support directory. [mirrors] are tried before the official servers.
  /// A mirror serves gzip files such as `<mirror>/fa.tzf.gz`.
  TinyAsrModelStore({this.directory, this.mirrors = const []});

  final String? directory;
  final List<Uri> mirrors;
  Directory? _opened;

  static final Map<String, _Download> _running = {};

  static final List<Uri> _official = [
    Uri.parse('https://huggingface.co/TelegramMessenger/TinyASR/resolve/$_huggingFaceRevision/models/'),
    Uri.parse('https://raw.githubusercontent.com/dkaraush/tinyasr/${TinyAsrModels.revision}/models/'),
  ];

  // Holds the same models as TinyAsrModels.revision on GitHub.
  static const _huggingFaceRevision = '72d3693c9cebc8e41cdcf687e4d3c7f7dab0c92e';

  Future<Directory> _open() async {
    final opened = _opened;
    if (opened != null) return opened;
    final path = directory ?? '${(await getApplicationSupportDirectory()).path}/flutter_tinyasr';
    final created = await Directory(path).create(recursive: true);
    if (directory == null) await excludeFromBackup(path);
    return _opened = created;
  }

  // The checksum in the name keeps a model apart from the one an older version of this package installed.
  String _fileName(TinyAsrModel model) => '${model.sha256.substring(0, 12)}-${model.name}';

  Future<File> _file(TinyAsrModel model) async => File('${(await _open()).path}/${_fileName(model)}');

  Future<bool> isInstalled(TinyAsrModel model) async {
    final file = await _file(model);
    return file.existsSync() && file.lengthSync() == model.size;
  }

  /// Returns the path of [model], downloading it if needed. An interrupted download continues where it stopped.
  Future<String> obtain(TinyAsrModel model, {TinyAsrProgress? onProgress, TinyAsrCancelToken? cancelToken}) async {
    final file = await _file(model);
    while (true) {
      cancelToken?.throwIfCancelled();
      if (await isInstalled(model)) return file.path;
      // Callers that want the same file share one download.
      var download = _running[file.path];
      if (download != null && download.token.isCancelled) {
        await download.ended;
        continue;
      }
      if (download == null) {
        download = _running[file.path] = _Download();
        unawaited(download.run((d) => _install(model, file, d), whenEnded: () => _running.remove(file.path)));
      }
      await download.join(onProgress, cancelToken);
    }
  }

  /// Deletes [model] from the device.
  Future<void> delete(TinyAsrModel model) async => _deleteFiles(await _file(model), model);

  Future<void> _install(TinyAsrModel model, File file, _Download download) async {
    final errors = <Object>[];
    for (final base in [...mirrors, ..._official]) {
      final folder = base.path.endsWith('/') ? base : base.replace(path: '${base.path}/');
      final url = folder.resolve('${model.name}.gz');
      // Servers may compress the same model differently, so each has a partial file of its own.
      final part = File('${file.path}.${sha1.convert(utf8.encode('$url')).toString().substring(0, 8)}.part');
      try {
        await _fetch(url, part.path, model, download);
        download.token.throwIfCancelled();
        await _unpack(base.host, part.path, file.path, model.size, model.sha256);
        _deleteFiles(file, model, except: file.path);
        return;
      } on TinyAsrDownloadException catch (e) {
        errors.add(e.message);
      } on IOException catch (e) {
        errors.add(e);
      }
      download.token.throwIfCancelled();
    }
    throw TinyAsrDownloadException('Could not download ${model.name}: ${errors.join('; ')}');
  }

  /// Downloads in an isolate of its own: on the UI thread, every block would wait for the screen to be drawn.
  static Future<void> _fetch(Uri url, String part, TinyAsrModel model, _Download download) async {
    final messages = ReceivePort();
    SendPort? worker;
    void cancel() => worker?.send(null);
    messages.listen((message) {
      if (message is SendPort) {
        worker = message;
        if (download.token.isCancelled) cancel();
      } else if (message is (int, int)) {
        download.report(message.$1, message.$2);
      }
    });
    download.token.addListener(cancel);
    try {
      await _runFetch(url, part, model.size, model.downloadSize, messages.sendPort);
    } finally {
      download.token.removeListener(cancel);
      messages.close();
    }
  }

  // A function of its own, because the closure is sent to the isolate with every variable around it.
  static Future<void> _runFetch(Uri url, String part, int size, int estimate, SendPort messages) =>
      Isolate.run(() => _fetchHere(url, File(part), size, estimate, messages));

  static Future<void> _fetchHere(Uri url, File part, int size, int estimate, SendPort messages) async {
    var received = part.existsSync() ? part.lengthSync() : 0;
    final limit = size * 2; // no honest server comes near this
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..autoUncompress = false;
    final cancel = ReceivePort()..listen((_) => client.close(force: true));
    messages.send(cancel.sendPort);
    final sinceReport = Stopwatch()..start();
    IOSink? sink;
    try {
      final request = await client.getUrl(url);
      if (received > 0) request.headers.set(HttpHeaders.rangeHeader, 'bytes=$received-');
      final response = await request.close().timeout(const Duration(seconds: 30));
      final status = response.statusCode;
      if (status == HttpStatus.requestedRangeNotSatisfiable) return; // all of it had arrived before
      if (status != HttpStatus.ok && status != HttpStatus.partialContent) {
        throw TinyAsrDownloadException('${url.host} answered $status');
      }
      final resumes = status == HttpStatus.partialContent;
      if (!resumes) received = 0;
      final total = response.contentLength < 0 ? estimate : received + response.contentLength;
      messages.send((received, total));
      sink = part.openWrite(mode: resumes ? FileMode.append : FileMode.write);
      final body = response.timeout(const Duration(seconds: 30)).map((bytes) {
        received += bytes.length;
        if (received > limit) throw TinyAsrDownloadException('${url.host} sent far more than expected');
        if (received == total || sinceReport.elapsedMilliseconds >= 50) {
          messages.send((received, total));
          sinceReport.reset();
        }
        return bytes;
      });
      await sink.addStream(body); // waits for the disk, so that a fast network does not fill the memory
    } on IOException catch (e) {
      throw TinyAsrDownloadException('$e'); // the original may hold a socket, which cannot leave this isolate
    } on TimeoutException {
      throw TinyAsrDownloadException('${url.host} stopped answering');
    } finally {
      await _close(sink);
      client.close(force: true);
      cancel.close();
      if (received > limit) part.deleteSync();
    }
  }

  /// Unpacks and checks off the UI thread. The final name appears only once the content is known to be right.
  static Future<void> _unpack(String host, String part, String target, int size, String hash) => Isolate.run(() async {
    final temporary = File('$target.tmp');
    final sink = temporary.openWrite();
    Digest? digest;
    final hashing = sha256.startChunkedConversion(ChunkedConversionSink.withCallback((all) => digest = all.single));
    var written = 0;
    try {
      await sink.addStream(
        File(part).openRead().transform(gzip.decoder).map((bytes) {
          written += bytes.length;
          if (written > size) throw const FormatException('too long');
          hashing.add(bytes);
          return bytes;
        }),
      );
      await sink.close();
      hashing.close();
      if ('$digest' != hash) throw const FormatException('wrong checksum');
      temporary.renameSync(target);
    } on FormatException catch (e) {
      await _close(sink);
      temporary.deleteSync();
      File(part).deleteSync();
      throw TinyAsrDownloadException('$host sent a file that is not the model (${e.message})');
    }
  });

  /// Closes a file that may have failed already. The checksum decides whether it is complete.
  static Future<void> _close(IOSink? sink) async => sink?.close().then((_) {}, onError: (_) {});

  /// Deletes every version of [model], and partial files.
  static void _deleteFiles(File file, TinyAsrModel model, {String? except}) {
    final pattern = RegExp('^[0-9a-f]{12}-${RegExp.escape(model.name)}(\\.[0-9a-f]{8}\\.part|\\.tmp)?\$');
    for (final other in file.parent.listSync().whereType<File>()) {
      if (other.path != except && pattern.hasMatch(other.uri.pathSegments.last)) other.deleteSync();
    }
  }
}

/// One download with any number of callers waiting. It stops when all of them have cancelled.
class _Download {
  final token = TinyAsrCancelToken();
  final _finished = Completer<void>();
  final List<TinyAsrProgress> _listeners = [];
  int _waiting = 0;

  /// Completes when the download is over, however it went.
  Future<void> get ended => _finished.future.then((_) {}, onError: (_) {});

  Future<void> run(Future<void> Function(_Download) work, {required void Function() whenEnded}) async {
    _finished.future.ignore(); // everyone waiting may have cancelled
    try {
      await work(this);
      whenEnded();
      _finished.complete();
    } catch (error, stack) {
      whenEnded();
      _finished.completeError(token.isCancelled ? const TinyAsrCancelled() : error, stack);
    }
  }

  void report(int received, int total) {
    for (final listener in _listeners.toList()) {
      listener(received, total);
    }
  }

  Future<void> join(TinyAsrProgress? onProgress, TinyAsrCancelToken? cancelToken) async {
    final cancelled = Completer<void>();
    void onCancel() => cancelled.completeError(const TinyAsrCancelled());
    _waiting++;
    if (onProgress != null) _listeners.add(onProgress);
    cancelToken?.addListener(onCancel);
    try {
      await Future.any([_finished.future, cancelled.future]);
    } finally {
      cancelToken?.removeListener(onCancel);
      _listeners.remove(onProgress);
      if (--_waiting == 0 && !_finished.isCompleted) token.cancel();
    }
  }
}
