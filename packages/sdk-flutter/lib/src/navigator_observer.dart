import 'package:flutter/widgets.dart';

import 'caliper_flutter_agent.dart';

/// Drop-in Flutter `NavigatorObserver` synchronizing Flutter route transitions
/// with Caliper's active scene, navigation breadcrumbs, and fluency/network
/// window boundaries (compatible with `MaterialApp`, `CupertinoApp`, and `GoRouter`).
class CaliperNavigatorObserver extends NavigatorObserver {
  CaliperNavigatorObserver({
    this.routeNameExtractor,
    this.onSceneChanged,
  });

  /// Optional custom extractor turning a `Route` into a clean, low-cardinality
  /// scene name (defaults to `route.settings.name` -> sanitized route type).
  final String? Function(Route<dynamic> route)? routeNameExtractor;

  /// Optional test hook overriding `CaliperFlutter.setScene`.
  final void Function(String scene)? onSceneChanged;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    _activateRoute(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    if (previousRoute != null) {
      _activateRoute(previousRoute);
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (newRoute != null) {
      _activateRoute(newRoute);
    }
  }

  void _activateRoute(Route<dynamic> route) {
    try {
      final raw = routeNameExtractor?.call(route) ?? route.settings.name;
      final normalized = _normalizeScene(raw);
      if (normalized == null) return;
      if (onSceneChanged != null) {
        onSceneChanged!(normalized);
      } else {
        CaliperFlutter.setScene(normalized);
      }
    } catch (_) {
      // Fail-closed: never interfere with app navigation.
    }
  }

  static String? _normalizeScene(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed == '/') return 'home';
    final clean = trimmed.startsWith('/') ? trimmed.substring(1) : trimmed;
    final sanitized = clean.replaceAll(RegExp(r'[^a-zA-Z0-9_./-]'), '_');
    return sanitized.length <= 64 ? sanitized : sanitized.substring(0, 64);
  }
}
