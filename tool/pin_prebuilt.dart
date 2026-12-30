import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_tinyasr/src/prebuilt.dart';

const _targets = [
  'android_arm',
  'android_arm64',
  'android_x64',
  'ios_arm64',
  'ios_sim_arm64',
  'ios_sim_x64',
  'linux_arm64',
  'linux_x64',
  'macos_arm64',
  'macos_x64',
  'windows_arm64',
  'windows_x64',
];

/// Pins the engines of a release made by `.github/workflows/prebuilt.yml`:
///
///     dart run tool/pin_prebuilt.dart https://github.com/OWNER/REPO/releases/download/native-v0.1.0
Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('Pass the download folder of the release.');
    exit(64);
  }
  final base = args.single.replaceAll(RegExp(r'/+$'), '');
  final client = HttpClient();
  final lines = <String>[];
  for (final target in _targets) {
    final url = Uri.parse('$base/${prebuiltFileName(target)}');
    final response = await (await client.getUrl(url)).close();
    if (response.statusCode != HttpStatus.ok) {
      stderr.writeln('$url answered ${response.statusCode}. Nothing was changed.');
      exit(1);
    }
    lines.add("  '$target': '${await sha256.bind(response).first}',");
    stdout.writeln('ok $target');
  }
  client.close();
  final file = File.fromUri(Platform.script.resolve('../lib/src/prebuilt.dart'));
  file.writeAsStringSync(
    file
        .readAsStringSync()
        .replaceFirst(RegExp("const prebuiltUrl = '.*';"), "const prebuiltUrl = '$base';")
        .replaceFirst(
          RegExp(r'const prebuiltSha256 = <String, String>\{[^}]*\};'),
          'const prebuiltSha256 = <String, String>{\n${lines.join('\n')}\n};',
        ),
  );
}
