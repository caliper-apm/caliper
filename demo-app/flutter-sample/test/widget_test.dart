import 'dart:convert';
import 'dart:typed_data';

import 'package:caliper_flutter/caliper_flutter.dart';
import 'package:caliper_flutter_sample/main.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingBridge implements CaliperPlatformBridge {
  final List<String> scenes = <String>[];
  final List<Map<String, Object?>> events = <Map<String, Object?>>[];

  @override
  Future<void> initializeNative({
    required String endpointUrl,
    String? apiKey,
    required String appId,
    required String env,
    required String appVersion,
    required String buildNumber,
    String? gitSha,
    String? userHash,
    required String adapter,
    required bool disableNativeFluency,
    required bool disableNativeAutoScenes,
    List<String> tracePropagationTargets = const <String>[],
  }) async {}

  @override
  Future<void> setScene(String scene) async => scenes.add(scene);

  @override
  Future<void> addBreadcrumb(String category, String message) async {}

  @override
  Future<void> markRuntimeInitDone() async {}

  @override
  Future<void> markFirstContentFrame({double? runtimeInitMs}) async {}

  @override
  Future<void> enqueueEvent({
    required String kind,
    required String scene,
    String? windowId,
    String? eventId,
    required String payloadJson,
    bool bypassSampling = false,
  }) async {
    events.add(<String, Object?>{
      'kind': kind,
      'scene': scene,
      'windowId': windowId,
      'eventId': eventId,
      'payload': jsonDecode(payloadJson),
      'bypassSampling': bypassSampling,
    });
  }

  @override
  Future<void> recordDiagnosticArtifact({
    required String artifactType,
    required String triggerEventId,
    required String triggerKind,
    required String contentType,
    required Uint8List bytes,
    int? widthPx,
    int? heightPx,
    String? scene,
  }) async {}

  @override
  Future<void> flush() async {}
}

void main() {
  tearDown(() async {
    await CaliperFlutter.dispose();
  });

  testWidgets('navigates catalog, checkout journey, and chaos lab with Caliper telemetry',
      (WidgetTester tester) async {
    final bridge = _RecordingBridge();
    await CaliperFlutter.init(
      const CaliperFlutterConfig(
        endpointUrl: 'http://127.0.0.1:8080',
        appId: 'dev.caliper.flutter',
        appVersion: '2.0.0',
        buildNumber: '200',
        enableAutoHttpTracking: false,
        autoMarkFirstContentFrame: false,
        flushInterval: Duration.zero,
      ),
      bridge: bridge,
    );

    await tester.pumpWidget(const CaliperFlutterSampleApp());
    await tester.pumpAndSettle();

    expect(find.text('Caliper Flutter APM Sample'), findsOneWidget);

    // 1. Open Checkout screen and run local multi-stage business journey.
    await tester.tap(find.text('Checkout Flow (Multi-Stage Journey + W3C Trace)'));
    await tester.pumpAndSettle();
    expect(bridge.scenes, contains('flutter_checkout'));

    await tester.tap(find.text('Run Local Journey Only (No Network)'));
    await tester.pumpAndSettle(const Duration(milliseconds: 200));

    expect(find.text('Order succeeded (journey recorded)'), findsOneWidget);
    final journeyEv = bridge.events.firstWhere((e) => e['kind'] == 'custom_scene');
    final jPayload = journeyEv['payload'] as Map<String, dynamic>;
    expect(jPayload['journey_name'], 'checkout_submit');
    expect((jPayload['stages'] as List<dynamic>).length, 3);

    // 2. Navigate back and open Chaos Lab to capture a handled Dart error.
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Flutter Chaos Lab (1-Tap Fault Injection)'));
    await tester.pumpAndSettle();
    expect(bridge.scenes, contains('flutter_chaos_lab'));

    await tester.tap(find.text('1. Capture Handled Dart Error (AOT DWARF Ready)'));
    await tester.pumpAndSettle();

    final crashEv = bridge.events.firstWhere((e) => e['kind'] == 'crash');
    expect(crashEv['bypassSampling'], isTrue);
    final cPayload = crashEv['payload'] as Map<String, dynamic>;
    expect(cPayload['exception_type'], 'StateError');
  });
}
