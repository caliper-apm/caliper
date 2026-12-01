import 'dart:math' as math;
import 'dart:ui' show FrameTiming, PlatformDispatcher, TimingsCallback;

import 'package:flutter/scheduler.dart';

import 'contract.dart';

/// Platform-neutral Flutter frame timing sample (milliseconds).
class FlutterFrameSample {
  const FlutterFrameSample({
    required this.buildMs,
    required this.rasterMs,
    this.totalSpanMs,
  });

  factory FlutterFrameSample.fromFrameTiming(FrameTiming timing) {
    return FlutterFrameSample(
      buildMs: timing.buildDuration.inMicroseconds / 1000.0,
      rasterMs: timing.rasterDuration.inMicroseconds / 1000.0,
      totalSpanMs: timing.totalSpan.inMicroseconds / 1000.0,
    );
  }

  final double buildMs;
  final double rasterMs;
  final double? totalSpanMs;

  /// Flutter pipelines UI (Dart build/layout/paint) and Raster (Skia/Impeller)
  /// concurrently across adjacent VSyncs. Using `max(buildMs, rasterMs)` matches
  /// Flutter DevTools' frame-budget rule and avoids false-positive jank from
  /// pipelined `totalSpan` overlap.
  double get effectiveDurationMs => math.max(buildMs, rasterMs);
}

/// Aggregates Flutter `SchedulerBinding` `FrameTiming` callbacks in Dart memory
/// into 19-bucket `fluency_window` payloads (`algorithm = flutter_frame_timings`),
/// flushing once per window or route boundary for zero per-frame channel overhead.
class CaliperFluencyTracker {
  CaliperFluencyTracker({
    int Function()? nowMs,
    double Function()? refreshRateHzProvider,
  })  : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch),
        _refreshRateHzProvider = refreshRateHzProvider ?? _detectRefreshRateHz {
    _windowStartMs = _nowMs();
  }

  final int Function() _nowMs;
  final double Function() _refreshRateHzProvider;
  final FluencyWindowAccumulator _accumulator = FluencyWindowAccumulator();

  late int _windowStartMs;
  int _uiJankFrameCount = 0;
  int _rasterJankFrameCount = 0;
  bool _attached = false;
  TimingsCallback? _timingsCallback;

  int get frameCount => _accumulator.frameCount;
  int get jankFrameCount => _accumulator.jankFrameCount;
  int get severeJankFrameCount => _accumulator.severeJankFrameCount;
  int get uiJankFrameCount => _uiJankFrameCount;
  int get rasterJankFrameCount => _rasterJankFrameCount;

  /// Attaches to Flutter's `SchedulerBinding.instance.addTimingsCallback`.
  void attach() {
    if (_attached) return;
    _timingsCallback = _handleFrameTimings;
    try {
      SchedulerBinding.instance.addTimingsCallback(_timingsCallback!);
      _attached = true;
      _windowStartMs = _nowMs();
    } catch (_) {
      _timingsCallback = null;
      _attached = false;
    }
  }

  /// Detaches from `SchedulerBinding` cleanly.
  void detach() {
    if (!_attached || _timingsCallback == null) return;
    try {
      SchedulerBinding.instance.removeTimingsCallback(_timingsCallback!);
    } catch (_) {
      // Fail-closed: never throw on teardown.
    } finally {
      _timingsCallback = null;
      _attached = false;
    }
  }

  void _handleFrameTimings(List<FrameTiming> timings) {
    try {
      for (final timing in timings) {
        recordSample(FlutterFrameSample.fromFrameTiming(timing));
      }
    } catch (_) {
      // Fail-closed
    }
  }

  /// Records a single frame sample against the current display refresh budget,
  /// tracking independent Dart UI vs Skia/Impeller Raster jank attribution.
  void recordSample(FlutterFrameSample sample) {
    final hz = _safeRefreshRateHz();
    final targetMs = 1000.0 / hz;
    final prevCount = _accumulator.frameCount;
    _accumulator.recordFrame(sample.effectiveDurationMs, targetMs);
    if (_accumulator.frameCount > prevCount) {
      if (sample.buildMs.isFinite && sample.buildMs > targetMs * 1.5) {
        _uiJankFrameCount += 1;
      }
      if (sample.rasterMs.isFinite && sample.rasterMs > targetMs * 1.5) {
        _rasterJankFrameCount += 1;
      }
    }
  }

  /// Resets the active accumulation window without emitting (e.g. cold init).
  void resetWindow() {
    _accumulator.reset();
    _uiJankFrameCount = 0;
    _rasterJankFrameCount = 0;
    _windowStartMs = _nowMs();
  }

  /// Snapshots and resets the active window into a schema-compliant
  /// `fluency_window` map, preserving zero-frame windows truthfully (Zero-Lie).
  Map<String, Object?>? takeWindowPayload() {
    final endMs = _nowMs();
    final rawDuration = endMs - _windowStartMs;
    if (rawDuration <= 0) {
      return null;
    }
    final durationMs = rawDuration.clamp(1, 300000);
    final hz = _safeRefreshRateHz();
    final payload = <String, Object?>{
      'algorithm': CaliperContract.fluencyAlgorithmFlutter,
      'window_duration_ms': durationMs,
      'frame_count': _accumulator.frameCount,
      'jank_frame_count': _accumulator.jankFrameCount,
      'severe_jank_frame_count': _accumulator.severeJankFrameCount,
      'ui_jank_frame_count': _uiJankFrameCount,
      'raster_jank_frame_count': _rasterJankFrameCount,
      'refresh_rate_hz': double.parse(hz.toStringAsFixed(2)),
      'frame_duration_buckets': _accumulator.frameDurationBuckets,
    };
    _accumulator.reset();
    _uiJankFrameCount = 0;
    _rasterJankFrameCount = 0;
    _windowStartMs = endMs;
    return payload;
  }

  double _safeRefreshRateHz() {
    try {
      final raw = _refreshRateHzProvider();
      if (raw.isFinite && raw >= 1.0 && raw <= 240.0) {
        return raw;
      }
    } catch (_) {
      // Fall back to 60Hz when display info is unavailable.
    }
    return 60.0;
  }

  static double _detectRefreshRateHz() {
    final views = PlatformDispatcher.instance.views;
    if (views.isEmpty) return 60.0;
    final rate = views.first.display.refreshRate;
    if (rate.isFinite && rate >= 1.0 && rate <= 240.0) {
      return rate;
    }
    return 60.0;
  }
}
