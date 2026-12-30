// Written by tool/pin_prebuilt.dart.

/// The folder of a GitHub release that holds the compiled engines. Empty: every app compiles the engine itself.
const prebuiltUrl = 'https://github.com/developerashkan/flutter_tinyasr/releases/download/native-v0.1.0';

/// What each file must hash to.
const prebuiltSha256 = <String, String>{
  'android_arm': '91b503ad9cdc00e895903734ad1a74e0fef57ec8c48224b6521407bfa0e3b674',
  'android_arm64': 'db5663ed6bd340a3174e35ec26726bdca7ecfa4d79c1299e39a7152b273320d7',
  'android_x64': '383c353acc531441f9284cb9f7398ce162dd2bcac6f43a5fab0457283047d4ac',
  'ios_arm64': '4f84141b7b2cf842c3412b2ab69b7926f79d84b32557d8d2fe801a85cb0384cf',
  'ios_sim_arm64': 'aac079890f53d2d9a352524a903ccc85a392ddcdca1ce65341ae54236b189d22',
  'ios_sim_x64': 'c8256ce83b4cdd9f16c2a0edb0c55d1c259bf829b49a750505e062b4e4eca4cd',
  'linux_arm64': 'fcabe5d66dbb00c2a4c609023c25b11d7669314a200191387b688a7dc3408557',
  'linux_x64': 'a649335b32c3a785fb00b89ff4cbe525c9beb22be608ad6fbb7e3ee3a1766798',
  'macos_arm64': '17ba099cef70dd05d1a360ba3f07282dc819d2a86c97cacb93b9b149e95f448b',
  'macos_x64': '18a2e810892355958c7ff7758e311ee03d898756d3cbede3413618deb5f675cc',
  'windows_arm64': '3098141b661e302ed7e5dcdabce0e1d1f634062071f19eb846dee5931edfdd0e',
  'windows_x64': 'fbe9d19d768018c1b8d15f4d207376cd736318cfe02ef4166f79294680f7ed0b',
};

/// The name of a target's file in the release.
String prebuiltFileName(String target) {
  final extension = switch (target.split('_').first) {
    'windows' => 'dll',
    'ios' || 'macos' => 'dylib',
    _ => 'so',
  };
  return 'flutter_tinyasr-$target.$extension';
}
