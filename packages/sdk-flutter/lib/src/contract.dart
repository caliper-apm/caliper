import 'dart:convert';

/// Logical API failure taxonomy matching `spec/protocol/events.schema.json`.
enum FailureDomain {
  http('http'),
  business('business'),
  parse('parse'),
  network('network'),
  timeout('timeout');

  const FailureDomain(this.wireValue);
  final String wireValue;
}

/// Zero-Lie fluency classification result.
class FluencyAssessment {
  const FluencyAssessment({
    required this.jankRatio,
    required this.severity,
  });

  /// Null when `frameCount == 0` (never reported as 0% jank).
  final double? jankRatio;

  /// `"unknown"` | `"healthy"` | `"degraded"` | `"critical"`.
  final String severity;
}

/// Transparent fixed-bucket histogram quantile interval.
class HistogramQuantile {
  const HistogramQuantile({
    required this.sampleSize,
    required this.lowerMs,
    required this.upperMs,
    required this.missingReason,
  });

  final int sampleSize;
  final double? lowerMs;
  final double? upperMs;
  final String? missingReason;
}

/// Language-neutral Zero-Lie contract primitives maintaining byte-for-byte parity
/// with `packages/sdk-core/fixtures/contract-vectors.json` across Android, iOS,
/// React Native, Flutter, and Go Server.
abstract final class CaliperContract {
  static const int maxSamplingRatePPM = 1000000;
  static const int histogramBucketCount = 19;
  static const String fluencyAlgorithmFlutter = 'flutter_frame_timings';

  static const List<double> durationBoundsMs = <double>[
    16,
    33,
    50,
    100,
    250,
    500,
    750,
    1000,
    1500,
    2000,
    3000,
    5000,
    8000,
    10000,
    15000,
    30000,
    60000,
    120000,
  ];

  static const List<double> memoryBoundsMiB = <double>[
    64,
    96,
    128,
    160,
    192,
    224,
    256,
    320,
    384,
    448,
    512,
    640,
    768,
    896,
    1024,
    1536,
    2048,
    4096,
  ];

  /// Unsigned 32-bit FNV-1a over UTF-8 bytes, returned in `[0, 2^32 - 1]`.
  static int fnv1a32(String input) {
    var hash = 0x811c9dc5;
    final bytes = utf8.encode(input);
    for (final byte in bytes) {
      hash = _imul32(hash ^ byte, 0x01000193);
    }
    return hash & 0xffffffff;
  }

  static int _imul32(int a, int b) {
    final aHi = (a >>> 16) & 0xffff;
    final aLo = a & 0xffff;
    final bHi = (b >>> 16) & 0xffff;
    final bLo = b & 0xffff;
    return ((aLo * bLo) + (((aHi * bLo + aLo * bHi) & 0xffff) << 16)) &
        0xffffffff;
  }

  static int samplingBucketPPM(String installSeed, String policyId) {
    return fnv1a32('$installSeed|$policyId') % maxSamplingRatePPM;
  }

  static bool isAdmitted(String installSeed, String policyId, int ratePPM) {
    if (ratePPM <= 0) return false;
    if (ratePPM >= maxSamplingRatePPM) return true;
    return samplingBucketPPM(installSeed, policyId) < ratePPM;
  }

  static int durationBucketIndex(double ms) =>
      _bucketIndex(durationBoundsMs, ms);

  static int memoryBucketIndex(double mib) =>
      _bucketIndex(memoryBoundsMiB, mib);

  static int _bucketIndex(List<double> bounds, double value) {
    if (!value.isFinite || value < 0) return bounds.length;
    for (var i = 0; i < bounds.length; i++) {
      if (value <= bounds[i]) return i;
    }
    return bounds.length;
  }

  /// Validates single-anchor startup stage conservation (`sum(stages) <= total`).
  static bool validateStartupStages({
    required double totalMs,
    double? nativeInitMs,
    double? runtimeInitMs,
    double? firstFrameMs,
  }) {
    if (!totalMs.isFinite || totalMs < 0) return false;
    var sum = 0.0;
    for (final stage in <double?>[nativeInitMs, runtimeInitMs, firstFrameMs]) {
      if (stage == null) continue;
      if (!stage.isFinite || stage < 0) return false;
      sum += stage;
    }
    return sum <= totalMs + 1e-6;
  }

  /// Computes a fixed-bucket quantile interval matching `spec/metrics-contract.md`.
  static HistogramQuantile computeHistogramQuantile(
    List<int> counts,
    double q, {
    List<double> bounds = durationBoundsMs,
  }) {
    if (counts.length != bounds.length + 1) {
      return const HistogramQuantile(
        sampleSize: 0,
        lowerMs: null,
        upperMs: null,
        missingReason: 'invalid_histogram',
      );
    }
    var total = 0;
    for (final c in counts) {
      if (c < 0) {
        return const HistogramQuantile(
          sampleSize: 0,
          lowerMs: null,
          upperMs: null,
          missingReason: 'invalid_histogram',
        );
      }
      total += c;
    }
    if (total == 0) {
      return const HistogramQuantile(
        sampleSize: 0,
        lowerMs: null,
        upperMs: null,
        missingReason: 'no_observations',
      );
    }
    final targetRank = (total * q).ceil().clamp(1, total);
    var cumulative = 0;
    for (var i = 0; i < counts.length; i++) {
      cumulative += counts[i];
      if (cumulative >= targetRank) {
        if (i == bounds.length) {
          return HistogramQuantile(
            sampleSize: total,
            lowerMs: null,
            upperMs: null,
            missingReason: 'histogram_overflow',
          );
        }
        final lower = i == 0 ? 0.0 : bounds[i - 1];
        return HistogramQuantile(
          sampleSize: total,
          lowerMs: lower,
          upperMs: bounds[i],
          missingReason: null,
        );
      }
    }
    return HistogramQuantile(
      sampleSize: total,
      lowerMs: null,
      upperMs: null,
      missingReason: 'no_observations',
    );
  }
}

/// Accumulates frame intervals inside a bounded window; `frameCount == 0` MUST yield `"unknown"`.
class FluencyWindowAccumulator {
  int _frameCount = 0;
  int _jankFrameCount = 0;
  int _severeJankFrameCount = 0;
  final List<int> _frameDurationBuckets =
      List<int>.filled(CaliperContract.histogramBucketCount, 0);

  int get frameCount => _frameCount;
  int get jankFrameCount => _jankFrameCount;
  int get severeJankFrameCount => _severeJankFrameCount;
  List<int> get frameDurationBuckets =>
      List<int>.unmodifiable(_frameDurationBuckets);

  void recordFrame(double durationMs, double targetMs) {
    if (!durationMs.isFinite ||
        durationMs < 0 ||
        !targetMs.isFinite ||
        targetMs <= 0) {
      return;
    }
    _frameCount += 1;
    _frameDurationBuckets[CaliperContract.durationBucketIndex(durationMs)] += 1;
    if (durationMs > targetMs * 1.5) _jankFrameCount += 1;
    if (durationMs > targetMs * 3.0) _severeJankFrameCount += 1;
  }

  void reset() {
    _frameCount = 0;
    _jankFrameCount = 0;
    _severeJankFrameCount = 0;
    for (var i = 0; i < _frameDurationBuckets.length; i++) {
      _frameDurationBuckets[i] = 0;
    }
  }

  FluencyAssessment classify() => classifyCounts(_frameCount, _jankFrameCount);

  static FluencyAssessment classifyCounts(int frameCount, int jankFrameCount) {
    if (frameCount <= 0 || jankFrameCount < 0 || jankFrameCount > frameCount) {
      return const FluencyAssessment(jankRatio: null, severity: 'unknown');
    }
    final ratio = jankFrameCount / frameCount;
    final String severity;
    if (ratio >= 0.10) {
      severity = 'critical';
    } else if (ratio >= 0.03) {
      severity = 'degraded';
    } else {
      severity = 'healthy';
    }
    return FluencyAssessment(jankRatio: ratio, severity: severity);
  }
}

/// Rolling 24h (or custom window) per-installation event quota.
class SlidingQuota {
  SlidingQuota({
    required this.windowMs,
    required this.cap,
  });

  final int windowMs;
  final int cap;
  final List<int> _timestamps = <int>[];

  bool tryConsume(int timestampMs) {
    if (cap <= 0 || windowMs <= 0) return false;
    final cutoff = timestampMs - windowMs;
    var removeCount = 0;
    while (removeCount < _timestamps.length &&
        _timestamps[removeCount] <= cutoff) {
      removeCount += 1;
    }
    if (removeCount > 0) {
      _timestamps.removeRange(0, removeCount);
    }
    if (_timestamps.length >= cap) return false;
    _timestamps.add(timestampMs);
    return true;
  }
}

/// Fail-closed remote sampling lease.
class PolicyLease {
  const PolicyLease({
    required this.policyId,
    required this.ratePPM,
    required this.issuedAtMs,
    required this.leaseTtlMs,
    required this.maxEvents24h,
    required this.enabledCollectors,
  });

  final String policyId;
  final int ratePPM;
  final int issuedAtMs;
  final int leaseTtlMs;
  final int maxEvents24h;
  final Set<String> enabledCollectors;

  bool isActive(int nowMs, String installSeed) {
    if (leaseTtlMs <= 0 ||
        nowMs < issuedAtMs ||
        (nowMs - issuedAtMs) >= leaseTtlMs) {
      return false;
    }
    return CaliperContract.isAdmitted(installSeed, policyId, ratePPM);
  }
}
