Pod::Spec.new do |s|
  s.name             = 'CaliperSDK'
  s.version          = '1.12.1'
  s.summary          = 'Caliper APM Native-First iOS SDK (Zero React Native / Flutter dependencies).'
  s.description      = 'Lightweight, fail-closed, Zero-Lie Native iOS APM SDK with C/Mach crash capture, FOOM detection, Watchdog, CADisplayLink fluency, phys_footprint/CPU sampling, and W3C traceparent propagation.'
  s.homepage         = 'https://github.com/caliper-apm/caliper'
  s.license          = { :type => 'Apache-2.0', :file => '../../LICENSE' }
  s.author           = { 'Caliper APM' => 'maintainers@caliper-apm.dev' }
  s.source           = { :path => '.' }

  s.ios.deployment_target = '15.0'
  s.swift_version         = '5.10'

  s.subspec 'CrashCore' do |cs|
    cs.source_files        = 'Sources/CaliperCrashCore/**/*.{h,c}'
    cs.public_header_files = 'Sources/CaliperCrashCore/include/*.h'
  end

  s.subspec 'Core' do |core|
    core.dependency 'CaliperSDK/CrashCore'
    core.resource_bundles = { 'CaliperSDK_Privacy' => ['Sources/CaliperSDK/PrivacyInfo.xcprivacy'] }
    core.source_files = 'Sources/CaliperSDK/**/*.swift'
  end

  s.default_subspecs = ['Core']
end
