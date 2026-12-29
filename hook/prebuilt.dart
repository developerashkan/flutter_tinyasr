// Written by tool/pin_prebuilt.dart.

/// The folder of a GitHub release that holds the compiled engines. Empty: every app compiles the engine itself.
const prebuiltUrl = '';

/// What each file must hash to.
const prebuiltSha256 = <String, String>{};

/// The name of a target's file in the release.
String prebuiltFileName(String target) {
  final extension = switch (target.split('_').first) {
    'windows' => 'dll',
    'ios' || 'macos' => 'dylib',
    _ => 'so',
  };
  return 'flutter_tinyasr-$target.$extension';
}
