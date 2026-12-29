part of 'engine.dart';

// Runs in the worker isolate. Native objects never leave it.

class _Setup {
  const _Setup(this.replies, this.model, this.vad, this.paragraphs, this.threads);
  final SendPort replies;
  final String model, vad;
  final String? paragraphs;
  final int threads;
}

class _OpenSession {
  const _OpenSession(this.id, this.language, this.context, this.lowCpu);
  final int id;
  final String language;
  final TinyAsrContext? context;
  final bool lowCpu;
}

class _Push {
  const _Push(this.id, this.samples);
  final int id;
  final Float32List samples;
}

class _Finish {
  const _Finish(this.id);
  final int id;
}

class _Close {
  const _Close(this.id);
  final int id;
}

class _Transcribe {
  const _Transcribe(this.id, this.audio, this.language, this.context);
  final int id;
  final Object audio; // PcmSource or Float32List
  final String language;
  final TinyAsrContext? context;
}

class _Quit {
  const _Quit();
}

sealed class _Reply {
  const _Reply(this.id);
  final int id;
  bool get isLast => false;
}

class _Opened extends _Reply {
  const _Opened(super.id);
}

class _Events extends _Reply {
  const _Events(super.id, this.events);
  final List<TinyAsrEvent> events;
}

class _Words extends _Reply {
  const _Words(super.id, this.words);
  final List<TinyAsrWord> words;
}

class _Progress extends _Reply {
  const _Progress(super.id, this.value);
  final double value;
}

class _Done extends _Reply {
  const _Done(super.id);
  @override
  bool get isLast => true;
}

class _Failed extends _Reply {
  const _Failed(super.id, this.error);
  final Object error;
  @override
  bool get isLast => true;
}

void _runWorker(_Setup setup) {
  final Pointer<native.Models> models;
  try {
    models = _loadModels(setup);
  } on TinyAsrException catch (e) {
    return setup.replies.send(e.message);
  } catch (e) {
    return setup.replies.send('The recognition engine could not be started: $e');
  }
  final commands = ReceivePort();
  final worker = _Worker(models, setup.replies);
  commands.listen((command) {
    if (command is _Quit) {
      commands.close();
      worker.dispose();
    } else {
      worker.handle(command);
    }
  });
  setup.replies.send(commands.sendPort);
}

Pointer<native.Models> _loadModels(_Setup setup) => using((arena) {
  final error = arena<Char>(_errorSize);
  final models = native.loadFile(
    setup.model.toNativeUtf8(allocator: arena),
    setup.vad.toNativeUtf8(allocator: arena),
    error,
    _errorSize,
  );
  if (models == nullptr) throw TinyAsrException(_message(error));
  final paragraphs = setup.paragraphs;
  if (paragraphs != null) {
    final ok = native.setParagraphs(models, paragraphs.toNativeUtf8(allocator: arena), error, _errorSize);
    if (ok != 1) {
      native.freeModels(models);
      throw TinyAsrException(_message(error));
    }
  }
  native.setThreads(models, setup.threads);
  return models;
});

const _errorSize = 512;

String _message(Pointer<Char> error) => error.cast<Utf8>().toDartString();

class _Worker {
  _Worker(this._models, this._replies);

  final Pointer<native.Models> _models;
  final SendPort _replies;
  final Map<int, Pointer<native.Session>> _sessions = {};
  final Set<int> _files = {};
  final _pcm = _PcmBuffer();
  bool _quitting = false;

  void handle(Object? command) {
    switch (command) {
      case _OpenSession(:final id):
        _guard(id, () {
          _sessions[id] = _openSession(command);
          _replies.send(_Opened(id));
        });
      case _Push(:final id, :final samples):
        final session = _sessions[id];
        if (session == null || samples.isEmpty) return;
        _guard(id, () => _sendEvents(id, native.sessionPush(session, _pcm.fill(samples), samples.length)));
      case _Finish(:final id):
        final session = _sessions[id];
        if (session == null) return;
        _guard(id, () {
          _sendEvents(id, native.sessionFinish(session));
          _closeSession(id);
          _replies.send(_Done(id));
        });
      case _Close(:final id):
        _files.remove(id); // the loop in _transcribe sees this and stops
        if (_sessions.containsKey(id)) {
          _closeSession(id);
          _replies.send(_Done(id));
        }
      case _Transcribe():
        _files.add(command.id);
        unawaited(_transcribe(command));
    }
  }

  void _guard(int id, void Function() body) {
    try {
      body();
    } catch (e) {
      _closeSession(id);
      _replies.send(_Failed(id, e is TinyAsrException ? e : TinyAsrException('$e')));
    }
  }

  void _closeSession(int id) {
    final session = _sessions.remove(id);
    if (session != null) native.sessionFree(session);
  }

  Pointer<native.Session> _openSession(_OpenSession command) => using((arena) {
    final error = arena<Char>(_errorSize);
    final session = native.sessionNew(
      _models,
      command.language.toNativeUtf8(allocator: arena),
      nullptr,
      0,
      command.lowCpu ? 1 : 0,
      error,
      _errorSize,
    );
    if (session == nullptr) throw _refused(command.language, error);
    final context = command.context;
    if (context != null) {
      native.sessionSetContext(
        session,
        _optional(context.title, arena),
        _optional(context.description, arena),
        _optional(context.caption, arena),
        context.strength,
      );
    }
    return session;
  });

  void _sendEvents(int id, Pointer<Utf8> json) {
    if (json == nullptr) return;
    final events = _parseEvents(json.toDartString());
    if (events.isNotEmpty) _replies.send(_Events(id, events));
  }

  Future<void> _transcribe(_Transcribe command) async {
    final id = command.id;
    Pointer<native.FileJob> file = nullptr;
    try {
      file = _openFile(command);
      final audio = command.audio;
      final blocks = audio is PcmSource ? audio.blocks() : _split(audio as Float32List);
      for (final (samples, progress) in blocks) {
        if (samples.isNotEmpty) native.filePush(file, _pcm.fill(samples), samples.length);
        await _drain(file, id);
        _replies.send(_Progress(id, progress));
      }
      native.fileFinish(file);
      await _drain(file, id);
      _replies.send(_Done(id));
    } catch (e) {
      _replies.send(_Failed(id, e is TinyAsrException ? e : TinyAsrException('$e')));
    } finally {
      native.fileFree(file);
      _files.remove(id);
      if (_quitting && _files.isEmpty) _free();
    }
  }

  Future<void> _drain(Pointer<native.FileJob> file, int id) async {
    while (true) {
      // Lets live sessions and cancel requests through between two pieces.
      await Future<void>.delayed(Duration.zero);
      if (!_files.contains(id)) throw const TinyAsrCancelled();
      final json = native.fileNext(file);
      if (json == nullptr) return;
      final words = _parseWords(jsonDecode(json.toDartString()));
      if (words.isNotEmpty) _replies.send(_Words(id, words));
    }
  }

  Pointer<native.FileJob> _openFile(_Transcribe command) => using((arena) {
    final error = arena<Char>(_errorSize);
    final language = command.language.toNativeUtf8(allocator: arena);
    final file = native.fileNew(_models, language, 0, error, _errorSize);
    if (file == nullptr) throw _refused(command.language, error);
    final context = command.context;
    if (context != null) {
      native.fileSetContext(
        file,
        _optional(context.title, arena),
        _optional(context.description, arena),
        _optional(context.caption, arena),
        context.strength,
      );
    }
    return file;
  });

  static TinyAsrException _refused(String language, Pointer<Char> error) =>
      TinyAsrException('This model cannot recognize "$language". The engine says: ${_message(error)}');

  static Iterable<(Float32List, double)> _split(Float32List samples) sync* {
    const size = TinyAsrAudio.sampleRate * 5;
    for (var start = 0; start < samples.length; start += size) {
      final end = math.min(start + size, samples.length);
      yield (Float32List.sublistView(samples, start, end), end / samples.length);
    }
  }

  static Pointer<Utf8> _optional(String? text, Allocator allocator) =>
      text == null || text.isEmpty ? nullptr : text.toNativeUtf8(allocator: allocator);

  void dispose() {
    _quitting = true;
    _sessions.keys.toList().forEach(_closeSession);
    // A running transcription still uses the model: it stops at its next step and then frees it.
    if (_files.isEmpty) return _free();
    _files.clear();
  }

  bool _freed = false;

  void _free() {
    if (_freed) return;
    _freed = true;
    native.freeModels(_models);
    _pcm.free();
  }
}

/// Native memory for the samples of one call, kept between calls.
class _PcmBuffer {
  Pointer<Float> _pointer = nullptr;
  int _capacity = 0;

  Pointer<Float> fill(Float32List samples) {
    if (samples.length > _capacity) {
      free();
      _pointer = malloc<Float>(samples.length);
      _capacity = samples.length;
    }
    _pointer.asTypedList(samples.length).setAll(0, samples);
    return _pointer;
  }

  void free() {
    if (_pointer != nullptr) malloc.free(_pointer);
    _pointer = nullptr;
    _capacity = 0;
  }
}

List<TinyAsrEvent> _parseEvents(String json) => [
  for (final event in jsonDecode(json) as List)
    ?switch (event) {
      {'type': 'commit', 'words': final List<Object?> words} => TinyAsrCommit(_parseWords(words)),
      {'type': 'replace', 'words': final List<Object?> words} => TinyAsrReplace(_parseWords(words)),
      {'type': 'partial', 'open': final List<Object?> open, 'tail': final List<Object?> tail} => TinyAsrPartial(
        _parseWords(open.followedBy(tail)),
      ),
      {'type': 'eou', 'at': final num at, 'p': final num p} => TinyAsrPause(_seconds(at), p.toDouble()),
      _ => null, // an event type added by a later engine
    },
];

List<TinyAsrWord> _parseWords(Object? words) => [
  for (final word in words! as Iterable)
    TinyAsrWord(
      (word as Map)['text'] as String,
      _seconds(word['start'] as num),
      _seconds(word['end'] as num),
      joined: word['join'] == true,
    ),
];

Duration _seconds(num seconds) => Duration(milliseconds: (seconds * 1000).round());

TinyAsrDetectedLanguage? _detect(PcmSource source, String modelPath, String vadPath, List<String> candidates) {
  final blocks = [for (final (samples, _) in source.blocks(seconds: 10).take(6)) samples];
  final count = blocks.fold(0, (sum, block) => sum + block.length);
  return using((arena) {
    Pointer<Uint8> copy(Uint8List bytes) => arena<Uint8>(bytes.length)..asTypedList(bytes.length).setAll(0, bytes);
    final model = File(modelPath).readAsBytesSync();
    final vad = File(vadPath).readAsBytesSync();
    final lid = native.lidLoad(copy(model), model.length);
    if (lid == nullptr) throw const TinyAsrException('The language detection model could not be loaded.');
    try {
      if (native.lidSetVad(lid, copy(vad), vad.length) != 0) {
        throw const TinyAsrException('The voice activity model could not be loaded.');
      }
      final pcm = arena<Float>(math.max(count, 1));
      var at = 0;
      for (final block in blocks) {
        pcm.asTypedList(count).setAll(at, block);
        at += block.length;
      }
      final language = arena<Uint8>(32).cast<Utf8>();
      final probability = arena<Float>();
      final list = candidates.isEmpty ? nullptr : candidates.join(',').toNativeUtf8(allocator: arena);
      final found = native.lidDetect(lid, pcm, count, list.cast(), language, 32, probability);
      if (found < 0) throw const TinyAsrException('Language detection failed.');
      return found == 0 ? null : TinyAsrDetectedLanguage(language.toDartString(), probability.value);
    } finally {
      native.lidFree(lid);
    }
  });
}
