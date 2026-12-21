import 'dart:async';
import 'dart:math' as math;

/// Cancellation callback returned by a [TimeoutScheduler].
typedef TimeoutCanceller = void Function();

/// Injectable timeout scheduler for deterministic testing without wall-clock sleeps.
typedef TimeoutScheduler = TimeoutCanceller Function(
  void Function() callback,
  int delayMs,
);

/// One normalized pre-fault breadcrumb matching `spec/session-context-contract.md`.
class CaliperBreadcrumb {
  const CaliperBreadcrumb({
    required this.timestampMs,
    required this.category,
    required this.message,
  });

  final int timestampMs;
  final String category;
  final String message;

  Map<String, Object?> toJson() => <String, Object?>{
        'timestamp_ms': timestampMs,
        'category': category,
        'message': message,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CaliperBreadcrumb &&
          other.timestampMs == timestampMs &&
          other.category == category &&
          other.message == message);

  @override
  int get hashCode => Object.hash(timestampMs, category, message);

  @override
  String toString() =>
      'CaliperBreadcrumb(timestampMs: $timestampMs, category: $category, message: $message)';
}

/// Chronological breadcrumb selection fitting within the Go `encoding/json` byte budget.
class BreadcrumbAttachSelection {
  const BreadcrumbAttachSelection({
    required this.breadcrumbs,
    required this.jsonBytes,
  });

  final List<CaliperBreadcrumb> breadcrumbs;
  final int jsonBytes;
}

/// Startup `launch_type` classification (`cold` | `warm` | `hot`) and backward-compatible `cold_start`.
class LaunchTypeClassification {
  const LaunchTypeClassification({
    required this.launchType,
    required this.coldStart,
  });

  final String launchType;
  final bool coldStart;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LaunchTypeClassification &&
          other.launchType == launchType &&
          other.coldStart == coldStart);

  @override
  int get hashCode => Object.hash(launchType, coldStart);
}

/// Wire payload for `kind = "screen_load"` (`server/internal/protocol/types.go`).
class ScreenLoadPayload {
  const ScreenLoadPayload({
    required this.screenName,
    this.ttidMs,
    this.ttfdMs,
    required this.result,
  });

  final String screenName;
  final double? ttidMs;
  final double? ttfdMs;
  final String result;

  Map<String, Object?> toJson() => <String, Object?>{
        'screen_name': screenName,
        if (ttidMs != null) 'ttid_ms': ttidMs,
        if (ttfdMs != null) 'ttfd_ms': ttfdMs,
        'result': result,
      };
}

/// Named point-in-time marker inside a generic span (`offset_ms` in `[0, duration_ms]`).
class SpanCheckpoint {
  const SpanCheckpoint({
    required this.name,
    required this.offsetMs,
  });

  final String name;
  final double offsetMs;

  Map<String, Object?> toJson() => <String, Object?>{
        'name': name,
        'offset_ms': offsetMs,
      };
}

/// Wire payload for `kind = "span"` (`server/internal/protocol/types.go`).
class SpanPayload {
  const SpanPayload({
    required this.traceId,
    required this.spanId,
    this.parentSpanId,
    required this.name,
    required this.startTimeMs,
    required this.durationMs,
    required this.status,
    this.attributes = const <String, String>{},
    this.checkpoints = const <SpanCheckpoint>[],
  });

  final String traceId;
  final String spanId;
  final String? parentSpanId;
  final String name;
  final int startTimeMs;
  final double durationMs;
  final String status;
  final Map<String, String> attributes;
  final List<SpanCheckpoint> checkpoints;

  Map<String, Object?> toJson() => <String, Object?>{
        'trace_id': traceId,
        'span_id': spanId,
        if (parentSpanId != null && parentSpanId!.isNotEmpty)
          'parent_span_id': parentSpanId,
        'name': name,
        'start_time_ms': startTimeMs,
        'duration_ms': durationMs,
        'status': status,
        if (attributes.isNotEmpty) 'attributes': attributes,
        if (checkpoints.isNotEmpty)
          'checkpoints':
              checkpoints.map((c) => c.toJson()).toList(growable: false),
      };
}

/// Pure-Dart session-context contract primitives (`spec/session-context-contract.md`, v1.12 M2).
///
/// Zero Flutter imports so golden contract tests and `dart analyze` can run in pure Dart.
/// NOTE: The Native SDK owns `session_id` and attaches it to every event forwarded over
/// the platform bridge — this adapter never generates its own `session_id`.
abstract final class CaliperSessionContext {
  static const int breadcrumbCapacity = 200;
  static const int breadcrumbCategoryMaxBytes = 32;
  static const int breadcrumbMessageMaxBytes = 256;
  static const int breadcrumbAttachBudgetBytes = 32768;
  static const String breadcrumbDefaultCategory = 'custom';

  static const int sessionInactivityTimeoutMs = 1800000;
  static const int screenLoadTimeoutMs = 30000;
  static const double maxDurationMs = 600000.0;
  static const int screenNameMaxBytes = 64;

  static const int spanNameMaxBytes = 64;
  static const int spanMaxAttributes = 16;
  static const int spanAttrValueMaxBytes = 128;
  static const int spanMaxCheckpoints = 16;
  static const int spanCheckpointNameMaxBytes = 48;

  static const int _replacementChar = 0xfffd;
  // Length of `{"timestamp_ms":,"category":,"message":}` = 40 bytes.
  static const int _crumbFixedBytes = 40;

  static const String _zeroTraceId = '00000000000000000000000000000000';
  static const String _zeroSpanId = '0000000000000000';
  static final RegExp _traceIdRe = RegExp(r'^[a-f0-9]{32}$');
  static final RegExp _spanIdRe = RegExp(r'^[a-f0-9]{16}$');
  static final RegExp _spanAttrKeyRe = RegExp(r'^[a-z0-9_.]{1,32}$');

  static const Set<String> _validScreenLoadResults = <String>{
    'success',
    'aborted',
    'timeout',
  };
  static const Set<String> _validSpanStatuses = <String>{
    'ok',
    'error',
    'cancelled',
  };

  static int _utf8CodePointBytes(int cp) {
    if (cp < 0x80) return 1;
    if (cp < 0x800) return 2;
    if (cp < 0x10000) return 3;
    return 4;
  }

  /// Iterates Unicode code points of [input], mapping lone UTF-16 surrogates to U+FFFD
  /// to match UTF-8 encoders on Native & Go servers.
  static void _forEachCodePoint(String input, bool Function(int cp) visit) {
    final units = input.codeUnits;
    final len = units.length;
    var i = 0;
    while (i < len) {
      final u1 = units[i];
      int cp;
      if (u1 >= 0xd800 && u1 <= 0xdbff && i + 1 < len) {
        final u2 = units[i + 1];
        if (u2 >= 0xdc00 && u2 <= 0xdfff) {
          cp = 0x10000 + ((u1 - 0xd800) << 10) + (u2 - 0xdc00);
          i += 2;
        } else {
          cp = _replacementChar;
          i += 1;
        }
      } else if (u1 >= 0xd800 && u1 <= 0xdfff) {
        cp = _replacementChar;
        i += 1;
      } else {
        cp = u1;
        i += 1;
      }
      if (!visit(cp)) return;
    }
  }

  /// Exact UTF-8 byte length (lone surrogates counted as U+FFFD, 3 bytes).
  static int utf8ByteLength(String input) {
    var total = 0;
    _forEachCodePoint(input, (cp) {
      total += _utf8CodePointBytes(cp);
      return true;
    });
    return total;
  }

  /// Truncates [input] to at most [maxBytes] UTF-8 bytes without splitting a code point.
  static String truncateUtf8(String input, int maxBytes) {
    if (maxBytes <= 0 || input.isEmpty) return '';
    final buf = StringBuffer();
    var bytes = 0;
    _forEachCodePoint(input, (cp) {
      final b = _utf8CodePointBytes(cp);
      if (bytes + b > maxBytes) return false;
      bytes += b;
      buf.writeCharCode(cp);
      return true;
    });
    return buf.toString();
  }

  /// `category`: <= 32 UTF-8 bytes, empty -> `"custom"`.
  static String normalizeBreadcrumbCategory(Object? category) {
    final raw = category == null ? '' : category.toString();
    final truncated = truncateUtf8(raw, breadcrumbCategoryMaxBytes);
    return truncated.isEmpty ? breadcrumbDefaultCategory : truncated;
  }

  /// `message`: <= 256 UTF-8 bytes.
  static String normalizeBreadcrumbMessage(Object? message) {
    final raw = message == null ? '' : message.toString();
    return truncateUtf8(raw, breadcrumbMessageMaxBytes);
  }

  /// Normalizes one breadcrumb per `breadcrumb_normalization_cases`.
  static CaliperBreadcrumb normalizeBreadcrumb({
    required int timestampMs,
    Object? category,
    Object? message,
    int Function()? nowMs,
  }) {
    final fallbackTs = nowMs?.call() ?? DateTime.now().millisecondsSinceEpoch;
    final safeTs =
        timestampMs > 0 ? timestampMs : (fallbackTs > 0 ? fallbackTs : 1);
    return CaliperBreadcrumb(
      timestampMs: safeTs,
      category: normalizeBreadcrumbCategory(category),
      message: normalizeBreadcrumbMessage(message),
    );
  }

  /// Exact byte length of [s] once encoded as a JSON string by Go `encoding/json`
  /// (HTML escaping enabled), including the surrounding double quotes.
  static int goJsonStringBytes(String s) {
    var total = 2;
    _forEachCodePoint(s, (cp) {
      if (cp == 0x22 ||
          cp == 0x5c ||
          cp == 0x08 ||
          cp == 0x0c ||
          cp == 0x0a ||
          cp == 0x0d ||
          cp == 0x09) {
        total += 2;
      } else if (cp < 0x20 ||
          cp == 0x3c ||
          cp == 0x3e ||
          cp == 0x26 ||
          cp == 0x2028 ||
          cp == 0x2029) {
        total += 6;
      } else {
        total += _utf8CodePointBytes(cp);
      }
      return true;
    });
    return total;
  }

  /// Exact Go `encoding/json` byte size of one breadcrumb JSON object.
  static int goJsonBreadcrumbBytes(CaliperBreadcrumb crumb) {
    return _crumbFixedBytes +
        crumb.timestampMs.toString().length +
        goJsonStringBytes(crumb.category) +
        goJsonStringBytes(crumb.message);
  }

  /// Exact Go `encoding/json` byte size of a breadcrumb JSON array (`[]` when empty).
  static int goJsonBreadcrumbArrayBytes(List<CaliperBreadcrumb> crumbs) {
    if (crumbs.isEmpty) return 2;
    var total = 2 + (crumbs.length - 1);
    for (final c in crumbs) {
      total += goJsonBreadcrumbBytes(c);
    }
    return total;
  }

  /// Keeps the most recent crumbs whose exact Go JSON array serialization fits [budgetBytes],
  /// returned in chronological order (`breadcrumb_attach_cases`).
  static BreadcrumbAttachSelection selectBreadcrumbsForAttach(
    List<CaliperBreadcrumb> crumbs, {
    int budgetBytes = breadcrumbAttachBudgetBytes,
  }) {
    var total = 2; // "[]"
    var start = crumbs.length;
    final floor = math.max(0, crumbs.length - breadcrumbCapacity);
    for (var i = crumbs.length - 1; i >= floor; i -= 1) {
      final add =
          goJsonBreadcrumbBytes(crumbs[i]) + (start < crumbs.length ? 1 : 0);
      if (total + add > budgetBytes) break;
      total += add;
      start = i;
    }
    return BreadcrumbAttachSelection(
      breadcrumbs: List<CaliperBreadcrumb>.unmodifiable(crumbs.sublist(start)),
      jsonBytes: total,
    );
  }

  /// `launch_type_cases`: first foreground -> cold; otherwise UI retained -> hot, else warm.
  static LaunchTypeClassification classifyLaunchType({
    required bool firstForegroundInProcess,
    required bool uiRetained,
  }) {
    if (firstForegroundInProcess) {
      return const LaunchTypeClassification(
          launchType: 'cold', coldStart: true);
    }
    return LaunchTypeClassification(
      launchType: uiRetained ? 'hot' : 'warm',
      coldStart: false,
    );
  }

  static String? _attrValueToString(Object? value) {
    if (value == null) return null;
    if (value is String) return value;
    if (value is num) {
      if (!value.isFinite) return null;
      return value.toString();
    }
    if (value is bool) return value.toString();
    return null;
  }

  /// Span attribute sanitization (`span_attribute_sanitize_cases`), fail-closed:
  /// drop keys not matching `^[a-z0-9_.]{1,32}$`, sort ascending, keep first 16,
  /// truncate values to 128 UTF-8 bytes without splitting a code point.
  static Map<String, String> sanitizeSpanAttributes(
    Map<String, Object?>? input,
  ) {
    final out = <String, String>{};
    if (input == null || input.isEmpty) return out;
    final keys = input.keys.where(_spanAttrKeyRe.hasMatch).toList()..sort();
    var kept = 0;
    for (final k in keys) {
      if (kept >= spanMaxAttributes) break;
      final v = _attrValueToString(input[k]);
      if (v == null) continue;
      out[k] = truncateUtf8(v, spanAttrValueMaxBytes);
      kept += 1;
    }
    return out;
  }

  static String normalizeScreenName(String screenName) {
    final trimmed = screenName.trim();
    final truncated = truncateUtf8(trimmed, screenNameMaxBytes);
    return truncated.isEmpty ? 'unknown' : truncated;
  }

  static String normalizeSpanName(String name) {
    final trimmed = name.trim();
    final truncated = truncateUtf8(trimmed, spanNameMaxBytes);
    return truncated.isEmpty ? 'unnamed_span' : truncated;
  }

  static String normalizeCheckpointName(String name) {
    return truncateUtf8(name.trim(), spanCheckpointNameMaxBytes);
  }

  static double clampDurationMs(double rawMs) {
    if (!rawMs.isFinite || rawMs <= 0.0) return 0.0;
    return rawMs > maxDurationMs ? maxDurationMs : rawMs;
  }

  static bool isValidTraceId(String? value) {
    return value != null && _traceIdRe.hasMatch(value) && value != _zeroTraceId;
  }

  static bool isValidSpanId(String? value) {
    return value != null && _spanIdRe.hasMatch(value) && value != _zeroSpanId;
  }

  static math.Random _secureOrDefaultRandom() {
    try {
      return math.Random.secure();
    } catch (_) {
      return math.Random();
    }
  }

  /// Generates a crypto-random non-zero lowercase hex identifier of `[byteLen] * 2` characters.
  static String generateNonZeroHex(int byteLen, {math.Random? random}) {
    final rng = random ?? _secureOrDefaultRandom();
    final buf = StringBuffer();
    var nonZero = false;
    for (var i = 0; i < byteLen; i += 1) {
      final b = rng.nextInt(256);
      if (b != 0) nonZero = true;
      buf.write(b.toRadixString(16).padLeft(2, '0'));
    }
    final hex = buf.toString();
    if (nonZero) return hex;
    return '${'0' * (byteLen * 2 - 1)}1';
  }

  static String _generateDistinctSpanId(
    String? parentSpanId, {
    math.Random? random,
  }) {
    if (parentSpanId == null) {
      return generateNonZeroHex(8, random: random);
    }
    for (var attempt = 0; attempt < 4; attempt += 1) {
      final id = generateNonZeroHex(8, random: random);
      if (id != parentSpanId) return id;
    }
    final last = parentSpanId.endsWith('1') ? '2' : '1';
    return '${parentSpanId.substring(0, 15)}$last';
  }

  /// Builds a contract-valid `screen_load` payload (fail-closed clamping and invariant enforcement).
  static ScreenLoadPayload buildScreenLoadPayload({
    required String screenName,
    required String result,
    double? ttidMs,
    double? ttfdMs,
  }) {
    final safeName = normalizeScreenName(screenName);
    final safeResult =
        _validScreenLoadResults.contains(result) ? result : 'aborted';
    if (safeResult != 'success') {
      return ScreenLoadPayload(screenName: safeName, result: safeResult);
    }
    final safeTtid = clampDurationMs(ttidMs ?? 0.0);
    double? safeTtfd;
    if (ttfdMs != null && ttfdMs.isFinite) {
      final clamped = clampDurationMs(ttfdMs);
      safeTtfd = clamped < safeTtid ? safeTtid : clamped;
    }
    return ScreenLoadPayload(
      screenName: safeName,
      ttidMs: safeTtid,
      ttfdMs: safeTtfd,
      result: 'success',
    );
  }

  /// Builds a contract-valid `span` payload (sanitized attributes, clamped checkpoints).
  static SpanPayload buildSpanPayload({
    required String traceId,
    required String spanId,
    String? parentSpanId,
    required String name,
    required int startTimeMs,
    required double durationMs,
    String status = 'ok',
    Map<String, Object?>? attributes,
    List<SpanCheckpoint> checkpoints = const <SpanCheckpoint>[],
    math.Random? random,
  }) {
    final safeTraceId = isValidTraceId(traceId)
        ? traceId
        : generateNonZeroHex(16, random: random);
    final validParent = isValidSpanId(parentSpanId) ? parentSpanId : null;
    final safeSpanId = (isValidSpanId(spanId) && spanId != validParent)
        ? spanId
        : _generateDistinctSpanId(validParent, random: random);
    final safeDuration = clampDurationMs(durationMs);
    final safeStatus = _validSpanStatuses.contains(status) ? status : 'ok';
    final safeStart =
        startTimeMs > 0 ? startTimeMs : DateTime.now().millisecondsSinceEpoch;
    final sanitizedAttrs = sanitizeSpanAttributes(attributes);

    final safeCheckpoints = <SpanCheckpoint>[];
    for (final c in checkpoints) {
      if (safeCheckpoints.length >= spanMaxCheckpoints) break;
      final cpName = normalizeCheckpointName(c.name);
      if (cpName.isEmpty) continue;
      final offset = !c.offsetMs.isFinite || c.offsetMs <= 0.0
          ? 0.0
          : (c.offsetMs > safeDuration ? safeDuration : c.offsetMs);
      safeCheckpoints.add(SpanCheckpoint(name: cpName, offsetMs: offset));
    }

    return SpanPayload(
      traceId: safeTraceId,
      spanId: safeSpanId,
      parentSpanId: validParent,
      name: normalizeSpanName(name),
      startTimeMs: safeStart,
      durationMs: safeDuration,
      status: safeStatus,
      attributes: sanitizedAttrs,
      checkpoints: List<SpanCheckpoint>.unmodifiable(safeCheckpoints),
    );
  }
}

/// Bounded FIFO breadcrumb ring buffer (capacity 200, oldest dropped first).
class CaliperBreadcrumbRing {
  CaliperBreadcrumbRing({
    int capacity = CaliperSessionContext.breadcrumbCapacity,
  }) : capacity = capacity < 1 ? 1 : capacity;

  final int capacity;
  final List<CaliperBreadcrumb> _items = <CaliperBreadcrumb>[];

  int get size => _items.length;

  CaliperBreadcrumb add({
    required int timestampMs,
    Object? category,
    Object? message,
    int Function()? nowMs,
  }) {
    final crumb = CaliperSessionContext.normalizeBreadcrumb(
      timestampMs: timestampMs,
      category: category,
      message: message,
      nowMs: nowMs,
    );
    _items.add(crumb);
    if (_items.length > capacity) {
      _items.removeRange(0, _items.length - capacity);
    }
    return crumb;
  }

  List<CaliperBreadcrumb> snapshot() =>
      List<CaliperBreadcrumb>.unmodifiable(_items);

  BreadcrumbAttachSelection selectForAttach({
    int budgetBytes = CaliperSessionContext.breadcrumbAttachBudgetBytes,
  }) {
    return CaliperSessionContext.selectBreadcrumbsForAttach(
      _items,
      budgetBytes: budgetBytes,
    );
  }

  void clear() {
    _items.clear();
  }
}

TimeoutCanceller _defaultTimeoutScheduler(
  void Function() callback,
  int delayMs,
) {
  final timer = Timer(Duration(milliseconds: delayMs), callback);
  return timer.cancel;
}

final Stopwatch _defaultMonotonicStopwatch = Stopwatch()..start();

double _defaultMonotonicNowMs() =>
    _defaultMonotonicStopwatch.elapsedMicroseconds / 1000.0;

/// Tracks one screen's TTID (and optional TTFD via [reportFullyDrawn]), emitting at most one
/// `screen_load` payload with strict contract invariants.
class CaliperScreenLoadHandle {
  CaliperScreenLoadHandle({
    required String screenName,
    String? scene,
    this.waitForFullDisplay = false,
    int timeoutMs = CaliperSessionContext.screenLoadTimeoutMs,
    double Function()? monotonicNowMs,
    TimeoutScheduler? scheduleTimeout,
    required void Function(ScreenLoadPayload payload, String scene) onComplete,
    void Function()? onClosed,
  })  : screenName = CaliperSessionContext.normalizeScreenName(screenName),
        scene = (scene != null && scene.trim().isNotEmpty)
            ? scene.trim()
            : CaliperSessionContext.normalizeScreenName(screenName),
        _monotonicNowMs = monotonicNowMs ?? _defaultMonotonicNowMs,
        _onComplete = onComplete,
        _onClosed = onClosed {
    _startMonoMs = _monotonicNowMs();
    if (timeoutMs > 0) {
      final scheduler = scheduleTimeout ?? _defaultTimeoutScheduler;
      _cancelTimer = scheduler(timeout, timeoutMs);
    }
  }

  final String screenName;
  final String scene;
  final bool waitForFullDisplay;
  final double Function() _monotonicNowMs;
  final void Function(ScreenLoadPayload payload, String scene) _onComplete;
  final void Function()? _onClosed;

  late final double _startMonoMs;
  TimeoutCanceller? _cancelTimer;
  double? _recordedTtidMs;
  double? _pendingTtfdMs;
  bool _finished = false;

  bool get isFinished => _finished;
  double? get ttidMs => _recordedTtidMs;

  /// Records first rendered frame (TTID).
  ScreenLoadPayload? markInitialDisplay() {
    if (_finished) return null;
    _recordedTtidMs ??=
        CaliperSessionContext.clampDurationMs(_monotonicNowMs() - _startMonoMs);
    if (_pendingTtfdMs != null) {
      final ttfd = math.max(_recordedTtidMs!, _pendingTtfdMs!);
      return _emit(
        ScreenLoadPayload(
          screenName: screenName,
          ttidMs: _recordedTtidMs,
          ttfdMs: ttfd,
          result: 'success',
        ),
      );
    }
    if (!waitForFullDisplay) {
      return _emit(
        ScreenLoadPayload(
          screenName: screenName,
          ttidMs: _recordedTtidMs,
          result: 'success',
        ),
      );
    }
    return null;
  }

  /// Explicitly reports Time to Full Display (TTFD). Never imputed automatically.
  ScreenLoadPayload? reportFullyDrawn() {
    if (_finished) return null;
    final elapsed =
        CaliperSessionContext.clampDurationMs(_monotonicNowMs() - _startMonoMs);
    if (_recordedTtidMs != null) {
      final ttfd = math.max(_recordedTtidMs!, elapsed);
      return _emit(
        ScreenLoadPayload(
          screenName: screenName,
          ttidMs: _recordedTtidMs,
          ttfdMs: ttfd,
          result: 'success',
        ),
      );
    }
    _pendingTtfdMs = elapsed;
    return null;
  }

  /// Called when the user leaves the screen before completion.
  ScreenLoadPayload? abort() {
    if (_finished) return null;
    if (_recordedTtidMs != null) {
      return _emit(
        ScreenLoadPayload(
          screenName: screenName,
          ttidMs: _recordedTtidMs,
          result: 'success',
        ),
      );
    }
    return _emit(ScreenLoadPayload(screenName: screenName, result: 'aborted'));
  }

  /// Called when the 30 s screen-load timeout expires.
  ScreenLoadPayload? timeout() {
    if (_finished) return null;
    if (_recordedTtidMs != null) {
      return _emit(
        ScreenLoadPayload(
          screenName: screenName,
          ttidMs: _recordedTtidMs,
          result: 'success',
        ),
      );
    }
    return _emit(ScreenLoadPayload(screenName: screenName, result: 'timeout'));
  }

  /// Silently cancels pending timers without emitting (used on teardown/dispose).
  void cancel() {
    if (_finished) return;
    _finished = true;
    _clearTimer();
    _onClosed?.call();
  }

  ScreenLoadPayload _emit(ScreenLoadPayload payload) {
    _finished = true;
    _clearTimer();
    try {
      _onComplete(payload, scene);
    } catch (_) {
      // Fail-closed: never throw from screen-load telemetry.
    }
    _onClosed?.call();
    return payload;
  }

  void _clearTimer() {
    final cancel = _cancelTimer;
    _cancelTimer = null;
    if (cancel != null) {
      try {
        cancel();
      } catch (_) {
        // ignore
      }
    }
  }
}

/// Bounded parent/child generic span handle reusing W3C 32-hex `trace_id` / 16-hex `span_id`.
class CaliperSpan {
  CaliperSpan({
    required String name,
    required this.scene,
    CaliperSpan? parent,
    Map<String, Object?>? attributes,
    int Function()? wallNowMs,
    double Function()? monotonicNowMs,
    math.Random? random,
    required void Function(SpanPayload payload, String scene) onEnd,
  })  : name = CaliperSessionContext.normalizeSpanName(name),
        _wallNowMs = wallNowMs ?? (() => DateTime.now().millisecondsSinceEpoch),
        _monotonicNowMs = monotonicNowMs ?? _defaultMonotonicNowMs,
        _random = random,
        _onEnd = onEnd {
    if (parent != null &&
        CaliperSessionContext.isValidTraceId(parent.traceId) &&
        CaliperSessionContext.isValidSpanId(parent.spanId)) {
      traceId = parent.traceId;
      parentSpanId = parent.spanId;
    } else {
      traceId = CaliperSessionContext.generateNonZeroHex(16, random: _random);
      parentSpanId = null;
    }
    spanId = CaliperSessionContext._generateDistinctSpanId(
      parentSpanId,
      random: _random,
    );
    final wall = _wallNowMs();
    startTimeMs = wall > 0 ? wall : DateTime.now().millisecondsSinceEpoch;
    _startMonoMs = _monotonicNowMs();
    if (attributes != null) {
      setAttributes(attributes);
    }
  }

  late final String traceId;
  late final String spanId;
  late final String? parentSpanId;
  final String name;
  late final int startTimeMs;
  final String scene;

  final int Function() _wallNowMs;
  final double Function() _monotonicNowMs;
  final math.Random? _random;
  final void Function(SpanPayload payload, String scene) _onEnd;
  late final double _startMonoMs;

  final Map<String, Object?> _rawAttributes = <String, Object?>{};
  final List<SpanCheckpoint> _rawCheckpoints = <SpanCheckpoint>[];
  bool _ended = false;

  bool get isEnded => _ended;

  /// Formats this span as a W3C `traceparent` header (`00-<trace_id>-<span_id>-01`).
  String toTraceparent({bool sampled = true}) {
    return '00-$traceId-$spanId-${sampled ? '01' : '00'}';
  }

  void setAttribute(String key, Object? value) {
    if (_ended) return;
    _rawAttributes[key] = value;
  }

  void setAttributes(Map<String, Object?> attributes) {
    if (_ended) return;
    _rawAttributes.addAll(attributes);
  }

  /// Records a bounded named checkpoint (max 16 per span, name truncated to 48 UTF-8 bytes).
  void addCheckpoint(String name, {double? offsetMs}) {
    if (_ended ||
        _rawCheckpoints.length >= CaliperSessionContext.spanMaxCheckpoints) {
      return;
    }
    final normalizedName = CaliperSessionContext.normalizeCheckpointName(name);
    if (normalizedName.isEmpty) return;
    final rawOffset = (offsetMs != null && offsetMs.isFinite)
        ? offsetMs
        : (_monotonicNowMs() - _startMonoMs);
    _rawCheckpoints
        .add(SpanCheckpoint(name: normalizedName, offsetMs: rawOffset));
  }

  /// Starts a child span inheriting this span's `trace_id` and setting `parent_span_id = spanId`.
  CaliperSpan startChild(
    String name, {
    Map<String, Object?>? attributes,
    String? scene,
  }) {
    return CaliperSpan(
      name: name,
      scene: (scene != null && scene.trim().isNotEmpty)
          ? scene.trim()
          : this.scene,
      parent: this,
      attributes: attributes,
      wallNowMs: _wallNowMs,
      monotonicNowMs: _monotonicNowMs,
      random: _random,
      onEnd: _onEnd,
    );
  }

  /// Ends the span, computes monotonic duration in `[0, 600000]`, sanitizes attributes,
  /// clamps checkpoints to `[0, duration_ms]`, and emits a `span` event once.
  SpanPayload? end({String status = 'ok'}) {
    if (_ended) return null;
    _ended = true;

    final payload = CaliperSessionContext.buildSpanPayload(
      traceId: traceId,
      spanId: spanId,
      parentSpanId: parentSpanId,
      name: name,
      startTimeMs: startTimeMs,
      durationMs: _monotonicNowMs() - _startMonoMs,
      status: status,
      attributes: _rawAttributes,
      checkpoints: _rawCheckpoints,
      random: _random,
    );
    try {
      _onEnd(payload, scene);
    } catch (_) {
      // Fail-closed: never throw from span telemetry.
    }
    return payload;
  }
}
