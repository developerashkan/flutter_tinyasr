import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'audio.dart';
import 'types.dart';

const _channel = MethodChannel('flutter_tinyasr');

/// Opens an audio file for reading. WAV is read as it is, anything else goes through the system's decoder first.
///
/// Returns the audio and a temporary file to delete when done, if there is one.
Future<(PcmSource, File?)> openAudio(String path) async {
  if (!File(path).existsSync()) throw TinyAsrAudioException('No such file: $path');
  final wav = PcmSource.tryWav(path);
  if (wav != null) return (wav, null);
  if (!Platform.isAndroid && !Platform.isIOS && !Platform.isMacOS) {
    throw const TinyAsrAudioException('Only PCM WAV files can be read on this platform.');
  }
  final name = 'flutter_tinyasr_${DateTime.now().microsecondsSinceEpoch}.pcm';
  final out = File('${(await getTemporaryDirectory()).path}/$name');
  try {
    final info = await _channel.invokeMapMethod<String, int>('decode', {'input': path, 'output': out.path});
    final source = PcmSource(
      path: out.path,
      offset: 0,
      length: out.lengthSync(),
      sampleRate: info!['sampleRate']!,
      channels: info['channels']!,
      bits: 16,
    );
    return (source, out);
  } catch (e) {
    if (out.existsSync()) out.deleteSync();
    if (e is PlatformException) throw TinyAsrAudioException(e.message ?? 'The file could not be decoded.');
    rethrow;
  }
}

/// Models can be downloaded again, so Apple asks apps to keep them out of iCloud backups.
Future<void> excludeFromBackup(String path) async {
  if (!Platform.isIOS && !Platform.isMacOS) return;
  try {
    await _channel.invokeMethod<void>('excludeFromBackup', {'path': path});
  } on PlatformException {
    // The models work either way.
  }
}
