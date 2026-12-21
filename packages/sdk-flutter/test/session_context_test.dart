import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:caliper_flutter/caliper_flutter.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class _ZeroRandom implements math.Random {
  @override
  bool nextBool() => false;

  @override
  double nextDouble() => 0.0;

  @override
  int nextInt(int max) => 0;
}

class _SessionFakeBridge implements CaliperPlatformBridge {
  final List<String> scenes = <String>[];
  final List<Map<String, String>> breadcrumbs = <Map<String, String>>[];
  final List<Map<String, Object?>> events = <Map<String, Object?>>[];
  final List<Map<String, Object?>> artifacts = <Map<String, Object?>>[];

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
  Future<void> setScene(String scene) async {
    scenes.add(scene);
  }

  @override
  Future<void> addBreadcrumb(String category, String message) async {
    breadcrumbs.add(<String, String>{'category': category, 'message': message});
  }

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
      'payload': jsonDecode(payloadJson) as Map<String, dynamic>,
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
  Future<void> flush() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    await CaliperFlutter.dispose();
  });

  test(
      'addBreadcrumb normalizes before forwarding and captureException attaches bounded breadcrumbs',
      () async {
    var wall = 1763540000000;
    final bridge = _SessionFakeBridge();
    await CaliperFlutter.init(
      const CaliperFlutterConfig(
        endpointUrl: 'http://127.0.0.1:8080',
        appId: 'dev.caliper.flutter',
        appVersion: '2.1.0',
        buildNumber: '210',
        enableAutoHttpTracking: false,
        autoMarkFirstContentFrame: false,
        flushInterval: Duration.zero,
      ),
      bridge: bridge,
      nowMs: () => wall,
    );

    wall += 1;
    CaliperFlutter.addBreadcrumb('', 'empty category fallback');
    wall += 1;
    CaliperFlutter.addBreadcrumb('日本語カテゴリー名前が長すぎる', 'x' * 300);
    await Future<void>.delayed(Duration.zero);

    expect(bridge.breadcrumbs[0]['category'], 'custom');
    expect(bridge.breadcrumbs[1]['category'], '日本語カテゴリー名前');
    expect(
        CaliperSessionContext.utf8ByteLength(bridge.breadcrumbs[1]['message']!),
        256);

    for (var i = 0; i < 200; i += 1) {
      wall += 1;
      CaliperFlutter.addBreadcrumb('log', '\b\f' * 128);
    }
    expect(CaliperFlutter.breadcrumbsSnapshot().length, 200);

    CaliperFlutter.captureException(StateError('boom'), StackTrace.empty,
        fatal: true);
    await Future<void>.delayed(Duration.zero);

    final crash = bridge.events.firstWhere((e) => e['kind'] == 'crash');
    final payload = crash['payload'] as Map<String, dynamic>;
    final attached = payload['breadcrumbs'] as List<dynamic>;
    expect(attached.length, 57);
    expect(payload.containsKey('session_id'), isFalse);
  });

  test(
      'CaliperNavigatorObserver tracks screen_load TTID, optional TTFD, abort, and timeout',
      () async {
    var wall = 1763540000000;
    var mono = 1000.0;
    final bridge = _SessionFakeBridge();
    final postFrameQueue = <void Function()>[];
    final timers = <void Function()>[];

    await CaliperFlutter.init(
      const CaliperFlutterConfig(
        endpointUrl: 'http://127.0.0.1:8080',
        appId: 'dev.caliper.flutter',
        appVersion: '2.1.0',
        buildNumber: '210',
        enableAutoHttpTracking: false,
        autoMarkFirstContentFrame: false,
        flushInterval: Duration.zero,
      ),
      bridge: bridge,
      nowMs: () => wall,
      monotonicNowMs: () => mono,
    );

    final observer = CaliperNavigatorObserver(
      waitForFullDisplayPredicate: (name) => name == 'checkout',
      onScreenLoadStart: (name,
          {required waitForFullDisplay, required timeoutMs}) {
        return CaliperFlutter.startScreenLoad(
          name,
          scene: name,
          waitForFullDisplay: waitForFullDisplay,
          timeoutMs: timeoutMs,
          scheduleTimeout: (cb, _) {
            timers.add(cb);
            return () {};
          },
        );
      },
      schedulePostFrame: postFrameQueue.add,
    );

    // 1. Standard push -> first post-frame callback emits TTID only (no ttfd_ms).
    final homeRoute = PageRouteBuilder<void>(
      settings: const RouteSettings(name: '/home'),
      pageBuilder: (_, __, ___) => const SizedBox.shrink(),
    );
    observer.didPush(homeRoute, null);
    wall -= 5000; // wall clock shift must not affect monotonic TTID
    mono += 48.0;
    postFrameQueue.removeAt(0)();
    await Future<void>.delayed(Duration.zero);

    final homeEv = bridge.events.firstWhere((e) =>
        e['kind'] == 'screen_load' &&
        (e['payload'] as Map)['screen_name'] == 'home');
    final homePayload = homeEv['payload'] as Map<String, dynamic>;
    expect(homePayload['result'], 'success');
    expect(homePayload['ttid_ms'], 48.0);
    expect(homePayload.containsKey('ttfd_ms'), isFalse);

    // 2. waitForFullDisplay route -> TTID + reportFullyDrawn emits both.
    final checkoutRoute = PageRouteBuilder<void>(
      settings: const RouteSettings(name: '/checkout'),
      pageBuilder: (_, __, ___) => const SizedBox.shrink(),
    );
    observer.didPush(checkoutRoute, homeRoute);
    mono += 60.0;
    postFrameQueue.removeAt(0)();
    mono += 190.0;
    CaliperFlutter.reportFullyDrawn(screenName: 'checkout');
    await Future<void>.delayed(Duration.zero);

    final checkoutEv = bridge.events.firstWhere(
      (e) =>
          e['kind'] == 'screen_load' &&
          (e['payload'] as Map)['screen_name'] == 'checkout',
    );
    final checkoutPayload = checkoutEv['payload'] as Map<String, dynamic>;
    expect(checkoutPayload['result'], 'success');
    expect(checkoutPayload['ttid_ms'], 60.0);
    expect(checkoutPayload['ttfd_ms'], 250.0);

    // 3. Popped before first frame -> aborted (no ttid_ms / ttfd_ms).
    final detailsRoute = PageRouteBuilder<void>(
      settings: const RouteSettings(name: '/details'),
      pageBuilder: (_, __, ___) => const SizedBox.shrink(),
    );
    observer.didPush(detailsRoute, checkoutRoute);
    mono += 20.0;
    observer.didPop(detailsRoute, checkoutRoute);
    await Future<void>.delayed(Duration.zero);

    final abortedEv = bridge.events.firstWhere(
      (e) =>
          e['kind'] == 'screen_load' &&
          (e['payload'] as Map)['screen_name'] == 'details',
    );
    final abortedPayload = abortedEv['payload'] as Map<String, dynamic>;
    expect(abortedPayload['result'], 'aborted');
    expect(abortedPayload.containsKey('ttid_ms'), isFalse);
    expect(abortedPayload.containsKey('ttfd_ms'), isFalse);

    // 4. 30s timeout -> result: timeout (no ttid_ms / ttfd_ms).
    final profileRoute = PageRouteBuilder<void>(
      settings: const RouteSettings(name: '/profile'),
      pageBuilder: (_, __, ___) => const SizedBox.shrink(),
    );
    observer.didPush(profileRoute, checkoutRoute);
    timers.last();
    await Future<void>.delayed(Duration.zero);

    final timeoutEv = bridge.events.firstWhere(
      (e) =>
          e['kind'] == 'screen_load' &&
          (e['payload'] as Map)['screen_name'] == 'profile',
    );
    final timeoutPayload = timeoutEv['payload'] as Map<String, dynamic>;
    expect(timeoutPayload['result'], 'timeout');
    expect(timeoutPayload.containsKey('ttid_ms'), isFalse);
    expect(timeoutPayload.containsKey('ttfd_ms'), isFalse);
  });

  test(
      'CaliperFlutter.startSpan supports parent/child spans, sanitization, and clamped checkpoints',
      () async {
    var wall = 1763540000100;
    var mono = 2000.0;
    final bridge = _SessionFakeBridge();
    await CaliperFlutter.init(
      const CaliperFlutterConfig(
        endpointUrl: 'http://127.0.0.1:8080',
        appId: 'dev.caliper.flutter',
        appVersion: '2.1.0',
        buildNumber: '210',
        enableAutoHttpTracking: false,
        autoMarkFirstContentFrame: false,
        flushInterval: Duration.zero,
      ),
      bridge: bridge,
      nowMs: () => wall,
      monotonicNowMs: () => mono,
    );

    final root = CaliperFlutter.startSpan(
      'checkout_submit',
      attributes: <String, Object?>{
        'Bad Key': 'dropped',
        'cart.items': 2,
        'http.method': 'POST',
      },
      random: _ZeroRandom(),
    );
    mono += 30.0;
    root.addCheckpoint('validate');
    root.addCheckpoint('future', offsetMs: 999999.0);

    final child = CaliperFlutter.startSpan('payment_rpc',
        parent: root, random: _ZeroRandom());
    expect(child.traceId, root.traceId);
    expect(child.parentSpanId, root.spanId);
    expect(child.spanId, isNot(root.spanId));

    mono += 50.0;
    child.end(status: 'error');
    wall -= 9000;
    root.end(status: 'ok');
    await Future<void>.delayed(Duration.zero);

    final spanEvents = bridge.events.where((e) => e['kind'] == 'span').toList();
    expect(spanEvents.length, 2);

    final childPayload = spanEvents[0]['payload'] as Map<String, dynamic>;
    final rootPayload = spanEvents[1]['payload'] as Map<String, dynamic>;

    expect(childPayload['trace_id'], rootPayload['trace_id']);
    expect(childPayload['parent_span_id'], rootPayload['span_id']);
    expect(childPayload['duration_ms'], 50.0);
    expect(childPayload['status'], 'error');

    expect(rootPayload.containsKey('parent_span_id'), isFalse);
    expect(rootPayload['duration_ms'], 80.0);
    expect(rootPayload['attributes'], <String, String>{
      'cart.items': '2',
      'http.method': 'POST',
    });
    final cps = rootPayload['checkpoints'] as List<dynamic>;
    expect(cps.length, 2);
    expect((cps[0] as Map)['offset_ms'], 30.0);
    expect((cps[1] as Map)['offset_ms'], 80.0);
    expect(rootPayload.containsKey('session_id'), isFalse);
  });
}
