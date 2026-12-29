import 'types.dart';

part 'catalog.g.dart';

/// A model file. The ones published by the tinyasr project are in [TinyAsrModels].
class TinyAsrModel {
  const TinyAsrModel(
    this.name, {
    required this.languages,
    required this.downloadSize,
    required this.size,
    required this.sha256,
  });

  /// The file name, such as `fa.tzf`.
  final String name;

  /// The languages the file declares. Empty for helper models.
  ///
  /// Several models declare `en` only to write English words inside other speech. Use [TinyAsrModels.forLanguage] to
  /// choose a model rather than searching this list.
  final List<String> languages;

  /// Bytes to download (about: servers compress a little differently), and bytes on disk afterwards.
  final int downloadSize, size;

  /// The checksum of the unpacked file.
  final String sha256;

  @override
  String toString() => name;
}

/// A language that can be recognized.
class TinyAsrLanguage {
  const TinyAsrLanguage(this.code, this.name, this.nativeName);

  final String code;

  /// The name in English and in the language itself.
  final String name, nativeName;

  @override
  String toString() => '$name ($code)';
}

/// The published models.
abstract final class TinyAsrModels {
  /// One file per language or group of related languages, 30 to 40 MB each.
  static const List<TinyAsrModel> speech = _speech;

  /// Finds speech in audio. Every recognizer needs it.
  static const TinyAsrModel voiceActivity = _vad;

  /// Tells which language is spoken.
  static const TinyAsrModel languageId = _languageId;

  /// Splits long text into paragraphs.
  static const TinyAsrModel paragraphs = _paragraphs;

  /// The commit of the tinyasr repository the files and checksums come from.
  static const String revision = _revision;

  /// Every language that can be recognized, sorted by English name.
  static final List<TinyAsrLanguage> languages = List.unmodifiable(
    <TinyAsrLanguage>[
      for (final MapEntry(:key, :value) in _languageNames.entries) TinyAsrLanguage(key, value.$1, value.$2),
    ]..sort((a, b) => a.name.compareTo(b.name)),
  );

  /// Resolves [code] to a code the engine takes: `fa_IR` and `fa-IR` become `fa`, `zh` becomes `zh-Hans`.
  ///
  /// Returns null when the language is not supported.
  static String? resolve(String code) {
    var wanted = code.trim().replaceAll('_', '-').toLowerCase();
    while (true) {
      final found = _byLowerCase[wanted] ?? _aliases[wanted];
      if (found != null) return found;
      // Drop the last part: "pt-br" becomes "pt".
      final dash = wanted.lastIndexOf('-');
      if (dash < 0) return null;
      wanted = wanted.substring(0, dash);
    }
  }

  static final _byLowerCase = {for (final code in _languageNames.keys) code.replaceAll('_', '-').toLowerCase(): code};

  /// The model to recognize [language] with.
  ///
  /// Prefers the file made for the fewest languages. English is the exception: only `en-ru-uk` is trained for full
  /// English speech.
  static TinyAsrModel forLanguage(String language) {
    final code = resolve(language);
    if (code == null) throw TinyAsrException('Language "$language" is not supported. See TinyAsrModels.languages.');
    if (code == 'en') return _speech.firstWhere((m) => m.name == 'en-ru-uk.tzf');
    final models = _speech.where((m) => m.languages.contains(code)).toList()
      ..sort((a, b) => a.languages.length.compareTo(b.languages.length));
    return models.first;
  }

  static const _aliases = {
    'zh': 'zh-Hans',
    'zh-cn': 'zh-Hans',
    'zh-sg': 'zh-Hans',
    'zh-tw': 'zh-Hant',
    'zh-hk': 'zh-Hant',
    'uz': 'uz-Latn',
    'no': 'no-Bokmål',
    'nb': 'no-Bokmål',
    'nn': 'no-Nynorsk',
    'ku': 'ku-Kurmanji',
    'kmr': 'ku-Kurmanji',
    'ckb': 'ku-Sorani',
    'iw': 'he',
    'in': 'id',
  };
}
