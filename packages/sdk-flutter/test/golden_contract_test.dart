import 'dart:convert';
import 'dart:io';

import 'package:caliper_flutter/caliper_flutter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final candidatePaths = <String>[
    '../sdk-core/fixtures/contract-vectors.json',
    'packages/sdk-core/fixtures/contract-vectors.json',
  ];
  final fixtureFile = candidatePaths.map(File.new).firstWhere(
        (f) => f.existsSync(),
        orElse: () => File(candidatePaths.first),
      );
  final rawJson = fixtureFile.readAsStringSync();
  final vectors = jsonDecode(rawJson) as Map<String, dynamic>;

  group('Golden Contract Parity (contract-vectors.json)', () {
    test('deterministic FNV-1a 32-bit sampling vectors', () {
      final list = vectors['deterministic_sampling_fnv1a32'] as List<dynamic>;
      expect(list, isNotEmpty);

      for (final item in list) {
        final v = item as Map<String, dynamic>;
        final seed = v['install_seed'] as String;
        final policyId = v['policy_id'] as String;
        final expectedHash = v['expected_hash_u32'] as int;
        final expectedBucket = v['expected_bucket_ppm'] as int;

        expect(CaliperContract.fnv1a32('$seed|$policyId'), expectedHash);
        expect(CaliperContract.samplingBucketPPM(seed, policyId), expectedBucket);

        for (final entry in v.entries) {
          if (entry.key.startsWith('admitted_at_') && entry.key.endsWith('_ppm')) {
            final rateStr = entry.key
                .replaceFirst('admitted_at_', '')
                .replaceFirst('_ppm', '');
            final rate = int.parse(rateStr);
            expect(
              CaliperContract.isAdmitted(seed, policyId, rate),
              entry.value as bool,
              reason: 'seed=$seed policy=$policyId rate=$rate',
            );
          }
        }
      }
    });

    test('19-bucket duration histogram bounds and quantiles', () {
      final bounds = (vectors['duration_histogram_bounds_ms'] as List<dynamic>)
          .map((e) => (e as num).toDouble())
          .toList();
      expect(CaliperContract.durationBoundsMs, bounds);

      final cases = vectors['histogram_quantile_cases'] as List<dynamic>;
      for (final item in cases) {
        final c = item as Map<String, dynamic>;
        final counts = (c['counts'] as List<dynamic>).map((e) => e as int).toList();
        final p50 = CaliperContract.computeHistogramQuantile(counts, 0.50);
        final p90 = CaliperContract.computeHistogramQuantile(counts, 0.90);

        expect(p50.sampleSize, c['expected_sample_size'] as int);
        expect(p90.sampleSize, c['expected_sample_size'] as int);

        final expP50 = c['expected_p50_interval_ms'] as List<dynamic>?;
        if (expP50 == null) {
          expect(p50.lowerMs, isNull);
          expect(p50.upperMs, isNull);
          expect(p50.missingReason, c['expected_missing_reason']);
        } else {
          expect(p50.lowerMs, (expP50[0] as num).toDouble());
          expect(p50.upperMs, (expP50[1] as num).toDouble());
          expect(p50.missingReason, isNull);
        }

        final expP90 = c['expected_p90_interval_ms'] as List<dynamic>?;
        if (expP90 == null) {
          expect(p90.lowerMs, isNull);
          expect(p90.upperMs, isNull);
          expect(
            p90.missingReason,
            c['expected_p90_missing_reason'] ?? c['expected_missing_reason'],
          );
        } else {
          expect(p90.lowerMs, (expP90[0] as num).toDouble());
          expect(p90.upperMs, (expP90[1] as num).toDouble());
        }
      }
    });

    test('fluency zero-frame unknown invariant', () {
      final cases = vectors['fluency_window_cases'] as List<dynamic>;
      for (final item in cases) {
        final c = item as Map<String, dynamic>;
        final res = FluencyWindowAccumulator.classifyCounts(
          c['frame_count'] as int,
          c['jank_frame_count'] as int,
        );
        expect(res.severity, c['expected_severity']);
        final expRatio = c['expected_jank_ratio'] as num?;
        if (expRatio == null) {
          expect(res.jankRatio, isNull);
        } else {
          expect(res.jankRatio, closeTo(expRatio.toDouble(), 1e-9));
        }
      }
    });

    test('sliding 24h quota vectors', () {
      final cases = vectors['sliding_quota_24h_cases'] as List<dynamic>;
      for (final item in cases) {
        final c = item as Map<String, dynamic>;
        final quota = SlidingQuota(
          windowMs: c['window_ms'] as int,
          cap: c['cap'] as int,
        );
        final timestamps = (c['timestamps_ms'] as List<dynamic>).cast<int>();
        final expected = (c['expected_admitted'] as List<dynamic>).cast<bool>();
        final actual = timestamps.map(quota.tryConsume).toList();
        expect(actual, expected);
      }
    });

    test('startup stage conservation invariant', () {
      expect(
        CaliperContract.validateStartupStages(
          totalMs: 600,
          nativeInitMs: 120,
          runtimeInitMs: 280,
          firstFrameMs: 200,
        ),
        isTrue,
      );
      expect(
        CaliperContract.validateStartupStages(
          totalMs: 500,
          nativeInitMs: 200,
          runtimeInitMs: 250,
          firstFrameMs: 100,
        ),
        isFalse,
      );
    });
  });
}
