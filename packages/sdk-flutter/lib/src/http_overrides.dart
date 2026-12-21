import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'contract.dart';

/// W3C Trace Context (`traceparent: 00-<32hex>-<16hex>-01`) value object.
class W3CTraceContext {
  const W3CTraceContext({
    required this.traceId,
    required this.spanId,
    required this.traceparent,
  });

  final String traceId;
  final String spanId;
  final String traceparent;
}

/// Generates a non-zero W3C `traceparent` header matching Caliper server validation.
W3CTraceContext generateW3CTraceparent({
  bool sampled = true,
  math.Random? random,
}) {
  final rng = random ?? _secureOrDefaultRandom();
  final traceId = _randomNonZeroHex(rng, 16);
  final spanId = _randomNonZeroHex(rng, 8);
  final flags = sampled ? '01' : '00';
  return W3CTraceContext(
    traceId: traceId,
    spanId: spanId,
    traceparent: '00-$traceId-$spanId-$flags',
  );
}

math.Random _secureOrDefaultRandom() {
  try {
    return math.Random.secure();
  } catch (_) {
    return math.Random();
  }
}

String _randomNonZeroHex(math.Random rng, int byteLen) {
  final buf = StringBuffer();
  var nonZero = false;
  for (var i = 0; i < byteLen; i++) {
    final b = rng.nextInt(256);
    if (b != 0) nonZero = true;
    buf.write(b.toRadixString(16).padLeft(2, '0'));
  }
  final hex = buf.toString();
  if (nonZero) return hex;
  return '${'0' * (byteLen * 2 - 1)}1';
}

final RegExp _uuidSegRe = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);
final RegExp _numericSegRe = RegExp(r'^\d+$');
final RegExp _hexIdSegRe = RegExp(r'^[0-9a-fA-F]{16,}$');

/// Normalizes dynamic URL path identifiers (`/v1/orders/94821` -> `/v1/orders/:id`)
/// to prevent high-cardinality cardinality explosions and PII leakage.
String normalizeUrlOperation(Uri uri) {
  final rawPath = uri.path.isEmpty ? '/' : uri.path;
  final segments = rawPath.split('/');
  final out = <String>[];
  for (final seg in segments) {
    if (seg.isEmpty) continue;
    if (_numericSegRe.hasMatch(seg) ||
        _uuidSegRe.hasMatch(seg) ||
        _hexIdSegRe.hasMatch(seg)) {
      out.add(':id');
    } else {
      out.add(seg);
    }
  }
  final normalized = '/${out.join('/')}';
  return normalized.length <= 128 ? normalized : normalized.substring(0, 128);
}

/// One completed logical API call sample used to build `network_summary` windows.
class ApiCallSample {
  const ApiCallSample({
    required this.startMs,
    required this.endMs,
    this.failure,
  });

  final int startMs;
  final int endMs;
  final FailureDomain? failure;
}

/// Aggregated logical API window payload (`network_summary`).
class NetworkSummaryPayload {
  const NetworkSummaryPayload({
    required this.windowDurationMs,
    required this.callCount,
    required this.failureCounts,
    required this.durationBuckets,
    required this.durationSumMs,
  });

  final int windowDurationMs;
  final int callCount;
  final Map<String, int> failureCounts;
  final List<int> durationBuckets;
  final double durationSumMs;

  Map<String, Object?> toJson() => <String, Object?>{
        'window_duration_ms': windowDurationMs,
        'call_count': callCount,
        'failure_counts': failureCounts,
        'duration_buckets': durationBuckets,
        'duration_sum_ms': durationSumMs,
      };
}

/// Sampled `dart:io` transport record (`network_transport`).
///
/// Note (Zero-Lie): `dart:io` `HttpClient` does not expose separate DNS/TCP/TLS
/// socket handshake timings, so `dns_ms`/`tcp_ms`/`tls_ms` are omitted (`null`)
/// rather than fabricated as `0`.
class NetworkTransportSample {
  const NetworkTransportSample({
    required this.operation,
    required this.method,
    required this.statusCode,
    required this.result,
    this.ttfbMs,
    this.bodyMs,
    required this.totalMs,
    this.traceId,
    this.spanId,
  });

  final String operation;
  final String method;
  final int statusCode;
  final String result;
  final double? ttfbMs;
  final double? bodyMs;
  final double totalMs;
  final String? traceId;
  final String? spanId;

  Map<String, Object?> toJson() {
    final map = <String, Object?>{
      'operation': operation,
      'method': method,
      'status_code': statusCode.clamp(0, 599),
      'result': result,
      'total_ms': totalMs.clamp(0.0, 600000.0),
    };
    if (ttfbMs != null && ttfbMs!.isFinite && ttfbMs! >= 0) {
      map['ttfb_ms'] = ttfbMs!.clamp(0.0, 600000.0);
    }
    if (bodyMs != null && bodyMs!.isFinite && bodyMs! >= 0) {
      map['body_ms'] = bodyMs!.clamp(0.0, 600000.0);
    }
    if (traceId != null && traceId!.length == 32) {
      map['trace_id'] = traceId;
    }
    if (spanId != null && spanId!.length == 16) {
      map['span_id'] = spanId;
    }
    return map;
  }
}

/// In-memory window aggregator achieving ~500x fewer platform channel calls than
/// emitting one bridge message per HTTP call.
class CaliperNetworkAggregator {
  CaliperNetworkAggregator({
    int Function()? nowMs,
  }) : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch) {
    final t = _nowMs();
    _observationStartMs = t;
    _windowStartMs = t;
  }

  final int Function() _nowMs;
  late int _observationStartMs;
  late int _windowStartMs;
  final List<ApiCallSample> _samples = <ApiCallSample>[];

  void record(ApiCallSample sample) {
    if (_samples.length >= 100000) return;
    _samples.add(sample);
  }

  void resetObservation() {
    final t = _nowMs();
    _observationStartMs = t;
    _windowStartMs = t;
    _samples.clear();
  }

  /// Emits one `NetworkSummaryPayload` for completed calls observed since the
  /// previous window flush (excluding calls started before `_observationStartMs`).
  NetworkSummaryPayload? takeWindowPayload() {
    final endMs = _nowMs();
    final rawDuration = endMs - _windowStartMs;
    if (rawDuration <= 0) return null;

    final buckets = List<int>.filled(CaliperContract.histogramBucketCount, 0);
    final failures = <String, int>{
      'http': 0,
      'business': 0,
      'parse': 0,
      'network': 0,
      'timeout': 0,
    };
    var callCount = 0;
    var durationSumMs = 0.0;

    for (final s in _samples) {
      if (s.startMs < _observationStartMs) continue;
      if (s.endMs < _windowStartMs || s.endMs > endMs) continue;
      final dur = math.max(0, s.endMs - s.startMs).toDouble();
      callCount += 1;
      durationSumMs += dur;
      buckets[CaliperContract.durationBucketIndex(dur)] += 1;
      if (s.failure != null) {
        failures[s.failure!.wireValue] =
            (failures[s.failure!.wireValue] ?? 0) + 1;
      }
    }

    _windowStartMs = endMs;
    _samples.clear();

    if (callCount == 0) return null;
    return NetworkSummaryPayload(
      windowDurationMs: rawDuration.clamp(1, 300000),
      callCount: callCount,
      failureCounts: failures,
      durationBuckets: buckets,
      durationSumMs: durationSumMs,
    );
  }
}

/// Configuration for `CaliperHttpOverrides` (`dart:io` global HTTP instrumentation).
class CaliperHttpConfig {
  const CaliperHttpConfig({
    this.apiAllowlist = const <Pattern>[],
    this.tracePropagationTargets = const <Pattern>[],
    this.collectorEndpointUri,
    this.emitTransportSamples = true,
    this.isBusinessError,
  });

  /// Hosts or URL patterns entering the Zero-Lie logical API denominator (`network_summary`).
  final List<Pattern> apiAllowlist;

  /// Hosts or URL patterns receiving W3C `traceparent` headers.
  final List<Pattern> tracePropagationTargets;

  /// Caliper collector endpoint automatically excluded to prevent feedback loops.
  final Uri? collectorEndpointUri;

  /// Whether to emit per-request `network_transport` records for allowlisted CRUD calls.
  final bool emitTransportSamples;

  /// Optional callback classifying HTTP 2xx responses carrying a business error.
  final bool Function(int statusCode, Uri uri)? isBusinessError;

  bool isCollectorRequest(Uri uri) {
    final col = collectorEndpointUri;
    if (col == null) return false;
    final colPort = col.hasPort ? col.port : (col.scheme == 'https' ? 443 : 80);
    final reqPort = uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
    if (uri.host.toLowerCase() != col.host.toLowerCase() ||
        reqPort != colPort) {
      return false;
    }
    return uri.path.startsWith('/v1/ingest') ||
        uri.path.startsWith('/v1/policy') ||
        uri.path.startsWith('/v1/remote-logs');
  }

  bool matchesAllowlist(Uri uri) => _matchesPatterns(uri, apiAllowlist);

  bool shouldPropagateTrace(Uri uri) =>
      _matchesPatterns(uri, tracePropagationTargets);

  static bool _matchesPatterns(Uri uri, List<Pattern> patterns) {
    if (patterns.isEmpty) return false;
    final full = uri.toString();
    final host = uri.host;
    for (final p in patterns) {
      if (p is String) {
        if (p == '*') return true;
        if (host.contains(p) || full.contains(p)) return true;
      } else if (p is RegExp) {
        if (p.hasMatch(full) || p.hasMatch(host)) return true;
      }
    }
    return false;
  }
}

/// Drop-in `dart:io` `HttpOverrides` automatically instrumenting `package:http`,
/// `Dio`, and `Image.network` while chaining any previously installed `HttpOverrides`.
class CaliperHttpOverrides extends HttpOverrides {
  CaliperHttpOverrides({
    required this.config,
    required this.aggregator,
    this.onTransportSample,
    this.previousOverrides,
    int Function()? nowMs,
    math.Random? random,
  })  : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch),
        _random = random;

  final CaliperHttpConfig config;
  final CaliperNetworkAggregator aggregator;
  final void Function(NetworkTransportSample sample)? onTransportSample;
  final HttpOverrides? previousOverrides;
  final int Function() _nowMs;
  final math.Random? _random;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final delegate = previousOverrides != null
        ? previousOverrides!.createHttpClient(context)
        : super.createHttpClient(context);
    return _CaliperHttpClient(
      delegate: delegate,
      config: config,
      aggregator: aggregator,
      onTransportSample: onTransportSample,
      nowMs: _nowMs,
      random: _random,
    );
  }
}

const Set<String> _validProtocolMethods = <String>{
  'GET',
  'POST',
  'PUT',
  'PATCH',
  'DELETE',
};

class _CaliperHttpClient implements HttpClient {
  _CaliperHttpClient({
    required HttpClient delegate,
    required this.config,
    required this.aggregator,
    required this.onTransportSample,
    required this.nowMs,
    required this.random,
  }) : _delegate = delegate;

  final HttpClient _delegate;
  final CaliperHttpConfig config;
  final CaliperNetworkAggregator aggregator;
  final void Function(NetworkTransportSample sample)? onTransportSample;
  final int Function() nowMs;
  final math.Random? random;

  Future<HttpClientRequest> _wrapRequest(
    Future<HttpClientRequest> futureReq,
    String method,
    Uri uri,
  ) async {
    if (config.isCollectorRequest(uri)) {
      return futureReq;
    }
    final trackDenominator = config.matchesAllowlist(uri);
    final propagateTrace = config.shouldPropagateTrace(uri);
    if (!trackDenominator && !propagateTrace) {
      return futureReq;
    }

    final startMs = nowMs();
    try {
      final req = await futureReq;
      W3CTraceContext? traceCtx;
      if (propagateTrace && req.headers.value('traceparent') == null) {
        traceCtx = generateW3CTraceparent(sampled: true, random: random);
        req.headers.set('traceparent', traceCtx.traceparent);
      }
      if (!trackDenominator) {
        return req;
      }
      return _CaliperHttpClientRequest(
        delegate: req,
        uri: uri,
        method: method.toUpperCase(),
        startMs: startMs,
        traceCtx: traceCtx,
        config: config,
        aggregator: aggregator,
        onTransportSample: onTransportSample,
        nowMs: nowMs,
      );
    } catch (err) {
      if (trackDenominator) {
        final endMs = math.max(startMs, nowMs());
        final failure = _classifyError(err);
        aggregator.record(
          ApiCallSample(startMs: startMs, endMs: endMs, failure: failure),
        );
        _emitTransportIfAllowed(
          uri: uri,
          method: method.toUpperCase(),
          statusCode: 0,
          result: failure == FailureDomain.timeout ? 'timeout' : 'failed',
          totalMs: (endMs - startMs).toDouble(),
          traceCtx: null,
        );
      }
      rethrow;
    }
  }

  void _emitTransportIfAllowed({
    required Uri uri,
    required String method,
    required int statusCode,
    required String result,
    double? ttfbMs,
    double? bodyMs,
    required double totalMs,
    required W3CTraceContext? traceCtx,
  }) {
    if (!config.emitTransportSamples || onTransportSample == null) return;
    if (!_validProtocolMethods.contains(method)) return;
    try {
      onTransportSample!(NetworkTransportSample(
        operation: normalizeUrlOperation(uri),
        method: method,
        statusCode: statusCode,
        result: result,
        ttfbMs: ttfbMs,
        bodyMs: bodyMs,
        totalMs: totalMs,
        traceId: traceCtx?.traceId,
        spanId: traceCtx?.spanId,
      ));
    } catch (_) {
      // Fail-closed
    }
  }

  static Uri _buildUri(String host, int port, String path) {
    final scheme = port == 443 ? 'https' : 'http';
    final safePath = path.startsWith('/') ? path : '/$path';
    return Uri(scheme: scheme, host: host, port: port, path: safePath);
  }

  @override
  Future<HttpClientRequest> open(
          String method, String host, int port, String path) =>
      _wrapRequest(_delegate.open(method, host, port, path), method,
          _buildUri(host, port, path));

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      _wrapRequest(_delegate.openUrl(method, url), method, url);

  @override
  Future<HttpClientRequest> get(String host, int port, String path) =>
      _wrapRequest(
          _delegate.get(host, port, path), 'GET', _buildUri(host, port, path));

  @override
  Future<HttpClientRequest> getUrl(Uri url) =>
      _wrapRequest(_delegate.getUrl(url), 'GET', url);

  @override
  Future<HttpClientRequest> post(String host, int port, String path) =>
      _wrapRequest(_delegate.post(host, port, path), 'POST',
          _buildUri(host, port, path));

  @override
  Future<HttpClientRequest> postUrl(Uri url) =>
      _wrapRequest(_delegate.postUrl(url), 'POST', url);

  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      _wrapRequest(
          _delegate.put(host, port, path), 'PUT', _buildUri(host, port, path));

  @override
  Future<HttpClientRequest> putUrl(Uri url) =>
      _wrapRequest(_delegate.putUrl(url), 'PUT', url);

  @override
  Future<HttpClientRequest> delete(String host, int port, String path) =>
      _wrapRequest(_delegate.delete(host, port, path), 'DELETE',
          _buildUri(host, port, path));

  @override
  Future<HttpClientRequest> deleteUrl(Uri url) =>
      _wrapRequest(_delegate.deleteUrl(url), 'DELETE', url);

  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      _wrapRequest(_delegate.patch(host, port, path), 'PATCH',
          _buildUri(host, port, path));

  @override
  Future<HttpClientRequest> patchUrl(Uri url) =>
      _wrapRequest(_delegate.patchUrl(url), 'PATCH', url);

  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      _wrapRequest(_delegate.head(host, port, path), 'HEAD',
          _buildUri(host, port, path));

  @override
  Future<HttpClientRequest> headUrl(Uri url) =>
      _wrapRequest(_delegate.headUrl(url), 'HEAD', url);

  @override
  bool get autoUncompress => _delegate.autoUncompress;
  @override
  set autoUncompress(bool value) => _delegate.autoUncompress = value;

  @override
  Duration? get connectionTimeout => _delegate.connectionTimeout;
  @override
  set connectionTimeout(Duration? value) => _delegate.connectionTimeout = value;

  @override
  Duration get idleTimeout => _delegate.idleTimeout;
  @override
  set idleTimeout(Duration value) => _delegate.idleTimeout = value;

  @override
  int? get maxConnectionsPerHost => _delegate.maxConnectionsPerHost;
  @override
  set maxConnectionsPerHost(int? value) =>
      _delegate.maxConnectionsPerHost = value;

  @override
  String? get userAgent => _delegate.userAgent;
  @override
  set userAgent(String? value) => _delegate.userAgent = value;

  @override
  void addCredentials(
          Uri url, String realm, HttpClientCredentials credentials) =>
      _delegate.addCredentials(url, realm, credentials);

  @override
  void addProxyCredentials(String host, int port, String realm,
          HttpClientCredentials credentials) =>
      _delegate.addProxyCredentials(host, port, realm, credentials);

  @override
  set authenticate(
          Future<bool> Function(Uri url, String scheme, String? realm)? f) =>
      _delegate.authenticate = f;

  @override
  set authenticateProxy(
          Future<bool> Function(
                  String host, int port, String scheme, String? realm)?
              f) =>
      _delegate.authenticateProxy = f;

  @override
  set badCertificateCallback(
          bool Function(X509Certificate cert, String host, int port)?
              callback) =>
      _delegate.badCertificateCallback = callback;

  @override
  set connectionFactory(
    Future<ConnectionTask<Socket>> Function(
            Uri url, String? proxyHost, int? proxyPort)?
        f,
  ) =>
      _delegate.connectionFactory = f;

  @override
  set findProxy(String Function(Uri url)? f) => _delegate.findProxy = f;

  @override
  set keyLog(Function(String line)? callback) => _delegate.keyLog = callback;

  @override
  void close({bool force = false}) => _delegate.close(force: force);
}

class _CaliperHttpClientRequest implements HttpClientRequest {
  _CaliperHttpClientRequest({
    required HttpClientRequest delegate,
    required Uri uri,
    required String method,
    required this.startMs,
    required this.traceCtx,
    required this.config,
    required this.aggregator,
    required this.onTransportSample,
    required this.nowMs,
  })  : _delegate = delegate,
        _uri = uri,
        _method = method;

  final HttpClientRequest _delegate;
  final Uri _uri;
  final String _method;
  final int startMs;
  final W3CTraceContext? traceCtx;
  final CaliperHttpConfig config;
  final CaliperNetworkAggregator aggregator;
  final void Function(NetworkTransportSample sample)? onTransportSample;
  final int Function() nowMs;

  bool _finalized = false;

  void _finalize({
    required int statusCode,
    required String transportResult,
    required FailureDomain? failure,
    double? ttfbMs,
    double? bodyMs,
    int? endMsOverride,
  }) {
    if (_finalized) return;
    _finalized = true;
    final endMs = math.max(startMs, endMsOverride ?? nowMs());
    aggregator.record(
      ApiCallSample(startMs: startMs, endMs: endMs, failure: failure),
    );
    if (config.emitTransportSamples &&
        onTransportSample != null &&
        _validProtocolMethods.contains(_method)) {
      try {
        onTransportSample!(NetworkTransportSample(
          operation: normalizeUrlOperation(_uri),
          method: _method,
          statusCode: statusCode,
          result: transportResult,
          ttfbMs: ttfbMs,
          bodyMs: bodyMs,
          totalMs: (endMs - startMs).toDouble(),
          traceId: traceCtx?.traceId,
          spanId: traceCtx?.spanId,
        ));
      } catch (_) {
        // Fail-closed
      }
    }
  }

  @override
  Future<HttpClientResponse> close() async {
    final sendDoneMs = nowMs();
    try {
      final resp = await _delegate.close();
      final headersReceivedMs = math.max(sendDoneMs, nowMs());
      final ttfbMs = (headersReceivedMs - sendDoneMs).toDouble();
      return _CaliperHttpClientResponse(
        delegate: resp,
        headersReceivedMs: headersReceivedMs,
        nowMs: nowMs,
        onComplete: (int endMs, Object? streamError) {
          final bodyMs = math.max(0, endMs - headersReceivedMs).toDouble();
          if (streamError != null) {
            final fail = _classifyError(streamError);
            _finalize(
              statusCode: resp.statusCode,
              transportResult:
                  fail == FailureDomain.timeout ? 'timeout' : 'failed',
              failure: fail,
              ttfbMs: ttfbMs,
              bodyMs: bodyMs,
              endMsOverride: endMs,
            );
            return;
          }
          final code = resp.statusCode;
          FailureDomain? fail;
          if (code >= 400 || code == 0) {
            fail = FailureDomain.http;
          } else if (config.isBusinessError?.call(code, _uri) ?? false) {
            fail = FailureDomain.business;
          }
          _finalize(
            statusCode: code,
            transportResult: (code >= 500 || code == 0) ? 'failed' : 'success',
            failure: fail,
            ttfbMs: ttfbMs,
            bodyMs: bodyMs,
            endMsOverride: endMs,
          );
        },
      );
    } catch (err) {
      final fail = _classifyError(err);
      _finalize(
        statusCode: 0,
        transportResult: fail == FailureDomain.timeout ? 'timeout' : 'failed',
        failure: fail,
      );
      rethrow;
    }
  }

  @override
  void abort([Object? exception, StackTrace? stackTrace]) {
    _finalize(
      statusCode: 0,
      transportResult: 'cancelled',
      failure: FailureDomain.network,
    );
    _delegate.abort(exception, stackTrace);
  }

  @override
  bool get bufferOutput => _delegate.bufferOutput;
  @override
  set bufferOutput(bool value) => _delegate.bufferOutput = value;

  @override
  int get contentLength => _delegate.contentLength;
  @override
  set contentLength(int value) => _delegate.contentLength = value;

  @override
  Encoding get encoding => _delegate.encoding;
  @override
  set encoding(Encoding value) => _delegate.encoding = value;

  @override
  bool get followRedirects => _delegate.followRedirects;
  @override
  set followRedirects(bool value) => _delegate.followRedirects = value;

  @override
  int get maxRedirects => _delegate.maxRedirects;
  @override
  set maxRedirects(int value) => _delegate.maxRedirects = value;

  @override
  bool get persistentConnection => _delegate.persistentConnection;
  @override
  set persistentConnection(bool value) =>
      _delegate.persistentConnection = value;

  @override
  HttpConnectionInfo? get connectionInfo => _delegate.connectionInfo;
  @override
  List<Cookie> get cookies => _delegate.cookies;
  @override
  Future<HttpClientResponse> get done => _delegate.done;
  @override
  HttpHeaders get headers => _delegate.headers;
  @override
  String get method => _delegate.method;
  @override
  Uri get uri => _delegate.uri;

  @override
  void add(List<int> data) => _delegate.add(data);
  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _delegate.addError(error, stackTrace);
  @override
  Future<dynamic> addStream(Stream<List<int>> stream) =>
      _delegate.addStream(stream);
  @override
  Future<dynamic> flush() => _delegate.flush();
  @override
  void write(Object? object) => _delegate.write(object);
  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) =>
      _delegate.writeAll(objects, separator);
  @override
  void writeCharCode(int charCode) => _delegate.writeCharCode(charCode);
  @override
  void writeln([Object? object = '']) => _delegate.writeln(object);
}

class _CaliperHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _CaliperHttpClientResponse({
    required HttpClientResponse delegate,
    required this.headersReceivedMs,
    required this.nowMs,
    required this.onComplete,
  }) : _delegate = delegate;

  final HttpClientResponse _delegate;
  final int headersReceivedMs;
  final int Function() nowMs;
  final void Function(int endMs, Object? error) onComplete;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return _delegate.listen(
      onData,
      onError: (Object error, StackTrace stackTrace) {
        onComplete(nowMs(), error);
        if (onError is void Function(Object, StackTrace)) {
          onError(error, stackTrace);
        } else if (onError is void Function(Object)) {
          onError(error);
        }
      },
      onDone: () {
        onComplete(nowMs(), null);
        onDone?.call();
      },
      cancelOnError: cancelOnError,
    );
  }

  @override
  Future<Socket> detachSocket() {
    onComplete(nowMs(), null);
    return _delegate.detachSocket();
  }

  @override
  X509Certificate? get certificate => _delegate.certificate;
  @override
  HttpClientResponseCompressionState get compressionState =>
      _delegate.compressionState;
  @override
  HttpConnectionInfo? get connectionInfo => _delegate.connectionInfo;
  @override
  int get contentLength => _delegate.contentLength;
  @override
  List<Cookie> get cookies => _delegate.cookies;
  @override
  HttpHeaders get headers => _delegate.headers;
  @override
  bool get isRedirect => _delegate.isRedirect;
  @override
  bool get persistentConnection => _delegate.persistentConnection;
  @override
  String get reasonPhrase => _delegate.reasonPhrase;
  @override
  Future<HttpClientResponse> redirect([
    String? method,
    Uri? url,
    bool? followLoops,
  ]) =>
      _delegate.redirect(method, url, followLoops);
  @override
  List<RedirectInfo> get redirects => _delegate.redirects;
  @override
  int get statusCode => _delegate.statusCode;
}

FailureDomain _classifyError(Object err) {
  if (err is TimeoutException) return FailureDomain.timeout;
  final msg = err.toString().toLowerCase();
  if (msg.contains('timeout') || msg.contains('timed out')) {
    return FailureDomain.timeout;
  }
  if (err is FormatException) return FailureDomain.parse;
  return FailureDomain.network;
}
