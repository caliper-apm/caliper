import 'package:caliper_flutter/caliper_flutter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CaliperFluencyTracker', () {
    test(
        'uses max(build, raster) to avoid pipelined totalSpan false-positive jank',
        () {
      var now = 1000;
      final tracker = CaliperFluencyTracker(
        nowMs: () => now,
        refreshRateHzProvider: () =>
            120.0, // budget = 8.33ms, jank > 12.5ms, severe > 25ms
      );

      // Healthy pipelined 120Hz frame: UI=6ms, Raster=7ms, totalSpan=16ms -> NOT jank!
      tracker.recordSample(const FlutterFrameSample(
        buildMs: 6.0,
        rasterMs: 7.0,
        totalSpanMs: 16.0,
      ));
      // UI-bound jank frame: build=15ms (> 12.5ms) -> jank, not severe.
      tracker.recordSample(const FlutterFrameSample(
        buildMs: 15.0,
        rasterMs: 4.0,
        totalSpanMs: 19.0,
      ));
      // Raster-bound severe jank (e.g. shader/blur): raster=38ms (> 25ms) -> jank + severe.
      tracker.recordSample(const FlutterFrameSample(
        buildMs: 5.0,
        rasterMs: 38.0,
        totalSpanMs: 43.0,
      ));

      now += 30000;
      final payload = tracker.takeWindowPayload();
      expect(payload, isNotNull);
      expect(payload!['algorithm'], 'flutter_frame_timings');
      expect(payload['window_duration_ms'], 30000);
      expect(payload['frame_count'], 3);
      expect(payload['jank_frame_count'], 2);
      expect(payload['severe_jank_frame_count'], 1);
      expect(payload['ui_jank_frame_count'], 1);
      expect(payload['raster_jank_frame_count'], 1);
      expect(payload['refresh_rate_hz'], 120.0);

      final buckets = payload['frame_duration_buckets'] as List<int>;
      expect(buckets.length, 19);
      expect(buckets.reduce((a, b) => a + b), 3);
    });

    test('preserves zero-frame windows truthfully per Zero-Lie contract', () {
      var now = 5000;
      final tracker = CaliperFluencyTracker(
        nowMs: () => now,
        refreshRateHzProvider: () => 60.0,
      );

      now += 15000;
      final payload = tracker.takeWindowPayload();
      expect(payload, isNotNull);
      expect(payload!['frame_count'], 0);
      expect(payload['jank_frame_count'], 0);
      expect(payload['algorithm'], 'flutter_frame_timings');
    });
  });
}
