import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tinyasr/flutter_tinyasr.dart';

void main() {
  final random = math.Random(1);
  final raw = Uint8List.fromList(List.generate(300000, (_) => random.nextInt(256)));
  final packed = Uint8List.fromList(gzip.encode(raw));
  final model = TinyAsrModel(
    'test.tzf',
    languages: const ['en'],
    downloadSize: packed.length,
    size: raw.length,
    sha256: '${sha256.convert(raw)}',
  );

  late Directory dir;
  late HttpServer server;
  late List<String?> ranges;
  late FutureOr<void> Function(HttpRequest) answer;

  Future<void> serve(HttpRequest request, Uint8List body) async {
    final range = request.headers.value('range');
    final from = range == null ? 0 : int.parse(range.substring(6, range.length - 1));
    if (from > 0) request.response.statusCode = HttpStatus.partialContent;
    request.response.contentLength = body.length - from;
    request.response.add(Uint8List.sublistView(body, from));
    await request.response.close();
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('store_test');
    ranges = [];
    answer = (request) => serve(request, packed);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      ranges.add(request.headers.value('range'));
      expect(request.uri.path, anyOf('/m/test.tzf.gz', '/other/test.tzf.gz'));
      try {
        await answer(request);
      } on Object {
        // The client went away.
      }
    });
  });

  tearDown(() async {
    await server.close(force: true);
    dir.deleteSync(recursive: true);
  });

  Uri at(String path) => Uri.parse('http://127.0.0.1:${server.port}/$path');
  TinyAsrModelStore store([List<String> mirrors = const ['m']]) =>
      TinyAsrModelStore(directory: dir.path, mirrors: mirrors.map(at).toList());
  String partId(String mirror) => sha1.convert('${at('$mirror/test.tzf.gz')}'.codeUnits).toString().substring(0, 8);
  List<String> files() => [for (final f in dir.listSync()) f.uri.pathSegments.last];

  test('downloads, checks and unpacks once', () async {
    final progress = <int>[];
    expect(await store().isInstalled(model), isFalse);
    final path = await store().obtain(
      model,
      onProgress: (received, total) {
        expect(total, packed.length);
        progress.add(received);
      },
    );
    expect(File(path).readAsBytesSync(), raw);
    expect(progress.last, packed.length);
    expect(files(), [path.split('/').last], reason: 'no temporary files are left');
    expect(await store().isInstalled(model), isTrue);
    expect(await store().obtain(model), path);
    expect(ranges, hasLength(1));
    await store().delete(model);
    expect(files(), isEmpty);
  });

  test('continues an interrupted download', () async {
    var requests = 0;
    answer = (request) async {
      if (requests++ > 0) return serve(request, packed);
      final socket = await request.response.detachSocket(writeHeaders: false);
      socket.write('HTTP/1.1 200 OK\r\ncontent-length: ${packed.length}\r\n\r\n');
      socket.add(packed.sublist(0, 100000));
      await socket.flush();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      socket.destroy();
    };
    // The other server is asked from the start, because it may have compressed the file differently.
    final path = await store(['m', 'm']).obtain(model);
    expect(File(path).readAsBytesSync(), raw);
    expect(ranges, [null, 'bytes=100000-']);
  });

  test('takes a file that another server compressed differently', () async {
    final other = Uint8List.fromList(GZipCodec(level: 1, memLevel: 1).encode(raw));
    expect(other, isNot(packed));
    answer = (request) async {
      if (request.uri.path.startsWith('/other/')) return serve(request, other);
      final socket = await request.response.detachSocket(writeHeaders: false);
      socket.write('HTTP/1.1 200 OK\r\ncontent-length: ${packed.length}\r\n\r\n');
      socket.add(packed.sublist(0, 100000));
      await socket.flush();
      socket.destroy();
    };
    expect(File(await store(['m', 'other']).obtain(model)).readAsBytesSync(), raw);
    expect(ranges, [null, null]);
    expect(files(), hasLength(1), reason: 'partial files are gone');
  });

  test('uses a download that was complete but not unpacked', () async {
    final whole = store();
    var refuse = false;
    answer = (request) async {
      if (request.headers.value('range') == 'bytes=${packed.length}-') {
        refuse = true;
        request.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        return request.response.close();
      }
      return serve(request, packed);
    };
    final part = '${dir.path}/${model.sha256.substring(0, 12)}-test.tzf.${partId('m')}.part';
    File(part).writeAsBytesSync(packed);
    expect(File(await whole.obtain(model)).readAsBytesSync(), raw);
    expect(refuse, isTrue);
  });

  test('starts over when the server ignores the range', () async {
    File(
      '${dir.path}/${model.sha256.substring(0, 12)}-test.tzf.${partId('m')}.part',
    ).writeAsBytesSync(packed.sublist(0, 5000));
    answer = (request) async {
      request.response.add(packed);
      await request.response.close();
    };
    expect(File(await store().obtain(model)).readAsBytesSync(), raw);
  });

  test('never installs a file with wrong content, and tries the next server', () async {
    final wrong = Uint8List.fromList(packed)..[1000] ^= 1;
    answer = (request) => serve(request, request.uri.path.startsWith('/m/') ? wrong : packed);
    expect(File(await store(['m', 'other']).obtain(model)).readAsBytesSync(), raw);
    expect(ranges, [null, null]);
  });

  test('rejects a file that unpacks to more than expected', () async {
    final bomb = Uint8List.fromList(gzip.encode(Uint8List(50000000)));
    answer = (request) => serve(request, request.uri.path.startsWith('/m/') ? bomb : packed);
    expect(File(await store(['m', 'other']).obtain(model)).readAsBytesSync(), raw);
  });

  test('rejects more bytes than expected', () async {
    final long = Uint8List.fromList([...packed, ...packed, ...packed]);
    answer = (request) => serve(request, request.uri.path.startsWith('/m/') ? long : packed);
    expect(File(await store(['m', 'other']).obtain(model)).readAsBytesSync(), raw);
  });

  test('two callers share one download', () async {
    final both = await Future.wait([store().obtain(model), store().obtain(model)]);
    expect(both[0], both[1]);
    expect(ranges, hasLength(1));
  });

  group('cancelling', () {
    late Completer<void> halfSent, release;
    setUp(() {
      halfSent = Completer();
      release = Completer();
      answer = (request) async {
        if (request.headers.value('range') != null) return serve(request, packed);
        request.response
          ..bufferOutput = false
          ..contentLength = packed.length
          ..add(packed.sublist(0, 100000));
        await request.response.flush();
        halfSent.complete();
        await release.future;
        request.response.add(packed.sublist(100000));
        await request.response.close();
      };
    });

    test('stops at once, and the next call continues', () async {
      final token = TinyAsrCancelToken();
      final download = store().obtain(model, cancelToken: token);
      final expectation = expectLater(download, throwsA(isA<TinyAsrCancelled>()));
      await halfSent.future;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      token.cancel();
      await expectation;
      expect(File(await store().obtain(model)).readAsBytesSync(), raw);
      expect(ranges, hasLength(2));
      expect(ranges.last, isNotNull);
    });

    test('by one caller leaves the other', () async {
      final token = TinyAsrCancelToken();
      final cancelled = expectLater(store().obtain(model, cancelToken: token), throwsA(isA<TinyAsrCancelled>()));
      final kept = store().obtain(model);
      await halfSent.future;
      token.cancel();
      await cancelled;
      release.complete();
      expect(File(await kept).readAsBytesSync(), raw);
      expect(ranges, hasLength(1));
    });
  });

  test('removes the file of an older version', () async {
    File('${dir.path}/0123456789ab-test.tzf').writeAsStringSync('old');
    File('${dir.path}/0123456789ab-other.tzf').writeAsStringSync('another model');
    await store().obtain(model);
    expect(files(), unorderedEquals(['${model.sha256.substring(0, 12)}-test.tzf', '0123456789ab-other.tzf']));
  });
}
