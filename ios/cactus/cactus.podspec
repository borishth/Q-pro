#
# Links Cactus' prebuilt engine into the Runner binary.
#
# The archives under lib/ are static, and iOS links static libraries
# straight into the app, so there is no .so to open at runtime:
# core/services/cactus_engine.dart uses DynamicLibrary.process() on iOS and
# finds the symbols already in the process.
#
# A local pod rather than Xcode project edits, so the integration is
# reviewable text and survives Flutter regenerating the project. Add it to
# ios/Podfile (see the `cactus` line there) and `pod install`.
#
# Device and simulator slices are separate archives: they cannot be merged
# into a single .a (that needs an .xcframework), so the search path is
# chosen per SDK below.
#
Pod::Spec.new do |s|
  s.name             = 'cactus'
  s.version          = '4.0.0'
  s.summary          = 'Cactus on-device inference engine (Whistle speech-to-text).'
  s.description      = <<~DESC
    Prebuilt Cactus 4.0.0 engine, vendored from
    huggingface.co/Cactus-Compute/cactus. Used by Q-Pro for offline
    dictation with the bundled Whistle model.
  DESC
  s.homepage         = 'https://cactuscompute.com'
  s.license          = { :type => 'Apache-2.0' }
  s.author           = { 'Cactus Compute' => 'founders@cactuscompute.com' }
  s.source           = { :path => '.' }
  s.platform         = :ios, '12.0'

  # Published for anyone reading the FFI bindings in
  # core/services/cactus_engine.dart; no iOS code compiles against it.
  s.source_files        = 'Headers/*.h'
  s.public_header_files  = 'Headers/*.h'

  # CocoaPods links a vendored library into the app target and adds the
  # -lcactus flag itself, so nothing else has to.
  s.vendored_libraries = 'lib/ios-arm64/libcactus.a',
                         'lib/ios-sim-arm64/libcactus.a'

  # The engine is C++ and throws, so the app needs the C++ runtime.
  s.libraries = 'c++'

  s.pod_target_xcconfig = {
    # Both slices are declared above, so the linker is pointed at the right
    # one for whatever is being built.
    'LIBRARY_SEARCH_PATHS[sdk=iphoneos*]' =>
      '"$(PODS_TARGET_SRCROOT)/lib/ios-arm64"',
    'LIBRARY_SEARCH_PATHS[sdk=iphonesimulator*]' =>
      '"$(PODS_TARGET_SRCROOT)/lib/ios-sim-arm64"',
    # Cactus publishes arm64 only — no armv7 device slice, no x86_64
    # simulator slice. An Intel Mac has to use a real device.
    'VALID_ARCHS' => 'arm64',
    # The twelve entry points are reached over FFI by name, never called
    # from compiled code, so to the linker they look like dead weight.
    'DEAD_CODE_STRIPPING' => 'NO',
  }
end
