@Tags(['models'])
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tinyasr/flutter_tinyasr.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:record_platform_interface/record_platform_interface.dart';

import 'support.dart';

/// Stands in for the platform's recorder.
class FakeRecorder extends RecordPlatform with MockPlatformInterfaceMixin {
  FakeRecorder({this.allowed = true, this.connected = true});

  final bool allowed, connected;
  RecordConfig? config;
  StreamController<Uint8List>? sound;
  int disposed = 0;

  @override
  Future<void> create(String recorderId) async {}

  @override
  Future<bool> hasPermission(String recorderId, {bool request = true}) async => allowed;

  @override
  Future<Stream<Uint8List>> startStream(String recorderId, RecordConfig config) async {
    if (!connected) throw PlatformException(code: 'record', message: 'No input device.');
    this.config = config;
    return (sound = StreamController()).stream;
  }

  @override
  Future<bool> isRecording(String recorderId) async => !(sound?.isClosed ?? true);

  @override
  Future<bool> isPaused(String recorderId) async => false;

  @override
  Future<String?> stop(String recorderId) async {
    await sound?.close(); // like the real ones, delivers what was recorded before it answers
    return null;
  }

  @override
  Future<void> dispose(String recorderId) async => disposed++;

  @override
  Stream<RecordState> onStateChanged(String recorderId) => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(() async {
    await obtain(TinyAsrModels.forLanguage('en'));
    await obtain(TinyAsrModels.voiceActivity);
    await obtain(TinyAsrModels.languageId);
  });

  late TinyAsr asr;
  setUp(() => asr = TinyAsr(language: 'en-US', store: store));
  tearDown(() => asr.dispose());

  final speech = samplesOf(jfk);

  test('goes through its states and gives live text', () async {
    final states = <TinyAsrStatus>[];
    final texts = <String>{};
    asr.addListener(() {
      if (states.lastOrNull != asr.status) states.add(asr.status);
      texts.add(asr.text);
    });
    final sound = StreamController<Float32List>();
    await asr.start(audio: sound.stream);
    expect(asr.isListening, isTrue);
    await expectLater(asr.start(audio: const Stream.empty()), throwsStateError);
    await expectLater(asr.setLanguage('ru'), throwsStateError);
    var loudest = 0.0;
    asr.level.addListener(() => loudest = loudest > asr.level.value ? loudest : asr.level.value);
    blocksOf(speech).forEach(sound.add);
    await Future<void>.delayed(Duration.zero);
    while (asr.words.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final transcript = await asr.stop();
    expect(plain(transcript.text), jfkText);
    expect(transcript.language, 'en');
    expect(asr.text, transcript.text);
    expect(texts.length, greaterThan(3), reason: 'the text grows while speaking');
    expect(loudest, inInclusiveRange(0.3, 1));
    expect(asr.level.value, 0);
    expect(states, [
      TinyAsrStatus.preparing,
      TinyAsrStatus.ready,
      TinyAsrStatus.listening,
      TinyAsrStatus.finishing,
      TinyAsrStatus.ready,
    ]);
    unawaited(sound.close());
  });

  test('ends by itself when the sound ends, and can start again', () async {
    for (var round = 0; round < 2; round++) {
      await asr.start(audio: Stream.fromIterable(blocksOf(speech)));
      expect(asr.text, isEmpty);
      while (asr.status != TinyAsrStatus.ready) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(plain(asr.text), jfkText);
    }
  });

  test('keeps the text when the microphone fails', () async {
    final sound = StreamController<Float32List>();
    await asr.start(audio: sound.stream);
    blocksOf(speech).forEach(sound.add);
    sound.addError(const FileSystemException('unplugged'));
    while (asr.status != TinyAsrStatus.ready) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(asr.error, isA<FileSystemException>());
    expect(plain(asr.text), jfkText);
    await asr.start(audio: const Stream.empty());
    expect(asr.error, isNull);
  });

  test('stop before listening began', () async {
    final recorder = RecordPlatform.instance = FakeRecorder();
    final starting = asr.start();
    final transcript = await asr.stop();
    expect(transcript.words, isEmpty);
    final again = asr.start(); // a quick second tap
    await starting;
    await again;
    expect(asr.isListening, isTrue);
    expect(recorder.disposed, 1);
    await asr.stop();
    expect(recorder.disposed, 2);
  });

  test('records 16 kHz mono and keeps the last moment', () async {
    final recorder = RecordPlatform.instance = FakeRecorder();
    await asr.start();
    expect(recorder.config!.encoder, AudioEncoder.pcm16bits);
    expect(recorder.config!.sampleRate, 16000);
    expect(recorder.config!.numChannels, 1);
    final bytes = File(jfk).readAsBytesSync().sublist(78);
    for (var at = 0; at < bytes.length; at += 3201) {
      recorder.sound!.add(bytes.sublist(at, at + 3201 > bytes.length ? bytes.length : at + 3201));
    }
    final both = await Future.wait([asr.stop(), asr.stop()]);
    expect(plain(both.first.text), jfkText);
    expect(both.last.text, both.first.text);
    expect(recorder.disposed, 1);
  });

  test('reports a refused microphone', () async {
    final recorder = RecordPlatform.instance = FakeRecorder(allowed: false);
    await expectLater(asr.start(), throwsA(isA<TinyAsrPermissionException>()));
    expect(recorder.disposed, 1);
    expect(asr.status, TinyAsrStatus.idle);
  });

  test('reports a missing microphone', () async {
    RecordPlatform.instance = FakeRecorder(connected: false);
    await expectLater(asr.start(), throwsA(isA<TinyAsrAudioException>()));
    expect(asr.status, TinyAsrStatus.ready);
    RecordPlatform.instance = FakeRecorder();
    await asr.start();
    expect(asr.isListening, isTrue);
  });

  test('changes the language', () async {
    await asr.prepare();
    await asr.setLanguage('uk'); // the same file
    expect(asr.status, TinyAsrStatus.ready);
    await asr.setLanguage('fa');
    expect(asr.status, TinyAsrStatus.idle);
    expect(asr.model.name, 'fa.tzf');
    await asr.setLanguage('en');
    expect(plain((await asr.transcribeFile(jfk)).text), jfkText);
    expect(() => asr.setLanguage('xx'), throwsA(isA<TinyAsrException>()));
    expect(() => TinyAsr(language: 'xx'), throwsA(isA<TinyAsrException>()));
  });

  test('a failed download can be tried again', () async {
    final dir = Directory.systemTemp.createTempSync('tiny_asr_test');
    final other = TinyAsr(
      language: 'en',
      store: TinyAsrModelStore(directory: dir.path),
    );
    final token = TinyAsrCancelToken();
    final first = other.prepare(cancelToken: token);
    token.cancel();
    await expectLater(first, throwsA(isA<TinyAsrCancelled>()));
    expect(other.status, TinyAsrStatus.idle);
    expect(other.downloadProgress, isNull);
    for (final file in Directory(store.directory!).listSync().whereType<File>()) {
      file.copySync('${dir.path}/${file.uri.pathSegments.last}');
    }
    expect(await other.isDownloaded, isTrue);
    await other.prepare();
    expect(other.status, TinyAsrStatus.ready);
    other.dispose();
    dir.deleteSync(recursive: true);
  });

  test('dispose while listening', () async {
    final other = TinyAsr(language: 'en', store: store);
    final sound = StreamController<Float32List>();
    await other.start(audio: sound.stream);
    sound.add(speech);
    other.dispose();
    other.dispose();
    expect(other.start, throwsStateError);
    await Future<void>.delayed(const Duration(milliseconds: 500));
  });

  test('detects the language', () async {
    final found = await TinyAsr.detectLanguage(jfk, candidates: ['fa', 'en', 'zh-TW'], store: store);
    expect(found!.language, 'en');
    expect(found.probability, greaterThan(0.8));
    expect((await TinyAsr.detectLanguage(jfk, store: store))!.language, 'en');
  });
}
