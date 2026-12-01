import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:caliper_flutter/caliper_flutter.dart';
import 'package:flutter/material.dart';

/// 1-tap Flutter Chaos Lab verifying end-to-end fault attribution in Caliper Console.
class ChaosLabScreen extends StatefulWidget {
  const ChaosLabScreen({
    super.key,
    required this.mockApiBase,
  });

  final String mockApiBase;

  @override
  State<ChaosLabScreen> createState() => _ChaosLabScreenState();
}

class _ChaosLabScreenState extends State<ChaosLabScreen> {
  String _lastAction = 'Tap any fault below to emit live telemetry';

  void _recordHandledDartCrash() {
    CaliperFlutter.addBreadcrumb('chaos', 'trigger_handled_dart_exception');
    try {
      _throwSyntheticCheckoutError();
    } catch (err, stack) {
      CaliperFlutter.captureException(err, stack, fatal: false);
    }
    setState(() => _lastAction = 'Captured handled Dart StateError');
  }

  void _triggerUnhandledAsyncCrash() {
    CaliperFlutter.addBreadcrumb('chaos', 'trigger_unhandled_async_exception');
    setState(() => _lastAction = 'Scheduled unhandled Future exception');
    // Caught by PlatformDispatcher.instance.onError with full AOT/symbolic stack.
    unawaited(Future<void>.microtask(_throwSyntheticCheckoutError));
  }

  @pragma('vm:never-inline')
  Never _throwSyntheticCheckoutError() {
    throw StateError('Chaos Lab: synthetic Flutter checkout state corruption');
  }

  void _triggerUiThreadStall() {
    CaliperFlutter.addBreadcrumb('chaos', 'trigger_ui_stall_250ms');
    final sw = Stopwatch()..start();
    while (sw.elapsedMilliseconds < 250) {
      // Intentional synchronous Dart UI thread stall for jank verification.
    }
    setState(() => _lastAction = 'Injected ${sw.elapsedMilliseconds}ms Dart UI stall');
  }

  Future<void> _callMockApi() async {
    CaliperFlutter.addBreadcrumb('chaos', 'call_mock_api');
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse('${widget.mockApiBase}/api/v1/feed'));
      final resp = await req.close();
      await resp.transform(utf8.decoder).join();
      if (mounted) {
        setState(() => _lastAction = 'Mock API responded HTTP ${resp.statusCode}');
      }
    } catch (err) {
      if (mounted) {
        setState(() => _lastAction = 'Mock API error captured: $err');
      }
    } finally {
      client.close();
    }
  }

  Future<void> _flushNow() async {
    await CaliperFlutter.flushWindow(flushNative: true);
    if (mounted) {
      setState(() => _lastAction = 'Flushed Dart window & Native spool');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Flutter Chaos Lab')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(_lastAction),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.tonal(
            onPressed: _recordHandledDartCrash,
            child: const Text('1. Capture Handled Dart Error (AOT DWARF Ready)'),
          ),
          const SizedBox(height: 8),
          FilledButton.tonal(
            onPressed: _triggerUnhandledAsyncCrash,
            child: const Text('2. Trigger Unhandled Async Exception (Fatal)'),
          ),
          const SizedBox(height: 8),
          FilledButton.tonal(
            onPressed: _triggerUiThreadStall,
            child: const Text('3. Inject 250ms Dart UI Thread Stall'),
          ),
          const SizedBox(height: 8),
          FilledButton.tonal(
            onPressed: () => unawaited(_callMockApi()),
            child: const Text('4. Fire dart:io Request to Mock API (W3C Trace)'),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () => unawaited(_flushNow()),
            child: const Text('5. Flush Telemetry Window Now'),
          ),
        ],
      ),
    );
  }
}
