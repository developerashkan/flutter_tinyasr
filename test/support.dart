import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_tinyasr/flutter_tinyasr.dart';
import 'package:flutter_tinyasr/src/audio.dart';

/// Real models, downloaded on the first run and kept for the next ones.
final store = TinyAsrModelStore(
  directory: Platform.environment['TINYASR_TEST_MODELS'] ?? '.dart_tool/flutter_tinyasr/models',
);

/// Test files run at the same time in processes of their own: only one of them may download.
Future<String> obtain(TinyAsrModel model) async {
  final directory = Directory(store.directory!)..createSync(recursive: true);
  final lock = await File('${directory.path}/lock').open(mode: FileMode.write);
  await lock.lock(FileLock.blockingExclusive);
  try {
    return await store.obtain(model);
  } finally {
    await lock.close();
  }
}

const jfk = 'test/assets/jfk.wav';
const jfkText =
    'and so my fellow americans ask not what your country can do for you ask what you can do for your country';

Float32List samplesOf(String path) =>
    Float32List.fromList([for (final (block, _) in PcmSource.tryWav(path)!.blocks()) ...block]);

/// The samples in blocks of 100 ms, as a microphone delivers them.
Iterable<Float32List> blocksOf(Float32List samples, {int size = 1600}) sync* {
  for (var at = 0; at < samples.length; at += size) {
    yield Float32List.sublistView(samples, at, at + size > samples.length ? samples.length : at + size);
  }
}

String plain(String text) =>
    text.toLowerCase().replaceAll(RegExp(r"[^\p{L}\p{N}' ]", unicode: true), '').replaceAll(RegExp(' +'), ' ').trim();
