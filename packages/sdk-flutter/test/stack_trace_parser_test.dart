import 'package:caliper_flutter/caliper_flutter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DartStackTraceParser', () {
    test('parses symbolic Dart stack traces with in_app classification', () {
      const trace = '''
#0      CheckoutController.submitOrder (package:shop_app/checkout/controller.dart:142:7)
#1      _InkResponseState.handleTap (package:flutter/src/material/ink_well.dart:1170:21)
<asynchronous suspension>
#2      _rootRun (dart:async/zone.dart:1399:13)
''';
      final parsed = DartStackTraceParser.parse(trace);
      expect(parsed.obfuscated, isFalse);
      expect(parsed.frames.length, 3);

      expect(parsed.frames[0].module, 'package:shop_app');
      expect(parsed.frames[0].symbol, 'CheckoutController.submitOrder');
      expect(
          parsed.frames[0].file, 'package:shop_app/checkout/controller.dart');
      expect(parsed.frames[0].line, 142);
      expect(parsed.frames[0].inApp, isTrue);

      expect(parsed.frames[1].inApp, isFalse);
      expect(parsed.frames[2].inApp, isFalse);

      final fp = DartStackTraceParser.buildFingerprint('StateError', parsed);
      expect(fp, 'flutter-StateError-CheckoutController.submitOrder_142');
    });

    test(
        'parses Android Release AOT obfuscated --split-debug-info stack traces',
        () {
      const aotTrace = '''
Warning: This VM has been configured to produce stack traces that violate the Dart standard.
*** *** *** *** *** *** *** *** *** *** *** *** *** *** *** ***
pid: 12345, tid: 12367, name 1.ui
os: android arch: arm64 comp: no sim: no
build_id: '8a9b0c1d2e3f4a5b6c7d8e9f0a1b2c3d'
isolate_dso_base: 7a12000000, vm_dso_base: 7a12000000
isolate_instructions: 7a1204b000, vm_instructions: 7a12040000
    #00 abs 0000007a1213c4f8 virt 00000000000fc4f8 _kDartIsolateSnapshotInstructions+0xf14f8
    #01 abs 0000007a1213a110 virt 00000000000fa110 _kDartIsolateSnapshotInstructions+0xef110
    #02 abs 0000007a12040220 virt 0000000000000220 _kDartVmSnapshotInstructions+0x220
''';
      final parsed = DartStackTraceParser.parse(aotTrace);
      expect(parsed.obfuscated, isTrue);
      expect(parsed.buildId, '8a9b0c1d2e3f4a5b6c7d8e9f0a1b2c3d');
      expect(parsed.os, 'android');
      expect(parsed.arch, 'arm64');
      expect(parsed.threadName, '1.ui');
      expect(parsed.frames.length, 3);

      expect(parsed.frames[0].module, 'libapp.so');
      expect(parsed.frames[0].address, '0xfc4f8');
      expect(parsed.frames[0].buildId, '8a9b0c1d2e3f4a5b6c7d8e9f0a1b2c3d');
      expect(
          parsed.frames[0].symbol, '_kDartIsolateSnapshotInstructions+0xf14f8');
      expect(parsed.frames[0].inApp, isTrue);

      expect(parsed.frames[2].inApp, isFalse);

      final fp = DartStackTraceParser.buildFingerprint('StateError', parsed);
      expect(fp, 'flutter-StateError-0xfc4f8');
    });

    test('sets iOS App module for iOS Release AOT obfuscated stack traces', () {
      const iosTrace = '''
os: ios arch: arm64 comp: no sim: no
build_id: 'AABBCCDD11223344556677889900EEFF'
    #00 abs 0000000104a1b2c0 virt 000000000004b2c0 _kDartIsolateSnapshotInstructions+0x402c0
''';
      final parsed = DartStackTraceParser.parse(iosTrace);
      expect(parsed.obfuscated, isTrue);
      expect(parsed.frames.single.module, 'App');
      expect(parsed.frames.single.buildId, 'aabbccdd11223344556677889900eeff');
      expect(parsed.frames.single.address, '0x4b2c0');
    });
  });
}
