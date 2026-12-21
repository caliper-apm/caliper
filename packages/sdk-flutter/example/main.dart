// Copy to a Flutter test application's lib/main.dart. Start the collector
// with ./scripts/first-event.sh dev.caliper.first in a Caliper checkout.
import 'package:caliper_flutter/caliper_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (kDebugMode) {
    await CaliperFlutter.init(
      const CaliperFlutterConfig(
        endpointUrl: 'http://127.0.0.1:8088',
        appId: 'dev.caliper.first',
        env: 'dev',
        appVersion: '1.0',
        buildNumber: '1',
        enableAutoHttpTracking: false,
        enableErrorTracking: false,
      ),
    );
  }
  // The adapter marks the first content frame automatically.
  runApp(const Directionality(
    textDirection: TextDirection.ltr,
    child: ColoredBox(
      color: Color(0xFFF4F7FC),
      child: Center(
        child: Padding(
          padding: EdgeInsets.all(28),
          child: Text(
            kDebugMode
                ? 'First frame rendered. Check the local Caliper console '
                    'for a receipt from dev.caliper.first.'
                : 'Local telemetry is disabled outside debug builds.',
            style:
                TextStyle(color: Color(0xFF142A49), fontSize: 21, height: 1.4),
            textAlign: TextAlign.center,
          ),
        ),
      ),
    ),
  ));
}
