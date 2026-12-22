import 'dart:convert';
import 'dart:io';

import 'package:caliper_flutter/caliper_flutter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The pub archive needs its own copy. In a checkout, pin it to sdk-core.
  final rawJson =
      File('test/fixtures/contract-vectors.json').readAsStringSync();
  final shared = File('../sdk-core/fixtures/contract-vectors.json');
  if (shared.existsSync()) {
    test('packaged contract vectors match sdk-core', () {
      expect(rawJson, shared.readAsStringSync(),
          reason: 'Refresh test/fixtures/contract-vectors.json from sdk-core');
    });
  }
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
        expect(
            CaliperContract.samplingBucketPPM(seed, policyId), expectedBucket);

        for (final entry in v.entries) {
          if (entry.key.startsWith('admitted_at_') &&
              entry.key.endsWith('_ppm')) {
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
        final counts =
            (c['counts'] as List<dynamic>).map((e) => e as int).toList();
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

    group('session_context golden vectors (v1.12 M2)', () {
      final sc = vectors['session_context'] as Map<String, dynamic>;

      test('breadcrumb normalization vectors', () {
        final cases = sc['breadcrumb_normalization_cases'] as List<dynamic>;
        expect(cases, isNotEmpty);
        for (final item in cases) {
          final c = item as Map<String, dynamic>;
          final input = c['input'] as Map<String, dynamic>;
          final expected = c['expected'] as Map<String, dynamic>;
          final got = CaliperSessionContext.normalizeBreadcrumb(
            timestampMs: input['timestamp_ms'] as int,
            category: input['category'],
            message: input['message'],
          );
          expect(got.timestampMs, expected['timestamp_ms'] as int);
          expect(got.category, expected['category'] as String);
          expect(got.message, expected['message'] as String);
          expect(
            CaliperSessionContext.utf8ByteLength(got.category),
            c['expected_category_len'] as int,
          );
          expect(
            CaliperSessionContext.utf8ByteLength(got.message),
            c['expected_message_len'] as int,
          );
        }
      });

      test('breadcrumb capacity ring buffer (200, oldest dropped first)', () {
        final cap = sc['breadcrumb_capacity'] as Map<String, dynamic>;
        final capacity = cap['capacity'] as int;
        final appends = cap['appends'] as int;
        expect(CaliperSessionContext.breadcrumbCapacity, capacity);
        final ring = CaliperBreadcrumbRing(capacity: capacity);
        for (var i = 1; i <= appends; i += 1) {
          ring.add(timestampMs: i, category: 'log', message: 'm$i');
        }
        final snap = ring.snapshot();
        expect(snap.length, cap['expected_kept'] as int);
        expect(
            snap.first.timestampMs, cap['expected_first_timestamp_ms'] as int);
        expect(snap.last.timestampMs, appends);
      });

      test('all 8 breadcrumb attach budget cases (exact Go JSON bytes)', () {
        final budget = sc['breadcrumb_attach_budget_bytes'] as int;
        expect(CaliperSessionContext.breadcrumbAttachBudgetBytes, budget);
        final cases = sc['breadcrumb_attach_cases'] as List<dynamic>;
        expect(cases.length, 8);
        const baseTs = 1763540000000;

        for (final item in cases) {
          final c = item as Map<String, dynamic>;
          final name = c['name'] as String;
          final count = c['count'] as int;
          final category = c['category'] as String;
          final unit = c['message_repeat_unit'] as String;
          final repeat = c['message_repeat_count'] as int;
          final msg = unit * repeat;

          final crumbs = <CaliperBreadcrumb>[
            for (var i = 1; i <= count; i += 1)
              CaliperSessionContext.normalizeBreadcrumb(
                timestampMs: baseTs + i,
                category: category,
                message: msg,
              ),
          ];

          final sel = CaliperSessionContext.selectBreadcrumbsForAttach(
            crumbs,
            budgetBytes: budget,
          );
          expect(sel.breadcrumbs.length, c['expected_kept'] as int,
              reason: name);
          expect(sel.jsonBytes, c['expected_json_bytes'] as int, reason: name);
          expect(
            CaliperSessionContext.goJsonBreadcrumbArrayBytes(sel.breadcrumbs),
            c['expected_json_bytes'] as int,
            reason: '$name recomputed bytes',
          );
          expect(
            sel.breadcrumbs.first.timestampMs,
            c['expected_first_timestamp_ms'] as int,
            reason: '$name first timestamp',
          );
          expect(sel.breadcrumbs.last.timestampMs, baseTs + count,
              reason: name);
        }
      });

      test('span attribute sanitization vectors', () {
        final cases = sc['span_attribute_sanitize_cases'] as List<dynamic>;
        expect(cases, isNotEmpty);
        final keyRe = RegExp(r'^[a-z0-9_.]{1,32}$');
        for (final item in cases) {
          final c = item as Map<String, dynamic>;
          final name = c['name'] as String;
          final input =
              Map<String, Object?>.from(c['input'] as Map<String, dynamic>);
          final expected = Map<String, String>.from(
            (c['expected'] as Map<String, dynamic>).map(
              (k, v) => MapEntry<String, String>(k, v as String),
            ),
          );
          final got = CaliperSessionContext.sanitizeSpanAttributes(input);
          expect(got, expected, reason: name);
          for (final entry in got.entries) {
            expect(keyRe.hasMatch(entry.key), isTrue,
                reason: '$name:${entry.key}');
            expect(
              CaliperSessionContext.utf8ByteLength(entry.value),
              lessThanOrEqualTo(128),
              reason: '$name:${entry.key}',
            );
          }
        }
      });

      test('launch_type classification vectors', () {
        final cases = sc['launch_type_cases'] as List<dynamic>;
        expect(cases.length, 4);
        for (final item in cases) {
          final c = item as Map<String, dynamic>;
          final got = CaliperSessionContext.classifyLaunchType(
            firstForegroundInProcess: c['first_foreground_in_process'] as bool,
            uiRetained: c['ui_retained'] as bool,
          );
          expect(got.launchType, c['expected'] as String);
          expect(got.coldStart, c['expected_cold_start'] as bool);
        }
      });
    });
  });
}
