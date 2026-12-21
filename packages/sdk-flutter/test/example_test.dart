import 'package:caliper_flutter/caliper_flutter.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../example/main.dart' as example;

void main() {
  testWidgets(
      'debug example initializes a local client and marks one first frame',
      (tester) async {
    const channel = MethodChannel('dev.caliper.apm/flutter');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    try {
      await example.main();
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('First frame rendered'), findsOneWidget);
      final config = calls.singleWhere((c) => c.method == 'initializeNative');
      expect(config.arguments['endpointUrl'], 'http://127.0.0.1:8088');
      expect(config.arguments['appId'], 'dev.caliper.first');
      expect(config.arguments['env'], 'dev');
      expect(calls.where((c) => c.method == 'markFirstContentFrame'),
          hasLength(1));
    } finally {
      await CaliperFlutter.dispose();
      messenger.setMockMethodCallHandler(channel, null);
    }
  });
}
