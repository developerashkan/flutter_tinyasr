@Tags(['models'])
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tinyasr/flutter_tinyasr.dart';

import 'support.dart';

void main() {
  late String model, vad, paragraphs;
  late TinyAsrEngine engine;

  setUpAll(() async {
    model = await obtain(TinyAsrModels.forLanguage('en'));
    vad = await obtain(TinyAsrModels.voiceActivity);
    paragraphs = await obtain(TinyAsrModels.paragraphs);
    engine = await TinyAsrEngine.load(modelPath: model, vadPath: vad);
  });
  tearDownAll(() => engine.dispose());

  test('transcribes a file with word times', () async {
    final progress = <double>[];
    final transcript = await engine.transcribeFile(jfk, language: 'en', onProgress: progress.add);
    expect(plain(transcript.text), jfkText);
    expect(progress, isNotEmpty);
    expect(progress.last, 1);
    var last = Duration.zero;
    for (final word in transcript.words) {
      expect(word.start, greaterThanOrEqualTo(last));
      expect(word.end, greaterThanOrEqualTo(word.start));
      last = word.start;
    }
    expect(last, lessThan(const Duration(seconds: 11)));
  });

  test('samples give the same text as the file', () async {
    final a = await engine.transcribe(samplesOf(jfk), language: 'en');
    final b = await engine.transcribeFile(jfk, language: 'en');
    expect(a.text, b.text);
  });

  test('recognizes live audio, partial words first', () async {
    final session = await engine.startSession('en');
    final live = TinyAsrLiveText();
    final events = <TinyAsrEvent>[];
    session.events.listen((event) {
      events.add(event);
      live.add(event);
    });
    for (final block in blocksOf(samplesOf(jfk))) {
      session.push(block);
    }
    await session.finish();
    expect(plain(live.text), jfkText);
    expect(live.partialWords, isEmpty);
    final firstPartial = events.indexWhere((e) => e is TinyAsrPartial && e.words.isNotEmpty);
    final firstCommit = events.indexWhere((e) => e is TinyAsrCommit);
    expect(firstPartial, inInclusiveRange(0, firstCommit));
  });

  test('a live session and a file run side by side', () async {
    final session = await engine.startSession('en');
    final live = TinyAsrLiveText();
    session.events.listen(live.add);
    final file = engine.transcribeFile(jfk, language: 'en');
    for (final block in blocksOf(samplesOf(jfk))) {
      session.push(block);
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    await session.finish();
    expect(plain((await file).text), jfkText);
    expect(plain(live.text), jfkText);
  });

  test('an empty session and silence give no words', () async {
    final session = await engine.startSession('en');
    final live = TinyAsrLiveText();
    session.events.listen(live.add);
    session.push(Float32List(0));
    await session.finish();
    await session.finish();
    session.push(Float32List(1600)); // too late: ignored
    expect(live.text, isEmpty);
    expect((await engine.transcribe(Float32List(32000), language: 'en')).text, isEmpty);
    expect((await engine.transcribe(Float32List(0), language: 'en')).text, isEmpty);
  });

  test('explains a language the model lacks', () async {
    final error = isA<TinyAsrException>().having((e) => e.message, 'message', contains('cannot recognize "ja"'));
    await expectLater(engine.startSession('ja'), throwsA(error));
    await expectLater(engine.transcribeFile(jfk, language: 'ja'), throwsA(error));
    expect(plain((await engine.transcribeFile(jfk, language: 'en')).text), jfkText, reason: 'still usable');
  });

  test('explains files it cannot read', () async {
    await expectLater(engine.transcribeFile('nowhere.wav', language: 'en'), throwsA(isA<TinyAsrAudioException>()));
    await expectLater(engine.transcribeFile('pubspec.yaml', language: 'en'), throwsA(isA<TinyAsrAudioException>()));
    await expectLater(
      TinyAsrEngine.load(modelPath: 'pubspec.yaml', vadPath: vad),
      throwsA(isA<TinyAsrException>().having((e) => e.message, 'message', isNotEmpty)),
    );
    await expectLater(TinyAsrEngine.load(modelPath: 'nowhere', vadPath: vad), throwsA(isA<TinyAsrException>()));
  });

  test('cancels a transcription', () async {
    final long = Float32List(16000 * 120);
    final speech = samplesOf(jfk);
    for (var at = 0; at + speech.length < long.length; at += speech.length) {
      long.setAll(at, speech);
    }
    final token = TinyAsrCancelToken();
    final watch = Stopwatch()..start();
    await expectLater(
      engine.transcribe(long, language: 'en', cancelToken: token, onProgress: (_) => token.cancel()),
      throwsA(isA<TinyAsrCancelled>()),
    );
    final cancelled = watch.elapsed;
    watch.reset();
    await engine.transcribe(long, language: 'en');
    expect(cancelled, lessThan(watch.elapsed ~/ 2));
  });

  test('splits paragraphs when asked', () async {
    final other = await TinyAsrEngine.load(modelPath: model, vadPath: vad, paragraphsPath: paragraphs);
    final transcript = await other.transcribeFile(jfk, language: 'en');
    expect(plain(transcript.text.replaceAll('\n', ' ')), jfkText);
    await other.dispose();
  });

  test('dispose ends running work', () async {
    final other = await TinyAsrEngine.load(modelPath: model, vadPath: vad, threads: 1);
    final session = await other.startSession('en');
    final closed = expectLater(session.events, emitsThrough(emitsDone));
    final file = expectLater(other.transcribeFile(jfk, language: 'en'), throwsA(isA<TinyAsrCancelled>()));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await other.dispose();
    await other.dispose();
    await file;
    await closed;
    await session.finish();
    expect(() => other.startSession('en'), throwsStateError);
  });
}
