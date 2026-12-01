import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:caliper_flutter/caliper_flutter.dart';
import 'package:flutter/material.dart';

/// Demonstrates `CaliperFlutter.startJourney` multi-stage waterfalls and
/// `dart:io` `HttpClient` automatic W3C `traceparent` propagation.
class CheckoutScreen extends StatefulWidget {
  const CheckoutScreen({
    super.key,
    required this.mockApiBase,
  });

  final String mockApiBase;

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  String _status = 'Ready to submit order';
  bool _submitting = false;

  Future<void> _submitOrder({required bool simulateOffline}) async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _status = 'Submitting order...';
    });

    final journey = CaliperFlutter.startJourney('checkout_submit');
    try {
      // Stage 1: Cart validation
      await Future<void>.delayed(const Duration(milliseconds: 25));
      journey.markStage('validate_cart');

      // Stage 2: dart:io RPC (automatically wrapped by CaliperHttpOverrides)
      if (!simulateOffline) {
        final client = HttpClient();
        try {
          final uri = Uri.parse('${widget.mockApiBase}/api/v1/feed');
          final req = await client.getUrl(uri);
          final resp = await req.close();
          await resp.transform(utf8.decoder).join();
          if (resp.statusCode >= 400) {
            throw HttpException('HTTP ${resp.statusCode}', uri: uri);
          }
        } finally {
          client.close();
        }
      } else {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      journey.markStage('payment_rpc');

      // Stage 3: Receipt render
      await Future<void>.delayed(const Duration(milliseconds: 15));
      journey.markStage('render_receipt');
      journey.finish(status: 'success');

      if (mounted) {
        setState(() => _status = 'Order succeeded (journey recorded)');
      }
    } catch (err) {
      journey.finish(status: 'failure', errorCode: err.runtimeType.toString());
      if (mounted) {
        setState(() => _status = 'Order failed: $err');
      }
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Checkout Journey')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(_status, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _submitting ? null : () => unawaited(_submitOrder(simulateOffline: false)),
              child: const Text('Submit Order (Live Mock API + W3C traceparent)'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: _submitting ? null : () => unawaited(_submitOrder(simulateOffline: true)),
              child: const Text('Run Local Journey Only (No Network)'),
            ),
          ],
        ),
      ),
    );
  }
}
