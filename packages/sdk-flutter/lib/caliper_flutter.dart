/// Caliper APM First-Class Flutter Adapter SDK.
///
/// Layers Flutter-specific observability (UI+Raster `FrameTiming`, Dart AOT
/// obfuscated & symbolic exceptions, `dart:io` HTTP denominator + W3C
/// `traceparent`, route scenes, custom journeys, and 3-stage cold start) on top
/// of Caliper's Native Android & iOS SDKs with zero third-party Dart
/// dependencies.
library caliper_flutter;

export 'src/caliper_flutter_agent.dart'
    show
        CaliperFlutter,
        CaliperFlutterConfig,
        CaliperJourneyHandle,
        CaliperJourneyStage;
export 'src/contract.dart'
    show
        CaliperContract,
        FailureDomain,
        FluencyAssessment,
        FluencyWindowAccumulator,
        HistogramQuantile,
        PolicyLease,
        SlidingQuota;
export 'src/diagnostic_artifact.dart'
    show
        CaliperDiagnosticArtifact,
        CaliperDiagnosticArtifactBuilder,
        CaliperLayoutNode,
        CaliperPiiScrubber;
export 'src/fluency_tracker.dart'
    show CaliperFluencyTracker, FlutterFrameSample;
export 'src/http_overrides.dart'
    show
        ApiCallSample,
        CaliperHttpConfig,
        CaliperHttpOverrides,
        CaliperNetworkAggregator,
        NetworkSummaryPayload,
        NetworkTransportSample,
        W3CTraceContext,
        generateW3CTraceparent,
        normalizeUrlOperation;
export 'src/method_channel_bridge.dart'
    show CaliperPlatformBridge, MethodChannelCaliperBridge;
export 'src/navigator_observer.dart' show CaliperNavigatorObserver;
export 'src/session_context.dart'
    show
        BreadcrumbAttachSelection,
        CaliperBreadcrumb,
        CaliperBreadcrumbRing,
        CaliperScreenLoadHandle,
        CaliperSessionContext,
        CaliperSpan,
        LaunchTypeClassification,
        ScreenLoadPayload,
        SpanCheckpoint,
        SpanPayload,
        TimeoutCanceller,
        TimeoutScheduler;
export 'src/stack_trace_parser.dart'
    show DartParsedStackTrace, DartStackFrame, DartStackTraceParser;
