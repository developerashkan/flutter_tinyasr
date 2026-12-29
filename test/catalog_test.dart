import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tinyasr/flutter_tinyasr.dart';

void main() {
  test('every language has a model that declares it', () {
    expect(TinyAsrModels.languages.length, greaterThan(70));
    for (final language in TinyAsrModels.languages) {
      expect(TinyAsrModels.resolve(language.code), language.code);
      expect(TinyAsrModels.forLanguage(language.code).languages, contains(language.code));
    }
  });

  test('checksums and sizes are plausible', () {
    final all = [
      ...TinyAsrModels.speech,
      TinyAsrModels.voiceActivity,
      TinyAsrModels.languageId,
      TinyAsrModels.paragraphs,
    ];
    for (final model in all) {
      expect(model.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(model.downloadSize, lessThan(model.size));
    }
    expect(all.map((m) => m.name).toSet(), hasLength(all.length));
  });

  test('chooses the model trained for the language', () {
    String model(String language) => TinyAsrModels.forLanguage(language).name;
    expect(model('en'), 'en-ru-uk.tzf');
    expect(model('fa'), 'fa.tzf');
    expect(model('bn'), 'bn.tzf');
    expect(model('ar-EG'), 'ar.tzf');
    expect(() => model('xx'), throwsA(isA<TinyAsrException>()));
  });

  test('accepts the codes that apps have', () {
    const cases = {
      'fa_IR': 'fa',
      'fa-Arab-IR': 'fa',
      'EN-us': 'en',
      'pt-BR': 'pt',
      'zh': 'zh-Hans',
      'zh-TW': 'zh-Hant',
      'zh-Hant-HK': 'zh-Hant',
      'nb-NO': 'no-Bokmål',
      'nn': 'no-Nynorsk',
      'uz': 'uz-Latn',
      'ckb-IQ': 'ku-Sorani',
      'iw': 'he',
      'ar-EG': 'ar-EG',
      'ar-SA': 'ar',
      'sr-Latn-RS': 'sr_latn',
    };
    cases.forEach((input, expected) => expect(TinyAsrModels.resolve(input), expected, reason: input));
    expect(TinyAsrModels.resolve('xx'), isNull);
    expect(TinyAsrModels.resolve(''), isNull);
  });
}
