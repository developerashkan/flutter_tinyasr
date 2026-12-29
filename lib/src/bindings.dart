// The parts of tinyasr.h and tinylid.h this package uses. Names and types must match those headers.
@DefaultAsset('package:flutter_tinyasr/src/bindings.dart')
library;

import 'dart:ffi';

import 'package:ffi/ffi.dart';

final class Models extends Opaque {}

final class Session extends Opaque {}

final class FileJob extends Opaque {}

final class Lid extends Opaque {}

@Native<Uint32 Function()>(symbol: 'tinyasr_version')
external int engineVersion();

@Native<Pointer<Models> Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Char>, Size)>(symbol: 'tinyasr_load_file')
external Pointer<Models> loadFile(Pointer<Utf8> asr, Pointer<Utf8> vad, Pointer<Char> err, int errLen);

@Native<Int Function(Pointer<Models>, Pointer<Utf8>, Pointer<Char>, Size)>(symbol: 'tinyasr_set_para_file')
external int setParagraphs(Pointer<Models> models, Pointer<Utf8> path, Pointer<Char> err, int errLen);

@Native<Void Function(Pointer<Models>, Uint32)>(symbol: 'tinyasr_set_threads')
external void setThreads(Pointer<Models> models, int threads);

@Native<Void Function(Pointer<Models>)>(symbol: 'tinyasr_free')
external void freeModels(Pointer<Models> models);

@Native<Pointer<Session> Function(Pointer<Models>, Pointer<Utf8>, Pointer<Void>, Uint32, Int, Pointer<Char>, Size)>(
  symbol: 'tinyasr_session_new',
)
external Pointer<Session> sessionNew(
  Pointer<Models> models,
  Pointer<Utf8> lang,
  Pointer<Void> clock,
  int beam,
  int lowCpu,
  Pointer<Char> err,
  int errLen,
);

@Native<Pointer<Utf8> Function(Pointer<Session>, Pointer<Float>, Size)>(symbol: 'tinyasr_session_push')
external Pointer<Utf8> sessionPush(Pointer<Session> session, Pointer<Float> pcm, int n);

@Native<Pointer<Utf8> Function(Pointer<Session>)>(symbol: 'tinyasr_session_finish')
external Pointer<Utf8> sessionFinish(Pointer<Session> session);

@Native<Void Function(Pointer<Session>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Float)>(
  symbol: 'tinyasr_session_set_context',
)
external void sessionSetContext(
  Pointer<Session> session,
  Pointer<Utf8> title,
  Pointer<Utf8> description,
  Pointer<Utf8> caption,
  double score,
);

@Native<Void Function(Pointer<Session>)>(symbol: 'tinyasr_session_free')
external void sessionFree(Pointer<Session> session);

@Native<Pointer<FileJob> Function(Pointer<Models>, Pointer<Utf8>, Uint32, Pointer<Char>, Size)>(
  symbol: 'tinyasr_file_new',
)
external Pointer<FileJob> fileNew(Pointer<Models> models, Pointer<Utf8> lang, int beam, Pointer<Char> err, int errLen);

@Native<Void Function(Pointer<FileJob>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Float)>(
  symbol: 'tinyasr_file_set_context',
)
external void fileSetContext(
  Pointer<FileJob> file,
  Pointer<Utf8> title,
  Pointer<Utf8> description,
  Pointer<Utf8> caption,
  double score,
);

@Native<Void Function(Pointer<FileJob>, Pointer<Float>, Size)>(symbol: 'tinyasr_file_push')
external void filePush(Pointer<FileJob> file, Pointer<Float> pcm, int n);

@Native<Void Function(Pointer<FileJob>)>(symbol: 'tinyasr_file_finish')
external void fileFinish(Pointer<FileJob> file);

@Native<Pointer<Utf8> Function(Pointer<FileJob>)>(symbol: 'tinyasr_file_next')
external Pointer<Utf8> fileNext(Pointer<FileJob> file);

@Native<Void Function(Pointer<FileJob>)>(symbol: 'tinyasr_file_free')
external void fileFree(Pointer<FileJob> file);

@Native<Pointer<Lid> Function(Pointer<Uint8>, Size)>(symbol: 'tinylid_load')
external Pointer<Lid> lidLoad(Pointer<Uint8> model, int len);

@Native<Int32 Function(Pointer<Lid>, Pointer<Uint8>, Size)>(symbol: 'tinylid_set_vad')
external int lidSetVad(Pointer<Lid> lid, Pointer<Uint8> vad, int len);

@Native<Int32 Function(Pointer<Lid>, Pointer<Float>, Size, Pointer<Utf8>, Pointer<Utf8>, Size, Pointer<Float>)>(
  symbol: 'tinylid_detect',
)
external int lidDetect(
  Pointer<Lid> lid,
  Pointer<Float> pcm,
  int n,
  Pointer<Utf8> candidates,
  Pointer<Utf8> langOut,
  int langLen,
  Pointer<Float> probability,
);

@Native<Void Function(Pointer<Lid>)>(symbol: 'tinylid_free')
external void lidFree(Pointer<Lid> lid);
