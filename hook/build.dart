import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_tinyasr/src/prebuilt.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_rust/native_toolchain_rust.dart';

const _assetName = 'src/bindings.dart';

/// Supplies the engine for the platform the app is built for: compiled in advance when a build is pinned in
/// `lib/src/prebuilt.dart`, otherwise compiled here from `third_party/tinyasr`, which needs Rust (https://rustup.rs).
void main(List<String> args) => build(args, (input, output) async {
  if (!input.config.buildCodeAssets) return;
  final target = _targetName(input.config.code);
  final checksum = prebuiltSha256[target];
  final fromSource = input.userDefines['build_from_source'] == true;
  if (checksum == null || fromSource) {
    return const RustBuilder(
      assetName: _assetName,
      cratePath: 'rust',
      // The engine is written with NEON for 32-bit ARM, which Rust leaves off by default there.
      extraCargoEnvironmentVariables: {'CARGO_TARGET_ARMV7_LINUX_ANDROIDEABI_RUSTFLAGS': '-C target-feature=+neon'},
    ).run(input: input, output: output);
  }
  final name = input.config.code.targetOS.dylibFileName('flutter_tinyasr');
  final file = File.fromUri(input.outputDirectoryShared.resolve('$checksum/$name'));
  if (!file.existsSync() || _hash(file) != checksum) await _download(target, checksum, file);
  output.assets.code.add(
    CodeAsset(package: input.packageName, name: _assetName, linkMode: DynamicLoadingBundled(), file: file.uri),
  );
});

/// Such as `android_arm64` or `ios_sim_x64`.
String _targetName(CodeConfig config) {
  final isSimulator = config.targetOS == OS.iOS && config.iOS.targetSdk == IOSSdk.iPhoneSimulator;
  return '${config.targetOS.name}${isSimulator ? '_sim' : ''}_${config.targetArchitecture.name}';
}

String _hash(File file) => '${sha256.convert(file.readAsBytesSync())}';

Future<void> _download(String target, String checksum, File file) async {
  final url = Uri.parse('$prebuiltUrl/${prebuiltFileName(target)}');
  final client = HttpClient();
  try {
    final response = await (await client.getUrl(url)).close();
    if (response.statusCode != HttpStatus.ok) throw HttpException('status ${response.statusCode}', uri: url);
    file.parent.createSync(recursive: true);
    final part = File('${file.path}.$pid');
    await response.pipe(part.openWrite());
    if (_hash(part) != checksum) {
      part.deleteSync();
      throw HttpException('the file does not match its checksum', uri: url);
    }
    part.renameSync(file.path);
  } on IOException catch (e) {
    throw BuildError(
      message:
          'flutter_tinyasr could not download its engine: $e\n'
          'To compile it instead, install Rust (https://rustup.rs) and add this to the pubspec.yaml of your app:\n'
          'hooks:\n  user_defines:\n    flutter_tinyasr:\n      build_from_source: true',
      wrappedException: e,
    );
  } finally {
    client.close(force: true);
  }
}
