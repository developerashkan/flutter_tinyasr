import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'audio.dart';
import 'bindings.dart' as native;
import 'platform.dart';
import 'types.dart';

part 'engine_worker.dart';

/// A loaded model, running in its own isolate so that recognition never blocks the UI.
///
/// Most apps want `TinyAsr`, which also downloads models and opens the microphone.
class TinyAsrEngine {
  TinyAsrEngine._(this._worker, Stream<Object?> replies, this._ports) {
    replies.listen(_onReply);
    _ports.last.listen((_) => _onExit());
  }

  final SendPort _worker;
  final List<ReceivePort> _ports;
  final Map<int, _Job> _jobs = HashMap();
  final Completer<void> _stopped = Completer();
  int _lastId = 0;
  bool _disposed = false;

  /// Loads a model from files, such as those from `TinyAsrModelStore`.
  ///
  /// [threads] defaults to 2 on phones and up to 4 on computers.
  static Future<TinyAsrEngine> load({
    required String modelPath,
    required String vadPath,
    String? paragraphsPath,
    int? threads,
  }) async {
    final isPhone = Platform.isAndroid || Platform.isIOS;
    final count = threads ?? math.min(isPhone ? 2 : 4, math.max(1, Platform.numberOfProcessors ~/ 2));
    final replies = ReceivePort();
    final exit = ReceivePort();
    final stream = replies.asBroadcastStream();
    final first = stream.first;
    await Isolate.spawn(
      _runWorker,
      _Setup(replies.sendPort, modelPath, vadPath, paragraphsPath, count),
      onExit: exit.sendPort,
      debugName: 'flutter_tinyasr',
    );
    final answer = await first;
    if (answer is SendPort) return TinyAsrEngine._(answer, stream, [replies, exit]);
    replies.close();
    exit.close();
    throw TinyAsrException('$answer');
  }

  /// Starts recognizing live audio in [language], a code the model declares.
  ///
  /// [lowCpu] trades some accuracy of the partial text for less work.
  Future<TinyAsrSession> startSession(String language, {TinyAsrContext? context, bool lowCpu = false}) async {
    final job = _SessionJob();
    final id = _add(job);
    _worker.send(_OpenSession(id, language, context, lowCpu));
    await job.ready.future;
    return TinyAsrSession._(this, id, job);
  }

  /// Transcribes 16 kHz mono samples.
  Future<TinyAsrTranscript> transcribe(
    Float32List samples, {
    required String language,
    TinyAsrContext? context,
    void Function(double progress)? onProgress,
    TinyAsrCancelToken? cancelToken,
  }) => _transcribe(samples, language, context, onProgress, cancelToken);

  /// Transcribes an audio file.
  ///
  /// PCM WAV works everywhere. Android, iOS and macOS also read what the system can decode, such as M4A and MP3.
  Future<TinyAsrTranscript> transcribeFile(
    String path, {
    required String language,
    TinyAsrContext? context,
    void Function(double progress)? onProgress,
    TinyAsrCancelToken? cancelToken,
  }) async {
    final (source, temporary) = await openAudio(path);
    try {
      return await _transcribe(source, language, context, onProgress, cancelToken);
    } finally {
      if (temporary != null && temporary.existsSync()) temporary.deleteSync();
    }
  }

  Future<TinyAsrTranscript> _transcribe(
    Object audio,
    String language,
    TinyAsrContext? context,
    void Function(double)? onProgress,
    TinyAsrCancelToken? cancelToken,
  ) async {
    cancelToken?.throwIfCancelled();
    final job = _FileJob(onProgress);
    final id = _add(job);
    void cancel() => _worker.send(_Close(id));
    _worker.send(_Transcribe(id, audio, language, context));
    cancelToken?.addListener(cancel);
    try {
      return TinyAsrTranscript(await job.result.future, language: language);
    } finally {
      cancelToken?.removeListener(cancel);
    }
  }

  /// Stops all work, which then throws [TinyAsrCancelled], and frees the model.
  Future<void> dispose() {
    if (!_disposed) {
      _disposed = true;
      _worker.send(const _Quit());
    }
    return _stopped.future;
  }

  int _add(_Job job) {
    if (_disposed) throw StateError('This TinyAsrEngine was disposed.');
    _jobs[++_lastId] = job;
    return _lastId;
  }

  void _onReply(Object? message) {
    if (message is! _Reply) return;
    final job = _jobs[message.id];
    if (job == null) return;
    if (message.isLast) _jobs.remove(message.id);
    job.onReply(message);
  }

  void _onExit() {
    _disposed = true;
    for (final MapEntry(key: id, value: job) in _jobs.entries.toList()) {
      job.onReply(_Failed(id, const TinyAsrCancelled()));
    }
    _jobs.clear();
    for (final port in _ports) {
      port.close();
    }
    _stopped.complete();
  }
}

/// Live recognition of one stretch of audio.
class TinyAsrSession {
  TinyAsrSession._(this._engine, this._id, this._job);

  final TinyAsrEngine _engine;
  final int _id;
  final _SessionJob _job;
  bool _open = true;

  /// What was recognized. Closes after [finish] or [cancel]. Events wait until someone listens.
  Stream<TinyAsrEvent> get events => _job.events.stream;

  /// Adds 16 kHz mono samples. Blocks of about 100 ms work well.
  void push(Float32List samples) {
    if (_open && !_engine._disposed) _engine._worker.send(_Push(_id, samples));
  }

  /// Recognizes what is left. The last words arrive in [events] before this completes.
  Future<void> finish() => _end(_Finish(_id));

  /// Drops what is left.
  Future<void> cancel() => _end(_Close(_id));

  Future<void> _end(Object command) {
    if (_open) {
      _open = false;
      if (!_engine._disposed) _engine._worker.send(command);
    }
    return _job.ended.future;
  }
}

sealed class _Job {
  void onReply(_Reply reply);
}

class _SessionJob extends _Job {
  final ready = Completer<void>();
  final ended = Completer<void>();
  final events = StreamController<TinyAsrEvent>();

  @override
  void onReply(_Reply reply) {
    switch (reply) {
      case _Opened():
        ready.complete();
      case _Events(events: final list):
        list.forEach(events.add);
      case _Done():
        _end();
      case _Failed(:final error):
        if (!ready.isCompleted) return ready.completeError(error);
        if (error is! TinyAsrCancelled) events.addError(error);
        _end();
      case _Words() || _Progress():
        break;
    }
  }

  void _end() {
    events.close();
    ended.complete();
  }
}

class _FileJob extends _Job {
  _FileJob(this.onProgress);

  final void Function(double)? onProgress;
  final List<TinyAsrWord> words = [];
  final result = Completer<List<TinyAsrWord>>();

  @override
  void onReply(_Reply reply) {
    switch (reply) {
      case _Words(words: final more):
        words.addAll(more);
      case _Progress(:final value):
        onProgress?.call(value);
      case _Done():
        result.complete(words);
      case _Failed(:final error):
        result.completeError(error);
      case _Opened() || _Events():
        break;
    }
  }
}

/// Finds which of [candidates] is spoken in the first minute of a recording. Returns null when there is no speech.
///
/// Without [candidates], every language the detector knows is considered.
Future<TinyAsrDetectedLanguage?> detectLanguage(
  String path, {
  required String modelPath,
  required String vadPath,
  List<String> candidates = const [],
}) async {
  final (source, temporary) = await openAudio(path);
  try {
    return await Isolate.run(() => _detect(source, modelPath, vadPath, candidates));
  } finally {
    if (temporary != null && temporary.existsSync()) temporary.deleteSync();
  }
}
