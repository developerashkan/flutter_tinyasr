import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'types.dart';

/// Audio helpers. The engine takes mono samples from -1 to 1 at 16 kHz.
abstract final class TinyAsrAudio {
  static const int sampleRate = 16000;

  /// Converts little-endian 16-bit PCM, as recorders deliver it.
  static Float32List fromPcm16(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    final out = Float32List(bytes.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = data.getInt16(i * 2, Endian.little) / 32768;
    }
    return out;
  }

  /// Converts samples to 16 kHz.
  static Float32List resample(Float32List samples, int fromRate) {
    if (fromRate == sampleRate) return samples;
    final resampler = Resampler(fromRate);
    final parts = [resampler.add(samples), resampler.finish()];
    return Float32List(parts[0].length + parts[1].length)
      ..setAll(0, parts[0])
      ..setAll(parts[0].length, parts[1]);
  }
}

/// Converts a stream of blocks to 16 kHz with a windowed-sinc low-pass filter, so that sound above 8 kHz does not fold
/// back into the speech band.
class Resampler {
  Resampler(this.inRate, [this.outRate = TinyAsrAudio.sampleRate]) {
    final divisor = inRate.gcd(outRate);
    _step = inRate ~/ divisor;
    _phases = outRate ~/ divisor;
    // Cut off at the lower of the two Nyquist rates, a little early to leave room for the filter's slope.
    final cutoff = math.min(1.0, outRate / inRate) * 0.94;
    _half = (_zeroCrossings / cutoff).ceil();
    _taps = Float64List(_phases * _half * 2);
    for (var phase = 0; phase < _phases; phase++) {
      var sum = 0.0;
      for (var k = 0; k < _half * 2; k++) {
        final x = k - _half + 1 - phase / _phases;
        final window = 0.5 + 0.5 * math.cos(math.pi * x / (_half + 1));
        final a = math.pi * x * cutoff;
        final tap = (a.abs() < 1e-9 ? 1.0 : math.sin(a) / a) * window;
        _taps[phase * _half * 2 + k] = tap;
        sum += tap;
      }
      for (var k = 0; k < _half * 2; k++) {
        _taps[phase * _half * 2 + k] /= sum;
      }
    }
    _buffer = Float32List(_half - 1); // silence before the first sample
  }

  static const _zeroCrossings = 12;

  final int inRate, outRate;
  late final int _step, _phases, _half;
  late final Float64List _taps;
  late Float32List _buffer;
  int _position = 0; // index in _buffer of the window's first sample
  int _phase = 0;

  Float32List add(Float32List block) {
    final input = Float32List(_buffer.length + block.length)
      ..setAll(0, _buffer)
      ..setAll(_buffer.length, block);
    final width = _half * 2;
    final out = <double>[];
    while (_position + width <= input.length) {
      var sum = 0.0;
      final row = _phase * width;
      for (var k = 0; k < width; k++) {
        sum += input[_position + k] * _taps[row + k];
      }
      out.add(sum);
      _phase += _step;
      _position += _phase ~/ _phases;
      _phase %= _phases;
    }
    final keepFrom = math.min(_position, input.length);
    _buffer = Float32List.sublistView(input, keepFrom);
    _position -= keepFrom;
    return Float32List.fromList(out);
  }

  /// Call once after the last block.
  Float32List finish() => add(Float32List(_half));
}

/// Raw PCM inside a file.
class PcmSource {
  const PcmSource({
    required this.path,
    required this.offset,
    required this.length,
    required this.sampleRate,
    required this.channels,
    required this.bits,
    this.isFloat = false,
  });

  final String path;
  final int offset, length, sampleRate, channels, bits;
  final bool isFloat;

  int get _frameSize => channels * bits ~/ 8;

  Duration get duration => Duration(microseconds: length ~/ _frameSize * 1000000 ~/ sampleRate);

  /// Reads a WAV header. Returns null when the file is not WAV or holds compressed audio.
  static PcmSource? tryWav(String path) {
    final file = File(path).openSync();
    try {
      final size = file.lengthSync();
      final riff = file.readSync(12);
      if (riff.length < 12 || _tag(riff, 0) != 'RIFF' || _tag(riff, 8) != 'WAVE') return null;
      ({int codec, int channels, int rate, int bits})? format;
      var at = 12;
      while (at + 8 <= size) {
        file.setPositionSync(at);
        final header = file.readSync(8);
        final chunkSize = ByteData.sublistView(header).getUint32(4, Endian.little);
        at += 8;
        if (_tag(header, 0) == 'fmt ' && chunkSize >= 16) {
          final bytes = file.readSync(math.min(chunkSize, 40));
          final data = ByteData.sublistView(bytes);
          var codec = data.getUint16(0, Endian.little);
          if (codec == 0xFFFE && bytes.length >= 26) codec = data.getUint16(24, Endian.little);
          format = (
            codec: codec,
            channels: data.getUint16(2, Endian.little),
            rate: data.getUint32(4, Endian.little),
            bits: data.getUint16(14, Endian.little),
          );
        } else if (_tag(header, 0) == 'data' && format != null) {
          final isPcm = format.codec == 1 && const [8, 16, 24, 32].contains(format.bits);
          final isFloat = format.codec == 3 && format.bits == 32;
          if (!isPcm && !isFloat || format.channels == 0 || format.rate == 0) return null;
          // Recorders that were interrupted leave 0 or 0xFFFFFFFF as the size: read to the end of the file.
          final available = size - at;
          final length = chunkSize == 0 || chunkSize > available ? available : chunkSize;
          return PcmSource(
            path: path,
            offset: at,
            length: length,
            sampleRate: format.rate,
            channels: format.channels,
            bits: format.bits,
            isFloat: isFloat,
          );
        }
        at += chunkSize + (chunkSize & 1);
      }
      return null;
    } finally {
      file.closeSync();
    }
  }

  static String _tag(Uint8List bytes, int at) => String.fromCharCodes(bytes, at, at + 4);

  /// Mono 16 kHz blocks of about [seconds] each, with how much of the file was read so far (0 to 1).
  Iterable<(Float32List, double)> blocks({int seconds = 5}) sync* {
    final file = File(path).openSync();
    try {
      final resampler = sampleRate == TinyAsrAudio.sampleRate ? null : Resampler(sampleRate);
      final frames = length ~/ _frameSize;
      final perBlock = sampleRate * seconds;
      file.setPositionSync(offset);
      for (var done = 0; done < frames;) {
        final bytes = file.readSync(math.min(perBlock, frames - done) * _frameSize);
        final count = bytes.length ~/ _frameSize;
        if (count == 0) break;
        final mono = _mono(bytes, count);
        done += count;
        yield (resampler?.add(mono) ?? mono, done / frames);
      }
      if (resampler != null) yield (resampler.finish(), 1);
    } on FileSystemException catch (e) {
      throw TinyAsrAudioException('Cannot read $path: ${e.message}');
    } finally {
      file.closeSync();
    }
  }

  Float32List _mono(Uint8List bytes, int frames) {
    final data = ByteData.sublistView(bytes);
    final width = bits ~/ 8;
    double sample(int at) => switch ((bits, isFloat)) {
      (32, true) => data.getFloat32(at, Endian.little),
      (8, _) => (data.getUint8(at) - 128) / 128,
      (16, _) => data.getInt16(at, Endian.little) / 32768,
      (24, _) => (data.getInt8(at + 2) << 16 | data.getUint16(at, Endian.little)) / 8388608,
      _ => data.getInt32(at, Endian.little) / 2147483648,
    };
    final out = Float32List(frames);
    for (var frame = 0; frame < frames; frame++) {
      var sum = 0.0;
      for (var channel = 0; channel < channels; channel++) {
        sum += sample((frame * channels + channel) * width);
      }
      out[frame] = sum / channels;
    }
    return out;
  }
}
