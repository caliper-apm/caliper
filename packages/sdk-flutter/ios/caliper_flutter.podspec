Pod::Spec.new do |s|
  s.name             = 'caliper_flutter'
  s.version          = '1.12.2'
  s.summary          = 'Caliper APM First-Class Flutter Adapter Plugin for iOS.'
  s.description      = 'Attaches Flutter frame timings, Dart AOT crash traces, dart:io network telemetry, and route scenes onto CaliperSDK without duplicating native queues or crash cores.'
  s.homepage         = 'https://github.com/caliper-apm/caliper'
  s.license          = { :type => 'Apache-2.0', :file => '../LICENSE' }
  s.author           = { 'Caliper APM' => 'maintainers@caliper-apm.dev' }
  s.source           = { :path => '.' }

  s.source_files     = 'caliper_flutter/Sources/caliper_flutter/**/*.swift'
  s.resource_bundles = { 'caliper_flutter_Privacy' => ['caliper_flutter/Sources/caliper_flutter/PrivacyInfo.xcprivacy'] }
  s.dependency       'Flutter'
  s.dependency       'CaliperSDK', '~> 1.12.1'

  s.platform         = :ios, '15.0'
  s.swift_version    = '5.10'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
