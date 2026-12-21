import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' show ErrorCallback, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'diagnostic_artifact.dart';
import 'fluency_tracker.dart';
import 'http_overrides.dart';
import 'method_channel_bridge.dart';
import 'session_context.dart';
import 'stack_trace_parser.dart';

/// Configuration for `CaliperFlutter.init`.
class CaliperFlutterConfig {
  const CaliperFlutterConfig({
    required this.endpointUrl,
    this.apiKey,
    required this.appId,
    this.env = 'prod',
    required this.appVersion,
    required this.buildNumber,
    this.gitSha,
    this.userHash,
    this.adapter = 'flutter',
    this.attachToExistingNative = false,
    this.pureFlutterMode = true,
    this.enableFluencyTracking = true,
    this.enableErrorTracking = true,
    this.enableAutoHttpTracking = true,
    this.autoMarkFirstContentFrame = true,
    this.enableCrashDiagnosticArtifacts = false,
    this.flushInterval = const Duration(seconds: 30),
    this.apiAllowlist = const <Pattern>[],
    this.tracePropagationTargets = const <Pattern>[],
    this.emitTransportSamples = true,
    this.isBusinessError,
    this.extraFrameworkPackages = const <String>[],
  });

  final String endpointUrl;
  final String? apiKey;
  final String appId;
  final String env;
  final String appVersion;
  final String buildNumber;
  final String? gitSha;
  final String? userHash;

  /// Defaults to `'flutter'`. Set to `'native'` if sharing a native-host release bucket.
  final String adapter;

  /// Set `true` in Add-to-App hybrid hosts that already called
  /// `CaliperAndroidAgent.install` / `CaliperIOSAgent.install` natively.
  final bool attachToExistingNative;

  /// When `true` (pure Flutter apps), disables redundant Native Activity
  /// `FrameMetrics` / `CADisplayLink` and automatic Activity/VC scene overrides
  /// so `flutter_frame_timings` and Flutter routes remain the single source of truth.
  final bool pureFlutterMode;

  final bool enableFluencyTracking;
  final bool enableErrorTracking;
  final bool enableAutoHttpTracking;
  final bool autoMarkFirstContentFrame;

  /// Opt-in post-crash masked wireframe screenshot & Zero-PII layout snapshot
  /// capture (default `false`). Even when opted in locally, native Android and
  /// iOS plugins additionally gate recording behind the remote policy collector
  /// `"diagnostic_artifact"` (default OFF) and capture runs strictly once on a
  /// fatal crash — never continuously.
  final bool enableCrashDiagnosticArtifacts;

  final Duration flushInterval;
  final List<Pattern> apiAllowlist;
  final List<Pattern> tracePropagationTargets;
  final bool emitTransportSamples;
  final bool Function(int statusCode, Uri uri)? isBusinessError;
  final List<String> extraFrameworkPackages;
}

/// Ordered child stage inside a custom business journey waterfall.
class CaliperJourneyStage {
  const CaliperJourneyStage({
    required this.name,
    required this.durationMs,
  });

  final String name;
  final double durationMs;

  Map<String, Object?> toJson() => <String, Object?>{
        'name': name.length <= 48 ? name : name.substring(0, 48),
        'duration_ms':
            durationMs.isFinite && durationMs >= 0 ? durationMs : 0.0,
      };
}

/// Handle for recording multi-stage custom business journeys cleanly.
class CaliperJourneyHandle {
  CaliperJourneyHandle._({
    required this.journeyName,
    required this.scene,
    required int Function() nowMs,
    required void Function({
      required String journeyName,
      required String status,
      required double durationMs,
      required List<CaliperJourneyStage> stages,
      String? errorCode,
      String? scene,
    }) onFinish,
  })  : _nowMs = nowMs,
        _onFinish = onFinish,
        _startedMs = nowMs(),
        _lastStageMs = nowMs();

  final String journeyName;
  final String scene;
  final int Function() _nowMs;
  final void Function({
    required String journeyName,
    required String status,
    required double durationMs,
    required List<CaliperJourneyStage> stages,
    String? errorCode,
    String? scene,
  }) _onFinish;

  final int _startedMs;
  int _lastStageMs;
  final List<CaliperJourneyStage> _stages = <CaliperJourneyStage>[];
  bool _finished = false;

  /// Marks the end of a named stage, recording elapsed duration since the previous checkpoint.
  void markStage(String name, {double? durationMs}) {
    if (_finished || _stages.length >= 16) return;
    final now = _nowMs();
    final elapsed =
        durationMs ?? (now - _lastStageMs).clamp(0, 600000).toDouble();
    _lastStageMs = now;
    _stages.add(CaliperJourneyStage(name: name, durationMs: elapsed));
  }

  /// Completes the journey with explicit terminal status (`success` | `failure` | `cancelled` | `timeout`).
  void finish({
    String status = 'success',
    String? errorCode,
    double? durationMs,
  }) {
    if (_finished) return;
    _finished = true;
    final totalMs =
        durationMs ?? (_nowMs() - _startedMs).clamp(0, 600000).toDouble();
    _onFinish(
      journeyName: journeyName,
      status: status,
      durationMs: totalMs,
      stages: List<CaliperJourneyStage>.unmodifiable(_stages),
      errorCode: errorCode,
      scene: scene,
    );
  }
}

/// First-class Flutter APM agent attaching Dart/Flutter observability directly
/// onto Caliper's Native Android & iOS SDKs.
class CaliperFlutter {
  CaliperFlutter._();

  static bool _initialized = false;
  static late CaliperFlutterConfig _config;
  static late CaliperPlatformBridge _bridge;
  static int Function() _nowMs = () => DateTime.now().millisecondsSinceEpoch;
  static final Stopwatch _monotonicWatch = Stopwatch()..start();
  static double Function() _monotonicNowMs =
      () => _monotonicWatch.elapsedMicroseconds / 1000.0;

  static final CaliperBreadcrumbRing _breadcrumbs = CaliperBreadcrumbRing();
  static final List<CaliperScreenLoadHandle> _activeScreenLoads =
      <CaliperScreenLoadHandle>[];

  static CaliperFluencyTracker? _fluencyTracker;
  static CaliperNetworkAggregator? _networkAggregator;
  static HttpOverrides? _previousHttpOverrides;
  static bool _httpOverridesInstalled = false;

  static FlutterExceptionHandler? _previousFlutterErrorHandler;
  static ErrorCallback? _previousPlatformErrorHandler;
  static bool _errorHooksInstalled = false;

  static Timer? _flushTimer;
  static _CaliperLifecycleObserver? _lifecycleObserver;
  static String _currentScene = 'startup';
  static int _windowSeq = 0;
  static bool _firstFrameMarked = false;

  static bool get isInitialized => _initialized;
  static String get currentScene => _currentScene;

  /// Initializes Caliper Flutter APM and bridges onto Native `CaliperAndroidAgent` / `CaliperIOSAgent`.
  static Future<void> init(
    CaliperFlutterConfig config, {
    CaliperPlatformBridge? bridge,
    int Function()? nowMs,
    double Function()? monotonicNowMs,
    double Function()? refreshRateHzProvider,
  }) async {
    if (_initialized) return;
    _config = config;
    _bridge = bridge ?? MethodChannelCaliperBridge();
    _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);
    _monotonicNowMs = monotonicNowMs ??
        (nowMs != null
            ? () => nowMs().toDouble()
            : () => _monotonicWatch.elapsedMicroseconds / 1000.0);
    _breadcrumbs.clear();
    _cancelActiveScreenLoads();
    _currentScene = 'startup';
    _windowSeq = 0;
    _firstFrameMarked = false;

    try {
      if (!config.attachToExistingNative) {
        final stringTargets = config.tracePropagationTargets
            .whereType<String>()
            .toList(growable: false);
        await _bridge.initializeNative(
          endpointUrl: config.endpointUrl,
          apiKey: config.apiKey,
          appId: config.appId,
          env: config.env,
          appVersion: config.appVersion,
          buildNumber: config.buildNumber,
          gitSha: config.gitSha,
          userHash: config.userHash,
          adapter: config.adapter,
          disableNativeFluency: config.pureFlutterMode,
          disableNativeAutoScenes: config.pureFlutterMode,
          tracePropagationTargets: stringTargets,
        );
      }

      // Stamp runtime init completion on Native's monotonic clock (zero drift).
      await _bridge.markRuntimeInitDone();
    } catch (_) {
      // Fail-closed: never crash host startup if platform channel is unavailable.
    }

    _networkAggregator = CaliperNetworkAggregator(nowMs: _nowMs);

    if (config.enableAutoHttpTracking &&
        (config.apiAllowlist.isNotEmpty ||
            config.tracePropagationTargets.isNotEmpty)) {
      _installHttpOverrides(config);
    }

    if (config.enableFluencyTracking) {
      _fluencyTracker = CaliperFluencyTracker(
        nowMs: _nowMs,
        refreshRateHzProvider: refreshRateHzProvider,
      )..attach();
    }

    if (config.enableErrorTracking) {
      _installErrorHooks();
    }

    if (config.flushInterval > Duration.zero) {
      _flushTimer = Timer.periodic(config.flushInterval, (_) {
        unawaited(flushWindow());
      });
    }

    try {
      final binding = WidgetsBinding.instance;
      _lifecycleObserver = _CaliperLifecycleObserver(onPaused: () {
        unawaited(flushWindow(flushNative: true));
      });
      binding.addObserver(_lifecycleObserver!);

      if (config.autoMarkFirstContentFrame) {
        binding.addPostFrameCallback((_) {
          unawaited(markFirstContentFrame());
        });
      }
    } catch (_) {
      // Allows headless Dart test environments without WidgetsBinding.
    }

    _initialized = true;
  }

  /// Synchronizes the active route/scene and atomically flushes the outgoing
  /// scene's fluency and network windows so metrics never bleed across screens.
  static void setScene(String scene) {
    if (!_initialized) return;
    final clean = scene.trim().isEmpty ? 'unknown' : scene.trim();
    if (clean == _currentScene) return;

    unawaited(flushWindow(overrideScene: _currentScene));
    _currentScene = clean;
    _breadcrumbs.add(
      timestampMs: _nowMs(),
      category: 'navigation',
      message: 'scene:$clean',
      nowMs: _nowMs,
    );
    _networkAggregator?.resetObservation();
    _fluencyTracker?.resetWindow();
    unawaited(_safeBridge(() => _bridge.setScene(clean)));
  }

  /// Normalizes a bounded pre-fault breadcrumb per `spec/session-context-contract.md`,
  /// stores it in the local 200-item ring, and forwards normalized fields to Native.
  static void addBreadcrumb(String category, String message) {
    if (!_initialized) return;
    final crumb = _breadcrumbs.add(
      timestampMs: _nowMs(),
      category: category,
      message: message,
      nowMs: _nowMs,
    );
    unawaited(
      _safeBridge(() => _bridge.addBreadcrumb(crumb.category, crumb.message)),
    );
  }

  /// Returns a chronological snapshot of breadcrumbs buffered in the Flutter adapter ring.
  static List<CaliperBreadcrumb> breadcrumbsSnapshot() =>
      _breadcrumbs.snapshot();

  /// Starts tracking a screen's TTID (and optional TTFD via [reportFullyDrawn]).
  /// Emits a `screen_load` event through the Native bridge so Native attaches `session_id`.
  static CaliperScreenLoadHandle startScreenLoad(
    String screenName, {
    String? scene,
    bool waitForFullDisplay = false,
    int timeoutMs = CaliperSessionContext.screenLoadTimeoutMs,
    TimeoutScheduler? scheduleTimeout,
  }) {
    late final CaliperScreenLoadHandle handle;
    handle = CaliperScreenLoadHandle(
      screenName: screenName,
      scene: scene ?? _currentScene,
      waitForFullDisplay: waitForFullDisplay,
      timeoutMs: timeoutMs,
      monotonicNowMs: _monotonicNowMs,
      scheduleTimeout: scheduleTimeout,
      onComplete: (ScreenLoadPayload payload, String targetScene) {
        if (!_initialized) return;
        unawaited(_safeBridge(() => _bridge.enqueueEvent(
              kind: 'screen_load',
              scene: targetScene,
              payloadJson: jsonEncode(payload.toJson()),
            )));
      },
      onClosed: () {
        _activeScreenLoads.remove(handle);
      },
    );
    _activeScreenLoads.add(handle);
    return handle;
  }

  /// Explicitly reports Time to Full Display (TTFD) for the active screen load
  /// (optionally filtered by [screenName]). Never imputes TTFD when not called.
  static ScreenLoadPayload? reportFullyDrawn({String? screenName}) {
    final target = screenName != null
        ? CaliperSessionContext.normalizeScreenName(screenName)
        : null;
    for (var i = _activeScreenLoads.length - 1; i >= 0; i -= 1) {
      final handle = _activeScreenLoads[i];
      if (handle.isFinished) continue;
      if (target != null && handle.screenName != target) continue;
      return handle.reportFullyDrawn();
    }
    return null;
  }

  /// Starts a generic parent/child span reusing W3C 32-hex `trace_id` / 16-hex `span_id`.
  /// Ending the span emits a `span` event through the Native bridge (Native attaches `session_id`).
  static CaliperSpan startSpan(
    String name, {
    CaliperSpan? parent,
    Map<String, Object?>? attributes,
    String? scene,
    math.Random? random,
  }) {
    return CaliperSpan(
      name: name,
      scene: scene ?? _currentScene,
      parent: parent,
      attributes: attributes,
      wallNowMs: _nowMs,
      monotonicNowMs: _monotonicNowMs,
      random: random,
      onEnd: (SpanPayload payload, String targetScene) {
        if (!_initialized) return;
        unawaited(_safeBridge(() => _bridge.enqueueEvent(
              kind: 'span',
              scene: targetScene,
              payloadJson: jsonEncode(payload.toJson()),
            )));
      },
    );
  }

  /// Emits the stage-conserved Cold Start event once per launch.
  static Future<void> markFirstContentFrame({double? runtimeInitMs}) async {
    if (_firstFrameMarked) return;
    _firstFrameMarked = true;
    await _safeBridge(
      () => _bridge.markFirstContentFrame(runtimeInitMs: runtimeInitMs),
    );
  }

  /// Starts a multi-stage custom business journey timer (e.g. `checkout_submit`).
  static CaliperJourneyHandle startJourney(String journeyName,
      {String? scene}) {
    return CaliperJourneyHandle._(
      journeyName: journeyName,
      scene: scene ?? _currentScene,
      nowMs: _nowMs,
      onFinish: ({
        required String journeyName,
        required String status,
        required double durationMs,
        required List<CaliperJourneyStage> stages,
        String? errorCode,
        String? scene,
      }) {
        recordCustomJourney(
          journeyName: journeyName,
          status: status,
          durationMs: durationMs,
          stages: stages,
          errorCode: errorCode,
          scene: scene,
        );
      },
    );
  }

  /// Emits a completed custom business journey trace (`custom_scene`).
  static void recordCustomJourney({
    required String journeyName,
    String status = 'success',
    double? durationMs,
    List<CaliperJourneyStage> stages = const <CaliperJourneyStage>[],
    String? errorCode,
    String? scene,
  }) {
    if (!_initialized) return;
    final safeName = journeyName.trim();
    if (safeName.isEmpty) return;

    const validStatuses = <String>{
      'success',
      'failure',
      'cancelled',
      'timeout'
    };
    final safeStatus = validStatuses.contains(status) ? status : 'success';
    final payload = <String, Object?>{
      'journey_name':
          safeName.length <= 64 ? safeName : safeName.substring(0, 64),
      'status': safeStatus,
    };
    if (durationMs != null && durationMs.isFinite && durationMs >= 0) {
      payload['duration_ms'] = durationMs.clamp(0.0, 600000.0);
    }
    if (errorCode != null && errorCode.isNotEmpty) {
      payload['error_code'] =
          errorCode.length <= 64 ? errorCode : errorCode.substring(0, 64);
    }
    if (stages.isNotEmpty) {
      payload['stages'] = stages.take(16).map((s) => s.toJson()).toList();
    }
    unawaited(_safeBridge(() => _bridge.enqueueEvent(
          kind: 'custom_scene',
          scene: scene ?? _currentScene,
          payloadJson: jsonEncode(payload),
        )));
  }

  /// Captures a Dart exception (symbolic or Release AOT obfuscated) into Caliper Stability.
  static void captureException(
    Object error,
    StackTrace? stackTrace, {
    bool fatal = false,
    String? scene,
    String? threadName,
  }) {
    if (!_initialized) return;
    try {
      final excType = error.runtimeType.toString();
      final rawMessage = error.toString();
      final parsed = DartStackTraceParser.parse(
        stackTrace?.toString() ?? '',
        extraFrameworkPackages: _config.extraFrameworkPackages,
      );
      final fingerprint = DartStackTraceParser.buildFingerprint(
        excType,
        parsed,
        fallbackMessage: rawMessage,
      );
      final titleRaw = rawMessage.isEmpty ? excType : '$excType: $rawMessage';
      final title =
          titleRaw.length <= 256 ? titleRaw : titleRaw.substring(0, 256);

      final framesJson = parsed.frames.isNotEmpty
          ? parsed.frames.map((f) => f.toJson()).toList()
          : <Map<String, Object?>>[
              <String, Object?>{
                'module': 'dart',
                'symbol': excType,
                'in_app': true,
              },
            ];

      final attachedBreadcrumbs = _breadcrumbs.selectForAttach();
      final triggerEventId = CaliperDiagnosticArtifactBuilder.generateUuidV4();
      final targetScene = scene ?? _currentScene;
      final payload = <String, Object?>{
        'fingerprint': fingerprint,
        'title': title,
        'fatal': fatal,
        'exception_type':
            excType.length <= 128 ? excType : excType.substring(0, 128),
        'thread_name': threadName ?? parsed.threadName ?? '1.ui',
        'frames': framesJson,
        if (attachedBreadcrumbs.breadcrumbs.isNotEmpty)
          'breadcrumbs': attachedBreadcrumbs.breadcrumbs
              .map((b) => b.toJson())
              .toList(growable: false),
      };
      unawaited(_safeBridge(() => _bridge.enqueueEvent(
            kind: 'crash',
            scene: targetScene,
            eventId: triggerEventId,
            payloadJson: jsonEncode(payload),
            bypassSampling: true,
          )));
      if (fatal) {
        if (_config.enableCrashDiagnosticArtifacts) {
          unawaited(
            captureMaskedArtifacts(
              triggerEventId: triggerEventId,
              triggerKind: 'crash',
              scene: targetScene,
            ).whenComplete(() {
              unawaited(flushWindow(flushNative: true));
            }),
          );
        } else {
          unawaited(flushWindow(flushNative: true));
        }
      }
    } catch (_) {
      // Fail-closed: never crash inside error reporting.
    }
  }

  /// Explicit/opt-in post-fault capture of a Zero-PII `caliper.layout_snapshot.v1`
  /// JSON document and a masked wireframe PNG screenshot bound to [triggerEventId].
  ///
  /// When [rootNode] is omitted, walks `WidgetsBinding.instance.rootElement` using
  /// public `Element.visitChildren`, `RenderBox.localToGlobal`, and `ValueKey<String>`
  /// geometry only (never reading text, semantics labels, or raw pixels), falling
  /// back cleanly in headless environments. Native plugins remain additionally gated
  /// by the remote `"diagnostic_artifact"` policy collector (default OFF).
  static Future<void> captureMaskedArtifacts({
    required String triggerEventId,
    String triggerKind = 'crash',
    CaliperLayoutNode? rootNode,
    int viewportWidth = 1080,
    int viewportHeight = 2400,
    String? scene,
  }) async {
    if (!_initialized) return;
    try {
      final safeTriggerId = triggerEventId.trim();
      if (safeTriggerId.length < 8 || safeTriggerId.length > 64) return;

      const validTriggerKinds = <String>{'crash', 'anr', 'abnormal_exit'};
      final safeTriggerKind =
          validTriggerKinds.contains(triggerKind) ? triggerKind : 'crash';
      final targetScene = scene ?? _currentScene;

      final CaliperLayoutNode resolvedRoot;
      final int resolvedViewportW;
      final int resolvedViewportH;
      if (rootNode != null) {
        resolvedRoot = rootNode;
        resolvedViewportW = viewportWidth;
        resolvedViewportH = viewportHeight;
      } else {
        final captured = _captureWidgetLayoutSnapshot(
          fallbackViewportWidth: viewportWidth,
          fallbackViewportHeight: viewportHeight,
        );
        resolvedRoot = captured.root;
        resolvedViewportW = captured.viewportWidth;
        resolvedViewportH = captured.viewportHeight;
      }

      final artifacts = CaliperDiagnosticArtifactBuilder.buildCrashArtifacts(
        screen: targetScene,
        viewportWidth: resolvedViewportW,
        viewportHeight: resolvedViewportH,
        root: resolvedRoot,
      );

      await _safeBridge(() => _bridge.recordDiagnosticArtifact(
            artifactType: artifacts.layoutSnapshot.artifactType,
            triggerEventId: safeTriggerId,
            triggerKind: safeTriggerKind,
            contentType: artifacts.layoutSnapshot.contentType,
            bytes: artifacts.layoutSnapshot.bytes,
            widthPx: artifacts.layoutSnapshot.widthPx,
            heightPx: artifacts.layoutSnapshot.heightPx,
            scene: targetScene,
          ));
      await _safeBridge(() => _bridge.recordDiagnosticArtifact(
            artifactType: artifacts.screenshot.artifactType,
            triggerEventId: safeTriggerId,
            triggerKind: safeTriggerKind,
            contentType: artifacts.screenshot.contentType,
            bytes: artifacts.screenshot.bytes,
            widthPx: artifacts.screenshot.widthPx,
            heightPx: artifacts.screenshot.heightPx,
            scene: targetScene,
          ));
    } catch (_) {
      // Fail-closed: never throw from diagnostic artifact capture.
    }
  }

  /// Captures a Flutter framework widget/render error from `FlutterError.onError`.
  static void captureFlutterError(
    FlutterErrorDetails details, {
    bool fatal = false,
  }) {
    captureException(
      details.exception,
      details.stack,
      fatal: fatal,
      threadName: '1.ui',
    );
  }

  /// Attaches a fail-closed error listener to a Dart Isolate (e.g. `Isolate.current`).
  /// Returns the created `RawReceivePort` so callers may close it on isolate shutdown.
  static RawReceivePort attachIsolateErrorListener(
    Isolate isolate, {
    bool fatal = true,
  }) {
    final port = RawReceivePort((dynamic pair) {
      try {
        if (pair is List && pair.length >= 2) {
          final errObj = pair[0] ?? 'IsolateError';
          final stackStr = pair[1]?.toString() ?? '';
          captureException(
            errObj,
            StackTrace.fromString(stackStr),
            fatal: fatal,
            threadName: 'dart_isolate',
          );
        }
      } catch (_) {
        // Fail-closed
      }
    });
    isolate.addErrorListener(port.sendPort);
    return port;
  }

  /// Flushes the current Dart fluency and logical network windows into Native `CaliperClient`.
  static Future<void> flushWindow({
    String? overrideScene,
    bool flushNative = false,
  }) async {
    if (!_initialized) return;
    final targetScene = overrideScene ?? _currentScene;
    _windowSeq += 1;
    final windowId = 'flt-win-$_windowSeq';

    final fluencyPayload = _fluencyTracker?.takeWindowPayload();
    if (fluencyPayload != null) {
      await _safeBridge(() => _bridge.enqueueEvent(
            kind: 'fluency_window',
            scene: targetScene,
            windowId: windowId,
            payloadJson: jsonEncode(fluencyPayload),
          ));
    }

    final netPayload = _networkAggregator?.takeWindowPayload();
    if (netPayload != null && netPayload.callCount > 0) {
      await _safeBridge(() => _bridge.enqueueEvent(
            kind: 'network_summary',
            scene: targetScene,
            windowId: windowId,
            payloadJson: jsonEncode(netPayload.toJson()),
          ));
    }

    if (flushNative) {
      await _safeBridge(() => _bridge.flush());
    }
  }

  /// Cleanly uninstalls hooks, timers, observers, and HTTP overrides (essential for tests).
  static Future<void> dispose() async {
    if (!_initialized) return;
    await flushWindow();
    _flushTimer?.cancel();
    _flushTimer = null;

    _fluencyTracker?.detach();
    _fluencyTracker = null;
    _networkAggregator = null;

    if (_httpOverridesInstalled) {
      HttpOverrides.global = _previousHttpOverrides;
      _previousHttpOverrides = null;
      _httpOverridesInstalled = false;
    }

    if (_errorHooksInstalled) {
      FlutterError.onError = _previousFlutterErrorHandler;
      PlatformDispatcher.instance.onError = _previousPlatformErrorHandler;
      _previousFlutterErrorHandler = null;
      _previousPlatformErrorHandler = null;
      _errorHooksInstalled = false;
    }

    if (_lifecycleObserver != null) {
      try {
        WidgetsBinding.instance.removeObserver(_lifecycleObserver!);
      } catch (_) {
        // ignore
      }
      _lifecycleObserver = null;
    }

    _cancelActiveScreenLoads();
    _breadcrumbs.clear();

    _initialized = false;
    _firstFrameMarked = false;
    _currentScene = 'startup';
  }

  static void _cancelActiveScreenLoads() {
    for (final handle in List<CaliperScreenLoadHandle>.of(_activeScreenLoads)) {
      handle.cancel();
    }
    _activeScreenLoads.clear();
  }

  static void _installHttpOverrides(CaliperFlutterConfig config) {
    _previousHttpOverrides = HttpOverrides.current;
    final httpConfig = CaliperHttpConfig(
      apiAllowlist: config.apiAllowlist,
      tracePropagationTargets: config.tracePropagationTargets,
      collectorEndpointUri: Uri.tryParse(config.endpointUrl),
      emitTransportSamples: config.emitTransportSamples,
      isBusinessError: config.isBusinessError,
    );
    HttpOverrides.global = CaliperHttpOverrides(
      config: httpConfig,
      aggregator: _networkAggregator!,
      previousOverrides: _previousHttpOverrides,
      nowMs: _nowMs,
      onTransportSample: (NetworkTransportSample sample) {
        unawaited(_safeBridge(() => _bridge.enqueueEvent(
              kind: 'network_transport',
              scene: _currentScene,
              payloadJson: jsonEncode(sample.toJson()),
            )));
      },
    );
    _httpOverridesInstalled = true;
  }

  static void _installErrorHooks() {
    _previousFlutterErrorHandler = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      try {
        captureFlutterError(details, fatal: false);
      } catch (_) {
        // Fail-closed
      }
      _previousFlutterErrorHandler?.call(details);
    };

    _previousPlatformErrorHandler = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      try {
        captureException(error, stack, fatal: true);
      } catch (_) {
        // Fail-closed
      }
      return _previousPlatformErrorHandler?.call(error, stack) ?? false;
    };
    _errorHooksInstalled = true;
  }

  static ({CaliperLayoutNode root, int viewportWidth, int viewportHeight})
      _captureWidgetLayoutSnapshot({
    required int fallbackViewportWidth,
    required int fallbackViewportHeight,
  }) {
    var vpW = fallbackViewportWidth > 0 ? fallbackViewportWidth : 1080;
    var vpH = fallbackViewportHeight > 0 ? fallbackViewportHeight : 2400;

    try {
      final views = PlatformDispatcher.instance.views;
      if (views.isNotEmpty) {
        final view = views.first;
        final dpr = view.devicePixelRatio > 0 ? view.devicePixelRatio : 1.0;
        final logicalW = (view.physicalSize.width / dpr).round();
        final logicalH = (view.physicalSize.height / dpr).round();
        if (logicalW > 0 && logicalH > 0) {
          vpW = logicalW.clamp(
              1, CaliperDiagnosticArtifactBuilder.maxDimensionPx);
          vpH = logicalH.clamp(
              1, CaliperDiagnosticArtifactBuilder.maxDimensionPx);
        }
      }
    } catch (_) {
      // Keep fallback viewport dimensions in headless environments.
    }

    try {
      final rootElement = WidgetsBinding.instance.rootElement;
      if (rootElement != null) {
        final rootRo = rootElement.renderObject;
        if (rootRo is RenderBox && rootRo.attached && rootRo.hasSize) {
          final w = rootRo.size.width.round();
          final h = rootRo.size.height.round();
          if (w > 0 && h > 0) {
            vpW = w.clamp(1, CaliperDiagnosticArtifactBuilder.maxDimensionPx);
            vpH = h.clamp(1, CaliperDiagnosticArtifactBuilder.maxDimensionPx);
          }
        }
        var nodeCount = 0;
        CaliperLayoutNode walk(Element element, int depth) {
          nodeCount += 1;
          final widget = element.widget;
          final className = widget.runtimeType.toString();

          String? nodeId;
          final key = widget.key;
          if (key is ValueKey<String>) {
            final scrubbed = CaliperPiiScrubber.scrub(key.value.trim());
            if (scrubbed.isNotEmpty) {
              nodeId = scrubbed.length <=
                      CaliperDiagnosticArtifactBuilder.maxIdentifierChars
                  ? scrubbed
                  : scrubbed.substring(
                      0,
                      CaliperDiagnosticArtifactBuilder.maxIdentifierChars,
                    );
            }
          }

          var bounds = const <int>[0, 0, 0, 0];
          try {
            final ro = element.renderObject;
            if (ro is RenderBox && ro.attached && ro.hasSize) {
              final topLeft = ro.localToGlobal(Offset.zero);
              final size = ro.size;
              if (topLeft.dx.isFinite &&
                  topLeft.dy.isFinite &&
                  size.width.isFinite &&
                  size.height.isFinite) {
                final l = topLeft.dx.round();
                final t = topLeft.dy.round();
                final r = (topLeft.dx + size.width).round();
                final b = (topLeft.dy + size.height).round();
                bounds = <int>[l, t, r < l ? l : r, b < t ? t : b];
              }
            }
          } catch (_) {
            // Keep zero bounds if RenderObject is mid-layout during a crash.
          }

          final children = <CaliperLayoutNode>[];
          if (depth < CaliperDiagnosticArtifactBuilder.maxDepth &&
              nodeCount < CaliperDiagnosticArtifactBuilder.maxNodes) {
            element.visitChildren((Element child) {
              if (nodeCount >= CaliperDiagnosticArtifactBuilder.maxNodes) {
                return;
              }
              children.add(walk(child, depth + 1));
            });
          }

          return CaliperLayoutNode(
            className: className,
            id: nodeId,
            bounds: bounds,
            masked: CaliperDiagnosticArtifactBuilder.isSensitiveWidgetClass(
                className),
            children: children,
          );
        }

        return (
          root: walk(rootElement, 0),
          viewportWidth: vpW,
          viewportHeight: vpH,
        );
      }
    } catch (_) {
      // Headless or mid-teardown fallback below.
    }

    return (
      root: CaliperLayoutNode(
        className: 'RootContainer',
        id: 'root_container',
        bounds: <int>[0, 0, vpW, vpH],
        masked: false,
      ),
      viewportWidth: vpW,
      viewportHeight: vpH,
    );
  }

  static Future<void> _safeBridge(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      // Fail-closed: never throw from telemetry bridge.
    }
  }
}

class _CaliperLifecycleObserver with WidgetsBindingObserver {
  _CaliperLifecycleObserver({required this.onPaused});

  final VoidCallback onPaused;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      onPaused();
    }
  }
}
