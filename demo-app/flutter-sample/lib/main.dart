import 'dart:async';

import 'package:caliper_flutter/caliper_flutter.dart';
import 'package:flutter/material.dart';

import 'src/catalog_screen.dart';
import 'src/chaos_lab_screen.dart';
import 'src/checkout_screen.dart';

/// Toggle via `--dart-define=CALIPER_ENABLED=false` for clean OFF-vs-ON
/// physical-device Release AOT overhead benchmarks.
const bool kCaliperEnabled =
    bool.fromEnvironment('CALIPER_ENABLED', defaultValue: true);
const String kCaliperEndpoint = String.fromEnvironment(
  'CALIPER_ENDPOINT',
  defaultValue: 'http://127.0.0.1:8080',
);
const String kMockApiBase = String.fromEnvironment(
  'MOCK_API_BASE',
  defaultValue: 'http://127.0.0.1:8090',
);
const String kAppVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: '2.0.0',
);
const String kBuildNumber = String.fromEnvironment(
  'BUILD_NUMBER',
  defaultValue: '200',
);
const String kCaliperApiKey = String.fromEnvironment(
  'CALIPER_API_KEY',
  defaultValue: '',
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (kCaliperEnabled) {
    final mockHost = Uri.tryParse(kMockApiBase)?.host ?? '127.0.0.1';
    await CaliperFlutter.init(
      CaliperFlutterConfig(
        endpointUrl: kCaliperEndpoint,
        apiKey: kCaliperApiKey.isEmpty ? null : kCaliperApiKey,
        appId: 'dev.caliper.flutter',
        env: 'prod',
        appVersion: kAppVersion,
        buildNumber: kBuildNumber,
        apiAllowlist: <Pattern>[mockHost],
        tracePropagationTargets: <Pattern>[mockHost],
      ),
    );
  }

  runApp(const CaliperFlutterSampleApp());
}

class CaliperFlutterSampleApp extends StatelessWidget {
  const CaliperFlutterSampleApp({
    super.key,
    this.navigatorObserver,
    this.mockApiBase = kMockApiBase,
  });

  final NavigatorObserver? navigatorObserver;
  final String mockApiBase;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Caliper Flutter Sample',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF165DFF)),
        useMaterial3: true,
      ),
      navigatorObservers: <NavigatorObserver>[
        navigatorObserver ?? CaliperNavigatorObserver(),
      ],
      initialRoute: '/home',
      routes: <String, WidgetBuilder>{
        '/home': (_) => HomeShellScreen(mockApiBase: mockApiBase),
        '/flutter_catalog': (_) => const CatalogScreen(),
        '/flutter_checkout': (_) => CheckoutScreen(mockApiBase: mockApiBase),
        '/flutter_chaos_lab': (_) => ChaosLabScreen(mockApiBase: mockApiBase),
      },
    );
  }
}

class HomeShellScreen extends StatelessWidget {
  const HomeShellScreen({
    super.key,
    required this.mockApiBase,
  });

  final String mockApiBase;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Caliper Flutter APM Sample'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'SDK Status: ${kCaliperEnabled ? "ENABLED" : "OFF (Baseline)"}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  const Text('Collector: $kCaliperEndpoint'),
                  Text('Mock API: $mockApiBase'),
                  const Text('Release: v$kAppVersion ($kBuildNumber)'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          const _NavTile(
            title: 'Catalog Feed (UI vs Raster Fluency)',
            subtitle: 'Scrollable list with UI-thread & Raster blur toggles',
            route: '/flutter_catalog',
            icon: Icons.view_list_outlined,
          ),
          const _NavTile(
            title: 'Checkout Flow (Multi-Stage Journey + W3C Trace)',
            subtitle: 'Measures validate_cart -> payment_rpc -> render_receipt',
            route: '/flutter_checkout',
            icon: Icons.shopping_cart_checkout_outlined,
          ),
          const _NavTile(
            title: 'Flutter Chaos Lab (1-Tap Fault Injection)',
            subtitle: 'Dart AOT crash, UI stall, Raster blur storm, HTTP 502',
            route: '/flutter_chaos_lab',
            icon: Icons.science_outlined,
          ),
        ],
      ),
    );
  }
}

class _NavTile extends StatelessWidget {
  const _NavTile({
    required this.title,
    required this.subtitle,
    required this.route,
    required this.icon,
  });

  final String title;
  final String subtitle;
  final String route;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: () {
          CaliperFlutter.addBreadcrumb('ui.tap', 'navigate:$route');
          unawaited(Navigator.of(context).pushNamed(route));
        },
      ),
    );
  }
}
