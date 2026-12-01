import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show ErrorCallback, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'fluency_tracker.dart';
import 'http_overrides.dart';
import 'method_channel_bridge.dart';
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
        'duration_ms': durationMs.isFinite && durationMs >= 0 ? durationMs : 0.0,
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
    final elapsed = durationMs ?? (now - _lastStageMs).clamp(0, 600000).toDouble();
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
    final totalMs = durationMs ?? (_nowMs() - _startedMs).clamp(0, 600000).toDouble();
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
    double Function()? refreshRateHzProvider,
  }) async {
    if (_initialized) return;
    _config = config;
    _bridge = bridge ?? MethodChannelCaliperBridge();
    _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);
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
    _networkAggregator?.resetObservation();
    _fluencyTracker?.resetWindow();
    unawaited(_safeBridge(() => _bridge.setScene(clean)));
  }

  /// Records a bounded pre-fault breadcrumb onto the Native breadcrumb ring buffer.
  static void addBreadcrumb(String category, String message) {
    if (!_initialized) return;
    unawaited(_safeBridge(() => _bridge.addBreadcrumb(category, message)));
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
  static CaliperJourneyHandle startJourney(String journeyName, {String? scene}) {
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

    const validStatuses = <String>{'success', 'failure', 'cancelled', 'timeout'};
    final safeStatus = validStatuses.contains(status) ? status : 'success';
    final payload = <String, Object?>{
      'journey_name': safeName.length <= 64 ? safeName : safeName.substring(0, 64),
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
      final title = titleRaw.length <= 256 ? titleRaw : titleRaw.substring(0, 256);

      final framesJson = parsed.frames.isNotEmpty
          ? parsed.frames.map((f) => f.toJson()).toList()
          : <Map<String, Object?>>[
              <String, Object?>{
                'module': 'dart',
                'symbol': excType,
                'in_app': true,
              },
            ];

      final payload = <String, Object?>{
        'fingerprint': fingerprint,
        'title': title,
        'fatal': fatal,
        'exception_type': excType.length <= 128 ? excType : excType.substring(0, 128),
        'thread_name': threadName ?? parsed.threadName ?? '1.ui',
        'frames': framesJson,
      };
      unawaited(_safeBridge(() => _bridge.enqueueEvent(
            kind: 'crash',
            scene: scene ?? _currentScene,
            payloadJson: jsonEncode(payload),
            bypassSampling: true,
          )));
      if (fatal) {
        unawaited(flushWindow(flushNative: true));
      }
    } catch (_) {
      // Fail-closed: never crash inside error reporting.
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

    _initialized = false;
    _firstFrameMarked = false;
    _currentScene = 'startup';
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
