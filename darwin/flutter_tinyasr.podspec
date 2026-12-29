Pod::Spec.new do |s|
  s.name             = 'flutter_tinyasr'
  s.version          = '0.1.0'
  s.summary          = 'Offline speech to text for Flutter.'
  s.homepage         = 'https://pub.dev/packages/flutter_tinyasr'
  s.license          = { :type => 'Apache-2.0', :file => '../LICENSE' }
  s.author           = 'The flutter_tinyasr authors'
  s.source           = { :path => '.' }
  s.source_files     = 'flutter_tinyasr/Sources/flutter_tinyasr/**/*.swift'
  s.ios.dependency 'Flutter'
  s.osx.dependency 'FlutterMacOS'
  s.ios.deployment_target = '15.0'
  s.osx.deployment_target = '12.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'
end
