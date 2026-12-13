#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
#
Pod::Spec.new do |s|
  s.name             = 'burn_transport'
  s.version          = '0.1.0'
  s.summary          = 'BurnDrop native proximity (BLE/UWB/RSSI) and off-grid P2P transport plugin.'
  s.description      = <<-DESC
Native iOS CoreBluetooth, NearbyInteraction, CoreMotion, MultipeerConnectivity,
Network Bonjour, NEHotspotConfigurationManager, and optional iOS 26+ WiFiAware
transport implementation bridged via Pigeon.
                       DESC
  s.homepage         = 'https://github.com/burndrop/burndrop'
  s.license          = { :type => 'MIT' }
  s.author           = { 'BurnDrop' => 'dev@burndrop.local' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*.swift'
  s.dependency 'Flutter'
  s.platform         = :ios, '15.0'
  s.swift_version    = '5.9'

  s.frameworks = [
    'CoreBluetooth',
    'CoreMotion',
    'MultipeerConnectivity',
    'NearbyInteraction',
    'Network',
    'NetworkExtension',
    'UIKit'
  ]

  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
