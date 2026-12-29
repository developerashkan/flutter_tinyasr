import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:record/record.dart';

import 'audio.dart';
import 'types.dart';

/// 16 kHz mono sound from the microphone.
class Microphone {
  final _recorder = AudioRecorder();

  Future<bool> requestPermission() => _recorder.hasPermission();

  Future<Stream<Float32List>> open() async {
    try {
      final bytes = await _recorder.startStream(_config);
      return bytes.transform(const Pcm16Decoder());
    } on PlatformException catch (e) {
      throw TinyAsrAudioException('The microphone could not be opened: ${e.message}');
    }
  }

  static const _config = RecordConfig(
    encoder: AudioEncoder.pcm16bits,
    sampleRate: TinyAsrAudio.sampleRate,
    numChannels: 1,
    audioInterruption: AudioInterruptionMode.pauseResume, // a phone call should not end the dictation
  );

  /// Ends the stream after the sound recorded so far.
  Future<void> close() => _recorder.stop();

  Future<void> dispose() => _recorder.dispose();
}

/// Turns blocks of 16-bit PCM into samples. A block may end in the middle of a sample.
class Pcm16Decoder extends StreamTransformerBase<Uint8List, Float32List> {
  const Pcm16Decoder();

  @override
  Stream<Float32List> bind(Stream<Uint8List> stream) {
    int? half;
    return stream.map((block) {
      final joined = half == null
          ? block
          : (BytesBuilder()
                  ..addByte(half!)
                  ..add(block))
                .takeBytes();
      half = joined.length.isOdd ? joined.last : null;
      return TinyAsrAudio.fromPcm16(joined);
    });
  }
}
