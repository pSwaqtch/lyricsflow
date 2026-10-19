# Builds the shared MusicKit bridge when the runner uses CocoaPods.
Pod::Spec.new do |s|
  s.name = 'lyricsflow_musickit'
  s.version = '0.1.0'
  s.summary = 'Native Apple Music playback for Lyricsflow.'
  s.description = s.summary
  s.homepage = 'https://github.com/pSwaqtch/lyricsflow'
  s.license = { :type => 'Private' }
  s.author = { 'Krupal Virani' => 'https://github.com/pSwaqtch' }
  s.source = { :path => '.' }
  s.source_files = 'lyricsflow_musickit/Sources/lyricsflow_musickit/**/*.swift'
  s.ios.dependency 'Flutter'
  s.osx.dependency 'FlutterMacOS'
  s.ios.deployment_target = '15.0'
  s.osx.deployment_target = '12.0'
  s.frameworks = 'MusicKit'
  s.swift_version = '5.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
