import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tinyasr/src/audio.dart';
import 'package:flutter_tinyasr/src/microphone.dart';

Float32List tone(double hz, int rate, int samples) =>
    Float32List.fromList([for (var i = 0; i < samples; i++) 0.5 * math.sin(2 * math.pi * hz * i / rate)]);

double rms(Iterable<double> samples) =>
    math.sqrt(samples.fold(0.0, (sum, x) => sum + x * x) / math.max(samples.length, 1));

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('audio_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  String wav({
    required int codec,
    required int bits,
    required int channels,
    required int rate,
    required Uint8List data,
    int? claimedSize,
    bool extensible = false,
    bool extraChunk = false,
  }) {
    final out = BytesBuilder();
    void tag(String s) => out.add(s.codeUnits);
    void u16(int v) => out.add([v & 255, v >> 8 & 255]);
    void u32(int v) => out.add([v & 255, v >> 8 & 255, v >> 16 & 255, v >> 24 & 255]);
    tag('RIFF');
    u32(0);
    tag('WAVE');
    if (extraChunk) {
      tag('LIST');
      u32(3); // odd sizes are padded to even
      out.add([1, 2, 3, 0]);
    }
    tag('fmt ');
    u32(extensible ? 40 : 16);
    u16(extensible ? 0xFFFE : codec);
    u16(channels);
    u32(rate);
    u32(rate * channels * bits ~/ 8);
    u16(channels * bits ~/ 8);
    u16(bits);
    if (extensible) {
      u16(22);
      u16(bits);
      u32(0);
      u16(codec);
      out.add(List.filled(14, 0));
    }
    tag('data');
    u32(claimedSize ?? data.length);
    out.add(data);
    final file = File('${dir.path}/${codec}_${bits}_$channels.wav')..writeAsBytesSync(out.takeBytes());
    return file.path;
  }

  List<double> read(String path) => [for (final (block, _) in PcmSource.tryWav(path)!.blocks()) ...block];

  group('WAV', () {
    test('reads every PCM width', () {
      expect(read(wav(codec: 1, bits: 8, channels: 1, rate: 16000, data: Uint8List.fromList([0, 128, 192]))), [
        -1,
        0,
        0.5,
      ]);
      final b16 = Int16List.fromList([-32768, 0, 16384]).buffer.asUint8List();
      expect(read(wav(codec: 1, bits: 16, channels: 1, rate: 16000, data: b16)), [-1, 0, 0.5]);
      final b24 = Uint8List.fromList([0, 0, 0x80, 0, 0, 0, 0, 0, 0x40]);
      expect(read(wav(codec: 1, bits: 24, channels: 1, rate: 16000, data: b24)), [-1, 0, 0.5]);
      final b32 = Int32List.fromList([-2147483648, 0, 1073741824]).buffer.asUint8List();
      expect(read(wav(codec: 1, bits: 32, channels: 1, rate: 16000, data: b32)), [-1, 0, 0.5]);
      final f32 = Float32List.fromList([-1, 0, 0.5]).buffer.asUint8List();
      expect(read(wav(codec: 3, bits: 32, channels: 1, rate: 16000, data: f32)), [-1, 0, 0.5]);
    });

    test('mixes channels, skips other chunks, reads the extensible header', () {
      final data = Int16List.fromList([16384, 0, -16384, -16384]).buffer.asUint8List();
      final path = wav(codec: 1, bits: 16, channels: 2, rate: 16000, data: data, extensible: true, extraChunk: true);
      expect(read(path), [0.25, -0.5]);
    });

    test('reads to the end when an interrupted recorder left a wrong size', () {
      final data = Int16List.fromList([1, 2, 3, 4]).buffer.asUint8List();
      for (final size in [0, 0xFFFFFFFF]) {
        expect(read(wav(codec: 1, bits: 16, channels: 1, rate: 16000, data: data, claimedSize: size)), hasLength(4));
      }
    });

    test('leaves other formats to the platform', () {
      final mp3 = File('${dir.path}/a.mp3')..writeAsBytesSync(List.filled(100, 7));
      expect(PcmSource.tryWav(mp3.path), isNull);
      final empty = File('${dir.path}/empty')..writeAsBytesSync([]);
      expect(PcmSource.tryWav(empty.path), isNull);
      expect(PcmSource.tryWav(wav(codec: 85, bits: 16, channels: 1, rate: 16000, data: Uint8List(4))), isNull);
    });

    test('reports the duration', () {
      final path = wav(codec: 1, bits: 16, channels: 2, rate: 44100, data: Uint8List(44100 * 4 * 3));
      expect(PcmSource.tryWav(path)!.duration, const Duration(seconds: 3));
    });
  });

  group('resampling', () {
    for (final rate in [8000, 11025, 22050, 24000, 32000, 44100, 48000, 96000]) {
      test('$rate Hz keeps a 1 kHz tone, its level and its timing', () {
        final out = TinyAsrAudio.resample(tone(1000, rate, rate), rate);
        expect(out.length, closeTo(16000, 2));
        final expected = tone(1000, 16000, out.length);
        final error = [for (var i = 200; i < out.length - 200; i++) out[i] - expected[i]];
        expect(rms(error), lessThan(0.005));
      });
    }

    test('removes what 16 kHz cannot hold instead of folding it into speech', () {
      final out = TinyAsrAudio.resample(tone(11000, 48000, 48000), 48000);
      expect(rms(out.sublist(200, out.length - 200)), lessThan(0.002));
    });

    test('gives the same result in blocks as in one piece', () {
      final input = tone(440, 44100, 44100);
      final whole = TinyAsrAudio.resample(input, 44100);
      final resampler = Resampler(44100);
      final parts = <double>[];
      for (var at = 0; at < input.length;) {
        final end = math.min(at + 1 + at % 977, input.length);
        parts.addAll(resampler.add(Float32List.sublistView(input, at, end)));
        at = end;
      }
      parts.addAll(resampler.finish());
      expect(parts, whole);
    });

    test('16 kHz passes unchanged', () {
      final input = tone(440, 16000, 100);
      expect(TinyAsrAudio.resample(input, 16000), same(input));
    });
  });

  test('microphone blocks may split a sample', () async {
    final bytes = Int16List.fromList([100, -200, 300, -400, 500]).buffer.asUint8List();
    final expected = TinyAsrAudio.fromPcm16(bytes);
    final blocks = [bytes.sublist(0, 3), bytes.sublist(3, 4), bytes.sublist(4, 9), bytes.sublist(9)];
    final out = await const Pcm16Decoder().bind(Stream.fromIterable(blocks)).expand((block) => block).toList();
    expect(out, expected);
  });
}
