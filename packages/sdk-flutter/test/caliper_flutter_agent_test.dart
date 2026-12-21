import 'dart:convert';
import 'dart:typed_data';

import 'package:caliper_flutter/caliper_flutter.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeBridge implements CaliperPlatformBridge {
  bool initializedNative = false;
  bool runtimeInitDone = false;
  bool firstFrameMarked = false;
  int flushCount = 0;
  final List<String> scenes = <String>[];
  final List<Map<String, Object?>> events = <Map<String, Object?>>[];
  final List<Map<String, Object?>> artifacts = <Map<String, Object?>>[];
  final List<String> breadcrumbs = <String>[];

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
  }) async {
    initializedNative = true;
  }

  @override
  Future<void> setScene(String scene) async {
    scenes.add(scene);
  }

  @override
  Future<void> addBreadcrumb(String category, String message) async {
    breadcrumbs.add('$category:$message');
  }

  @override
  Future<void> markRuntimeInitDone() async {
    runtimeInitDone = true;
  }

  @override
  Future<void> markFirstContentFrame({double? runtimeInitMs}) async {
    firstFrameMarked = true;
  }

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
  }) async {
    artifacts.add(<String, Object?>{
      'artifactType': artifactType,
      'triggerEventId': triggerEventId,
      'triggerKind': triggerKind,
      'contentType': contentType,
      'bytes': bytes,
      'widthPx': widthPx,
      'heightPx': heightPx,
      'scene': scene,
    });
  }

  @override
  Future<void> flush() async {
    flushCount += 1;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    await CaliperFlutter.dispose();
  });

  test(
      'CaliperFlutter lifecycle, journeys, crash capture, and navigator observer',
      () async {
    var now = 10000;
    final bridge = _FakeBridge();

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
      nowMs: () => now,
      refreshRateHzProvider: () => 60.0,
    );

    expect(bridge.initializedNative, isTrue);
    expect(bridge.runtimeInitDone, isTrue);

    await CaliperFlutter.markFirstContentFrame();
    expect(bridge.firstFrameMarked, isTrue);

    // Route transition via CaliperNavigatorObserver
    final observer = CaliperNavigatorObserver();
    observer.didPush(
      PageRouteBuilder<void>(
        settings: const RouteSettings(name: '/checkout'),
        pageBuilder: (_, __, ___) => const SizedBox.shrink(),
      ),
      null,
    );
    await Future<void>.delayed(Duration.zero);
    expect(CaliperFlutter.currentScene, 'checkout');
    expect(bridge.scenes, contains('checkout'));

    // Multi-stage custom business journey
    final journey = CaliperFlutter.startJourney('checkout_submit');
    now += 80;
    journey.markStage('validate_cart');
    now += 140;
    journey.markStage('payment_rpc');
    journey.finish(status: 'success');
    await Future<void>.delayed(Duration.zero);

    final journeyEv =
        bridge.events.firstWhere((e) => e['kind'] == 'custom_scene');
    final jPayload = journeyEv['payload'] as Map<String, dynamic>;
    expect(jPayload['journey_name'], 'checkout_submit');
    expect(jPayload['duration_ms'], 220.0);
    expect((jPayload['stages'] as List<dynamic>).length, 2);

    // Dart AOT obfuscated crash capture bypasses sampling and flushes immediately
    CaliperFlutter.captureException(
      StateError('empty cart'),
      StackTrace.fromString(
        "os: android arch: arm64 comp: no sim: no\n"
        "build_id: '8a9b0c1d2e3f4a5b6c7d8e9f0a1b2c3d'\n"
        "    #00 abs 0000007a1213c4f8 virt 00000000000fc4f8 _kDartIsolateSnapshotInstructions+0xf14f8\n",
      ),
      fatal: true,
    );
    await Future<void>.delayed(Duration.zero);

    final crashEv = bridge.events.firstWhere((e) => e['kind'] == 'crash');
    expect(crashEv['bypassSampling'], isTrue);
    expect(
      RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')
          .hasMatch(crashEv['eventId'] as String),
      isTrue,
    );
    // Default OFF: no diagnostic artifacts captured when enableCrashDiagnosticArtifacts is false.
    expect(bridge.artifacts, isEmpty);
    final cPayload = crashEv['payload'] as Map<String, dynamic>;
    expect(cPayload['fingerprint'], 'flutter-StateError-0xfc4f8');
    final frames = cPayload['frames'] as List<dynamic>;
    expect((frames.first as Map<String, dynamic>)['build_id'],
        '8a9b0c1d2e3f4a5b6c7d8e9f0a1b2c3d');
    expect(bridge.flushCount, greaterThanOrEqualTo(1));
  });

  test(
      'attachToExistingNative skips native re-initialization for Add-to-App hosts',
      () async {
    final bridge = _FakeBridge();
    await CaliperFlutter.init(
      const CaliperFlutterConfig(
        endpointUrl: 'http://127.0.0.1:8080',
        appId: 'dev.caliper.hybrid',
        appVersion: '2.0.0',
        buildNumber: '200',
        attachToExistingNative: true,
        enableAutoHttpTracking: false,
        autoMarkFirstContentFrame: false,
        flushInterval: Duration.zero,
      ),
      bridge: bridge,
    );
    expect(bridge.initializedNative, isFalse);
    expect(bridge.runtimeInitDone, isTrue);
  });
}
