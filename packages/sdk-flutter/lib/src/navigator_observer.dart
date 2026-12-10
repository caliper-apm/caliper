import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'caliper_flutter_agent.dart';
import 'session_context.dart';

/// Drop-in Flutter `NavigatorObserver` synchronizing Flutter route transitions
/// with Caliper's active scene, navigation breadcrumbs, `screen_load` TTID/TTFD
/// tracking, and fluency/network window boundaries (compatible with `MaterialApp`,
/// `CupertinoApp`, and `GoRouter`).
class CaliperNavigatorObserver extends NavigatorObserver {
  CaliperNavigatorObserver({
    this.routeNameExtractor,
    this.onSceneChanged,
    this.trackScreenLoads = true,
    this.waitForFullDisplayPredicate,
    this.screenLoadTimeoutMs = CaliperSessionContext.screenLoadTimeoutMs,
    this.onScreenLoadStart,
    this.schedulePostFrame,
  });

  /// Optional custom extractor turning a `Route` into a clean, low-cardinality
  /// scene name (defaults to `route.settings.name`).
  final String? Function(Route<dynamic> route)? routeNameExtractor;

  /// Optional test hook overriding `CaliperFlutter.setScene`.
  final void Function(String scene)? onSceneChanged;

  /// Enables automatic `screen_load` TTID tracking via `SchedulerBinding.addPostFrameCallback`
  /// on `didPush` and `didReplace` (default: `true`).
  final bool trackScreenLoads;

  /// Optional predicate selecting screens that will call `CaliperFlutter.reportFullyDrawn()`
  /// after initial display. Screens returning `false` emit TTID immediately on first frame.
  final bool Function(String screenName)? waitForFullDisplayPredicate;

  /// Timeout in ms before an unfinished screen load emits `result: "timeout"` (default: 30000).
  final int screenLoadTimeoutMs;

  /// Optional test hook overriding `CaliperFlutter.startScreenLoad`.
  final CaliperScreenLoadHandle? Function(
    String screenName, {
    required bool waitForFullDisplay,
    required int timeoutMs,
  })? onScreenLoadStart;

  /// Optional test hook overriding `SchedulerBinding.instance.addPostFrameCallback`.
  final void Function(void Function() callback)? schedulePostFrame;

  final Map<Route<dynamic>, CaliperScreenLoadHandle> _activeLoads =
      <Route<dynamic>, CaliperScreenLoadHandle>{};

  /// Returns the currently tracked in-flight screen load for [route], if any.
  CaliperScreenLoadHandle? activeScreenLoadFor(Route<dynamic> route) {
    final handle = _activeLoads[route];
    return (handle != null && !handle.isFinished) ? handle : null;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    if (previousRoute != null) {
      _abortRouteLoad(previousRoute);
    }
    final normalized = _activateRoute(route);
    if (normalized != null) {
      _startScreenLoad(route, normalized);
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    _abortRouteLoad(route);
    if (previousRoute != null) {
      _activateRoute(previousRoute);
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (oldRoute != null) {
      _abortRouteLoad(oldRoute);
    }
    if (newRoute != null) {
      final normalized = _activateRoute(newRoute);
      if (normalized != null) {
        _startScreenLoad(newRoute, normalized);
      }
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    _abortRouteLoad(route);
  }

  String? _activateRoute(Route<dynamic> route) {
    try {
      final raw = routeNameExtractor?.call(route) ?? route.settings.name;
      final normalized = _normalizeScene(raw);
      if (normalized == null) return null;
      if (onSceneChanged != null) {
        onSceneChanged!(normalized);
      } else {
        CaliperFlutter.setScene(normalized);
      }
      return normalized;
    } catch (_) {
      // Fail-closed: never interfere with app navigation.
      return null;
    }
  }

  void _startScreenLoad(Route<dynamic> route, String screenName) {
    if (!trackScreenLoads) return;
    try {
      final waitForFullDisplay =
          waitForFullDisplayPredicate?.call(screenName) ?? false;
      final CaliperScreenLoadHandle? handle;
      if (onScreenLoadStart != null) {
        handle = onScreenLoadStart!(
          screenName,
          waitForFullDisplay: waitForFullDisplay,
          timeoutMs: screenLoadTimeoutMs,
        );
      } else if (CaliperFlutter.isInitialized) {
        handle = CaliperFlutter.startScreenLoad(
          screenName,
          scene: screenName,
          waitForFullDisplay: waitForFullDisplay,
          timeoutMs: screenLoadTimeoutMs,
        );
      } else {
        handle = null;
      }
      if (handle == null) return;
      final activeHandle = handle;
      _activeLoads[route] = activeHandle;

      void onFirstFrame() {
        try {
          if (!identical(_activeLoads[route], activeHandle)) return;
          if (!activeHandle.isFinished) {
            activeHandle.markInitialDisplay();
          }
          if (activeHandle.isFinished &&
              identical(_activeLoads[route], activeHandle)) {
            _activeLoads.remove(route);
          }
        } catch (_) {
          // Fail-closed
        }
      }

      if (schedulePostFrame != null) {
        schedulePostFrame!(onFirstFrame);
      } else {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          onFirstFrame();
        });
      }
    } catch (_) {
      // Fail-closed: never interfere with app navigation or frame scheduling.
    }
  }

  void _abortRouteLoad(Route<dynamic> route) {
    try {
      final handle = _activeLoads.remove(route);
      if (handle != null && !handle.isFinished) {
        handle.abort();
      }
    } catch (_) {
      // Fail-closed
    }
  }

  static String? _normalizeScene(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed == '/') return 'home';
    final clean = trimmed.startsWith('/') ? trimmed.substring(1) : trimmed;
    final sanitized = clean.replaceAll(RegExp(r'[^a-zA-Z0-9_./-]'), '_');
    return CaliperSessionContext.truncateUtf8(
      sanitized,
      CaliperSessionContext.screenNameMaxBytes,
    );
  }
}
