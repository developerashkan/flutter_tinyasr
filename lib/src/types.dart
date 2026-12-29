/// A recognized word with its place in the audio.
class TinyAsrWord {
  const TinyAsrWord(this.text, this.start, this.end, {this.joined = false});

  /// The word with its punctuation. `"\n"` and `"\n\n"` are line and paragraph breaks.
  final String text;

  /// Time from the start of the audio.
  final Duration start, end;

  /// Written without a space before it, as in Chinese or Khmer.
  final bool joined;

  @override
  String toString() => text;
}

/// Words joined the way their language is written.
extension TinyAsrWords on Iterable<TinyAsrWord> {
  String get text {
    final out = StringBuffer();
    var glue = true;
    for (final word in this) {
      if (!glue && !word.joined) out.write(' ');
      out.write(word.text);
      glue = word.text.endsWith('\n');
    }
    return out.toString();
  }
}

/// The result of transcribing a recording.
class TinyAsrTranscript {
  const TinyAsrTranscript(this.words, {required this.language});

  final List<TinyAsrWord> words;

  /// The language code the audio was recognized in.
  final String language;

  String get text => words.text;

  @override
  String toString() => text;
}

/// What live recognition reports. [TinyAsrLiveText] turns these into text.
sealed class TinyAsrEvent {
  const TinyAsrEvent();
}

/// Final words, to append.
class TinyAsrCommit extends TinyAsrEvent {
  const TinyAsrCommit(this.words);
  final List<TinyAsrWord> words;
}

/// Words that may still change. Replaces the previous partial result.
class TinyAsrPartial extends TinyAsrEvent {
  const TinyAsrPartial(this.words);
  final List<TinyAsrWord> words;
}

/// All final words again, now split into paragraphs.
class TinyAsrReplace extends TinyAsrEvent {
  const TinyAsrReplace(this.words);
  final List<TinyAsrWord> words;
}

/// The speaker paused.
class TinyAsrPause extends TinyAsrEvent {
  const TinyAsrPause(this.at, this.probability);

  final Duration at;

  /// How likely the sentence is complete, from 0 to 1.
  final double probability;

  bool get isSentenceEnd => probability > 0.5;
}

/// Collects [TinyAsrEvent]s into the text to show.
class TinyAsrLiveText {
  final List<TinyAsrWord> _words = [];
  List<TinyAsrWord> _partial = const [];

  /// Words that will not change any more, except by one [TinyAsrReplace] at the end.
  List<TinyAsrWord> get words => List.unmodifiable(_words);

  /// Words still being decided.
  List<TinyAsrWord> get partialWords => _partial;

  String get text => _words.followedBy(_partial).text;

  void add(TinyAsrEvent event) {
    switch (event) {
      case TinyAsrCommit(:final words):
        _words.addAll(words);
      case TinyAsrReplace(:final words):
        _words
          ..clear()
          ..addAll(words);
      case TinyAsrPartial(:final words):
        _partial = words;
      case TinyAsrPause():
        break;
    }
  }
}

/// Names and terms to prefer, such as contact names or drug names.
class TinyAsrContext {
  const TinyAsrContext({this.title, this.description, this.caption, this.strength = 0});

  /// The strongest hint.
  final String? title;
  final String? description, caption;

  /// 0 is the engine's default (1.5). Larger values favor the hints more.
  final double strength;
}

/// The language found by [TinyAsrLanguageDetector].
class TinyAsrDetectedLanguage {
  const TinyAsrDetectedLanguage(this.language, this.probability);

  /// A code that can be passed to the recognizer as it is.
  final String language;

  /// Probability among the candidates. Low when the speech is in none of them.
  final double probability;
}

/// Cancels a download or a transcription, which then throws [TinyAsrCancelled].
class TinyAsrCancelToken {
  final List<void Function()> _listeners = [];
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final listener in _listeners.toList()) {
      listener();
    }
  }

  void addListener(void Function() listener) => _cancelled ? listener() : _listeners.add(listener);

  void removeListener(void Function() listener) => _listeners.remove(listener);

  void throwIfCancelled() {
    if (_cancelled) throw const TinyAsrCancelled();
  }
}

/// The base of everything this package throws on purpose.
class TinyAsrException implements Exception {
  const TinyAsrException(this.message);
  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// A model could not be downloaded or did not match its checksum.
class TinyAsrDownloadException extends TinyAsrException {
  const TinyAsrDownloadException(super.message);
}

/// The user did not allow the microphone.
class TinyAsrPermissionException extends TinyAsrException {
  const TinyAsrPermissionException() : super('Microphone permission was denied.');
}

/// The audio file could not be read, or the microphone could not be opened.
class TinyAsrAudioException extends TinyAsrException {
  const TinyAsrAudioException(super.message);
}

/// Stopped through a [TinyAsrCancelToken].
class TinyAsrCancelled extends TinyAsrException {
  const TinyAsrCancelled() : super('Cancelled.');
}
