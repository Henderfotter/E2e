Pod::Spec.new do |s|
  s.name             = 'gost_device_marker'
  s.version          = '0.1.0'
  s.summary          = 'Device-local rollback marker storage for Gost Signal data.'
  s.description      = 'Stores a ThisDeviceOnly Keychain marker for Gost Signal storage.'
  s.homepage         = 'https://github.com/Henderfotter/E2e'
  s.license          = { :type => 'MIT' }
  s.author           = { 'Gost' => 'dev@gost.invalid' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.dependency 'Flutter'
  s.platform = :ios, '13.0'
  s.swift_version = '5.0'
end
