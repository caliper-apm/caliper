import 'dart:convert';
import 'dart:io';

import 'package:caliper_flutter/caliper_flutter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CaliperHttpOverrides & W3C traceparent', () {
    test('normalizes dynamic URL IDs and UUIDs cleanly', () {
      expect(
        normalizeUrlOperation(
            Uri.parse('https://api.example.com/v1/orders/94821/items')),
        '/v1/orders/:id/items',
      );
      expect(
        normalizeUrlOperation(
          Uri.parse(
              'https://api.example.com/v1/users/550e8400-e29b-41d4-a716-446655440000/profile'),
        ),
        '/v1/users/:id/profile',
      );
    });

    test('generates valid non-zero W3C traceparent', () {
      final ctx = generateW3CTraceparent(sampled: true);
      expect(RegExp(r'^[a-f0-9]{32}$').hasMatch(ctx.traceId), isTrue);
      expect(RegExp(r'^[a-f0-9]{16}$').hasMatch(ctx.spanId), isTrue);
      expect(ctx.traceparent, '00-${ctx.traceId}-${ctx.spanId}-01');
    });

    test(
        'intercepts dart:io HTTP, injects traceparent, aggregates summary, and skips collector',
        () async {
      String? receivedTraceparent;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((HttpRequest req) async {
        if (req.uri.path == '/v1/ingest') {
          req.response.statusCode = 202;
          await req.response.close();
          return;
        }
        receivedTraceparent = req.headers.value('traceparent');
        if (req.uri.path.contains('/fail')) {
          req.response.statusCode = 502;
          req.response.write('bad gateway');
          await req.response.close();
          return;
        }
        req.response.statusCode = 200;
        req.response.write('{"ok":true}');
        await req.response.close();
      });

      final aggregator = CaliperNetworkAggregator();
      final transports = <NetworkTransportSample>[];
      final collectorUri =
          Uri.parse('http://127.0.0.1:${server.port}/v1/ingest');

      final overrides = CaliperHttpOverrides(
        config: CaliperHttpConfig(
          apiAllowlist: <Pattern>['127.0.0.1'],
          tracePropagationTargets: <Pattern>['127.0.0.1'],
          collectorEndpointUri: collectorUri,
        ),
        aggregator: aggregator,
        onTransportSample: transports.add,
      );

      await HttpOverrides.runWithHttpOverrides(() async {
        final client = HttpClient();
        try {
          // 1. Business API 200 OK
          final req1 = await client.getUrl(
            Uri.parse('http://127.0.0.1:${server.port}/v1/orders/12345'),
          );
          final resp1 = await req1.close();
          await resp1.transform(utf8.decoder).join();

          // 2. Business API 502 error
          final req2 = await client.postUrl(
            Uri.parse('http://127.0.0.1:${server.port}/v1/orders/fail'),
          );
          final resp2 = await req2.close();
          await resp2.transform(utf8.decoder).join();

          // 3. Collector self-call must be ignored (no feedback loop!)
          final req3 = await client.postUrl(collectorUri);
          final resp3 = await req3.close();
          await resp3.drain<void>();
        } finally {
          client.close(force: true);
        }
      }, overrides);

      expect(receivedTraceparent, isNotNull);
      expect(
        RegExp(r'^00-[a-f0-9]{32}-[a-f0-9]{16}-01$')
            .hasMatch(receivedTraceparent!),
        isTrue,
      );

      expect(transports.length, 2);
      expect(transports[0].operation, '/v1/orders/:id');
      expect(transports[0].method, 'GET');
      expect(transports[0].statusCode, 200);
      expect(transports[0].result, 'success');
      expect(transports[0].traceId, isNotNull);
      // Zero-Lie: dart:io must never fabricate dns_ms/tcp_ms/tls_ms!
      final json0 = transports[0].toJson();
      expect(json0.containsKey('dns_ms'), isFalse);
      expect(json0.containsKey('tcp_ms'), isFalse);
      expect(json0.containsKey('tls_ms'), isFalse);
      expect(json0['ttfb_ms'], isNotNull);
      expect(json0['body_ms'], isNotNull);

      expect(transports[1].statusCode, 502);
      expect(transports[1].result, 'failed');

      await Future<void>.delayed(const Duration(milliseconds: 5));
      final summary = aggregator.takeWindowPayload();
      expect(summary, isNotNull);
      expect(summary!.callCount, 2);
      expect(summary.failureCounts['http'], 1);
      expect(summary.durationBuckets.reduce((a, b) => a + b), 2);
    });
  });
}
