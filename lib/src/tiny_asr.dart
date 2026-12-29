import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'catalog.dart';
import 'engine.dart' as engine;
import 'engine.dart' show TinyAsrEngine, TinyAsrSession;
import 'microphone.dart';
import 'model_store.dart';
import 'types.dart';

/// What a [TinyAsr] is doing.
enum TinyAsrStatus {
  /// The model is not loaded yet.
  idle,

  /// Downloading or loading the model. See [TinyAsr.downloadProgress].
  preparing,

  /// Loaded and waiting.
  ready,

  /// Recognizing the microphone.
  listening,

  /// Recognizing the last words after [TinyAsr.stop].
  finishing,
}

/// Speech to text on the device, from the microphone or from a file.
///
/// ```dart
/// final asr = TinyAsr(language: 'en');
/// await asr.start();                     // downloads the model the first time, asks for the microphone
/// ListenableBuilder(listenable: asr, builder: (_, _) => Text(asr.text));
/// final transcript = await asr.stop();
/// ```
class TinyAsr extends ChangeNotifier {
  /// [language] is a code such as `fa`, `en` or `zh-Hant`. See [TinyAsrModels.languages].
  ///
  /// With [paragraphs], long text is split into lines and paragraphs. This needs a further download of 0.7 MB.
  TinyAsr({
    required String language,
    this.paragraphs = false,
    this.context,
    this.lowCpu = false,
    this.threads,
    TinyAsrModelStore? store,
  }) : store = store ?? TinyAsrModelStore(),
       _language = _resolve(language);

  final TinyAsrModelStore store;
  final bool paragraphs;

  /// Names and terms to prefer. Used from the next [start] or [transcribeFile].
  TinyAsrContext? context;

  /// Does less work for the text shown while speaking.
  final bool lowCpu;

  /// Threads for recognition, or null to let the package choose.
  final int? threads;

  String _language;
  TinyAsrStatus _status = TinyAsrStatus.idle;
  double? _downloadProgress;
  TinyAsrLiveText _live = TinyAsrLiveText();
  final ValueNotifier<double> _level = ValueNotifier(0);

  Future<TinyAsrEngine>? _engine;
  TinyAsrCancelToken _preparing = TinyAsrCancelToken();
  _Listening? _listening;
  Object? _error;
  bool _disposed = false;

  /// The language code in use.
  String get language => _language;

  /// The model for [language].
  TinyAsrModel get model => TinyAsrModels.forLanguage(_language);

  TinyAsrStatus get status => _status;

  bool get isListening => _status == TinyAsrStatus.listening;

  /// From 0 to 1 during a download, otherwise null.
  double? get downloadProgress => _downloadProgress;

  /// Everything recognized since [start], including words that may still change.
  String get text => _live.text;

  /// Words that will not change any more.
  List<TinyAsrWord> get words => _live.words;

  /// Words still being decided. Show them in a lighter color, for example.
  List<TinyAsrWord> get partialWords => _live.partialWords;

  /// What ended the last [start] early, such as a microphone that was taken away. Null when all went well.
  Object? get error => _error;

  /// Loudness of the microphone from 0 to 1, for an animation.
  ValueListenable<double> get level => _level;

  /// Whether everything needed is on the device already.
  Future<bool> get isDownloaded async {
    for (final model in _files) {
      if (!await store.isInstalled(model)) return false;
    }
    return true;
  }

  List<TinyAsrModel> get _files => [TinyAsrModels.voiceActivity, model, if (paragraphs) TinyAsrModels.paragraphs];

  /// Downloads the model if needed, and loads it. [start] and [transcribeFile] do this too.
  ///
  /// [cancelToken] stops the download for everyone waiting for it. The next call continues where it stopped.
  Future<void> prepare({TinyAsrCancelToken? cancelToken}) => _prepare(cancelToken);

  Future<TinyAsrEngine> _prepare([TinyAsrCancelToken? cancelToken]) async {
    _checkUsable();
    cancelToken?.throwIfCancelled();
    final loading = _engine ??= _load();
    final token = _preparing;
    cancelToken?.addListener(token.cancel);
    try {
      return await loading;
    } finally {
      cancelToken?.removeListener(token.cancel);
    }
  }

  Future<TinyAsrEngine> _load() async {
    final token = _preparing = TinyAsrCancelToken();
    _update(TinyAsrStatus.preparing);
    try {
      final files = _files;
      final total = files.fold(0, (sum, file) => sum + file.downloadSize);
      final paths = <String>[];
      var finished = 0;
      for (final file in files) {
        final path = await store.obtain(
          file,
          cancelToken: token,
          onProgress: (received, _) {
            final progress = (finished + received) / total;
            // Every block of the download would be far more often than a screen can show.
            if (progress - (_downloadProgress ?? -1) < 0.005 && progress < 1) return;
            _downloadProgress = progress;
            _notify();
          },
        );
        paths.add(path);
        finished += file.downloadSize;
      }
      _downloadProgress = null;
      final loaded = await TinyAsrEngine.load(
        vadPath: paths[0],
        modelPath: paths[1],
        paragraphsPath: paths.elementAtOrNull(2),
        threads: threads,
      );
      if (token.isCancelled) {
        await loaded.dispose();
        throw const TinyAsrCancelled();
      }
      _update(TinyAsrStatus.ready);
      return loaded;
    } catch (_) {
      if (identical(token, _preparing)) {
        _engine = null; // the next call tries again
        _downloadProgress = null;
        _update(TinyAsrStatus.idle);
      }
      rethrow;
    }
  }

  /// Starts listening. Asks for the microphone, and downloads and loads the model if that has not happened yet.
  ///
  /// Throws [TinyAsrPermissionException] when the user refuses, [TinyAsrDownloadException] when the model cannot be
  /// downloaded, and [TinyAsrAudioException] when there is no working microphone. Returns without listening when [stop]
  /// is called first. [audio] replaces the microphone with 16 kHz mono samples from elsewhere.
  Future<void> start({Stream<Float32List>? audio}) async {
    _checkUsable();
    if (_listening != null) throw StateError('This TinyAsr is listening already.');
    final listening = _listening = _Listening();
    bool isStopped() => !identical(_listening, listening);
    void fail(Object error) {
      if (isStopped()) return;
      _error ??= error;
      stop().ignore();
    }

    _error = null;
    try {
      final microphone = audio == null ? listening.microphone = Microphone() : null;
      if (microphone != null && !await microphone.requestPermission()) throw const TinyAsrPermissionException();
      if (isStopped()) return;
      final loaded = await _prepare();
      if (isStopped()) return;
      final session = listening.session = await loaded.startSession(_language, context: context, lowCpu: lowCpu);
      final samples = audio ?? await microphone!.open();
      if (isStopped()) return;
      _live = TinyAsrLiveText();
      session.events.listen((event) {
        if (isStopped()) return;
        _live.add(event);
        _notify();
      }, onError: fail);
      listening.audio = samples.listen(
        (block) {
          session.push(block);
          if (!_disposed) _level.value = _loudness(block);
        },
        onError: fail,
        onDone: () {
          listening.audioEnded.complete();
          if (!isStopped()) stop().ignore();
        },
      );
      _update(TinyAsrStatus.listening);
    } finally {
      if (listening.audio == null) {
        if (!isStopped()) _listening = null;
        await listening.session?.cancel();
        await listening.microphone?.dispose();
      }
    }
  }

  /// Stops listening and returns everything recognized since [start], also when an [error] ended it early.
  Future<TinyAsrTranscript> stop() async {
    final listening = _listening;
    if (listening != null) {
      if (listening.audio == null) {
        _listening = null; // start() sees this and does not open the microphone
      } else {
        await (listening.stopping ??= _finish(listening));
      }
    }
    return TinyAsrTranscript(words, language: _language);
  }

  Future<void> _finish(_Listening listening) async {
    _update(TinyAsrStatus.finishing);
    try {
      final microphone = listening.microphone;
      if (microphone != null) {
        // The recorder still delivers the sound of the last moment.
        await microphone.close();
        await listening.audioEnded.future.timeout(const Duration(seconds: 1), onTimeout: () {});
      }
      await listening.audio!.cancel();
      await listening.session!.finish();
    } catch (error) {
      _error ??= error;
    } finally {
      await listening.microphone?.dispose();
      _listening = null;
      if (!_disposed) _level.value = 0;
      _update(TinyAsrStatus.ready);
    }
  }

  /// Transcribes a recording.
  ///
  /// PCM WAV works everywhere. Android, iOS and macOS also read what the system can decode, such as M4A and MP3.
  Future<TinyAsrTranscript> transcribeFile(
    String path, {
    void Function(double progress)? onProgress,
    TinyAsrCancelToken? cancelToken,
  }) async {
    final loaded = await _prepare(cancelToken);
    return loaded.transcribeFile(
      path,
      language: _language,
      context: context,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  /// Changes the language. The next [prepare] or [start] loads its model if it is a different one.
  Future<void> setLanguage(String language) async {
    _checkUsable();
    if (_listening != null) throw StateError('Stop listening before changing the language.');
    final code = _resolve(language);
    final sameModel = TinyAsrModels.forLanguage(code).name == model.name;
    _language = code;
    if (sameModel) return _notify();
    await _unload();
  }

  Future<void> _unload() async {
    final loading = _engine;
    _engine = null;
    _preparing.cancel();
    _downloadProgress = null;
    _update(TinyAsrStatus.idle);
    try {
      await (await loading)?.dispose();
    } catch (_) {
      // It never loaded: whoever asked for it has the error.
    }
  }

  /// Finds which of [candidates] is spoken in the first minute of a recording. Returns null when there is no speech.
  ///
  /// The fewer candidates, the better the answer. Downloads a model of 4 MB the first time.
  static Future<TinyAsrDetectedLanguage?> detectLanguage(
    String path, {
    List<String> candidates = const [],
    TinyAsrModelStore? store,
  }) async {
    final models = store ?? TinyAsrModelStore();
    final found = await engine.detectLanguage(
      path,
      modelPath: await models.obtain(TinyAsrModels.languageId),
      vadPath: await models.obtain(TinyAsrModels.voiceActivity),
      candidates: candidates.map(_resolve).toList(),
    );
    if (found == null) return null;
    return TinyAsrDetectedLanguage(TinyAsrModels.resolve(found.language) ?? found.language, found.probability);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final listening = _listening;
    unawaited(() async {
      if (listening != null) await stop().then((_) {}, onError: (_) {});
      await _unload();
    }());
    _level.dispose();
    super.dispose();
  }

  void _checkUsable() {
    if (_disposed) throw StateError('This TinyAsr was disposed.');
  }

  void _update(TinyAsrStatus status) {
    _status = status;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  static String _resolve(String language) =>
      TinyAsrModels.resolve(language) ??
      (throw TinyAsrException('Language "$language" is not supported. See TinyAsrModels.languages.'));

  static double _loudness(Float32List samples) {
    if (samples.isEmpty) return 0;
    var sum = 0.0;
    for (final sample in samples) {
      sum += sample * sample;
    }
    final decibels = 10 * math.log(sum / samples.length + 1e-10) / math.ln10;
    return ((decibels + 60) / 50).clamp(0.0, 1.0); // -60 dB is a quiet room, -10 dB loud speech
  }
}

/// One stretch of live recognition, from [TinyAsr.start] to [TinyAsr.stop].
class _Listening {
  final audioEnded = Completer<void>();
  Microphone? microphone;
  TinyAsrSession? session;
  StreamSubscription<Float32List>? audio;
  Future<void>? stopping;
}
