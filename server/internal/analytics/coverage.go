package analytics

import (
	"context"
	"fmt"
	"math"
	"strings"
	"time"

	"github.com/caliper-apm/caliper/server/internal/contract"
	"github.com/caliper-apm/caliper/server/internal/storage"
)

const (
	fatalRate       = "fatal_install_rate_pct"
	hangRate        = "hang_install_rate_pct"
	anrRate         = "anr_install_rate_pct"
	fullDisplay     = "screen_ttfd_p90_ms"
	displayCoverage = "screen_ttfd_coverage_pct"
)

var releaseSignals = map[string]string{
	"startup_cold_p50_ms": "startup", "startup_cold_p90_ms": "startup",
	"startup_cold_p95_ms": "startup", "startup_cold_p99_ms": "startup",
	"fluency_jank_rate_pct": "fluency", "resource_cpu_avg_pct": "resources",
	"resource_memory_peak_p90_mib": "resources", "network_api_success_rate_pct": "network",
	"network_api_p90_ms": "network", fatalRate: "all", anrRate: "all", hangRate: "all",
	fullDisplay: "ttfd", displayCoverage: "ttfd",
}

func (req ReleaseGateRequest) Validate() error {
	for _, date := range []string{req.StartDayUTC, req.EndDayUTC} {
		if date != "" {
			if _, err := time.Parse("2006-01-02", date); err != nil {
				return fmt.Errorf("invalid UTC day")
			}
		}
	}
	if req.EndDayUTC != "" && req.StartDayUTC > req.EndDayUTC {
		return fmt.Errorf("reversed day range")
	}
	if req.Scene != strings.TrimSpace(req.Scene) || len(req.Scene) > 128 {
		return fmt.Errorf("invalid scene")
	}
	if strings.TrimSpace(req.BaselineVersion) == "" || strings.TrimSpace(req.CandidateVersion) == "" || req.BaselineVersion == req.CandidateVersion || req.MinSamples < 0 || req.MaxRegressedMetrics < 0 {
		return fmt.Errorf("distinct versions and non-negative limits required")
	}
	if req.Adapter != "" && req.Adapter != "native" && req.Adapter != "react-native" && req.Adapter != "flutter" {
		return fmt.Errorf("invalid adapter")
	}
	if len(req.RequiredMetrics) > len(releaseSignals) || len(req.CriticalScenes) > 12 || (req.Scene != "" && len(req.CriticalScenes) > 0) {
		return fmt.Errorf("specify a single scene or up to 12 critical scenes")
	}
	seen := map[string]bool{}
	for _, name := range req.RequiredMetrics {
		if releaseSignals[name] == "" || seen[name] {
			return fmt.Errorf("unknown or repeated required metric %q", name)
		}
		seen[name] = true
	}
	for _, name := range req.CriticalScenes {
		if name == "" || name != strings.TrimSpace(name) || len(name) > 128 || seen["scene:"+name] {
			return fmt.Errorf("empty, long or repeated critical scene")
		}
		seen["scene:"+name] = true
	}
	return nil
}

func incompatible(a, b storage.Cohort, strict bool) string {
	if a.Installs == 0 || b.Installs == 0 {
		if strict {
			return "missing_install_evidence"
		}
		return ""
	}
	switch {
	case a.Mixed || b.Mixed || a.AppID != b.AppID:
		return "mixed_build_app_or_policy"
	case a.Contract != b.Contract:
		return "incompatible_contract"
	case a.Policy != b.Policy || a.Rate != b.Rate:
		return contract.MissingIncompatiblePolicy
	case strict && (a.Contract < 1 || a.Policy == "" || a.Rate <= 0 || a.Build == "" || b.Build == ""):
		return "missing_sampling_or_build_metadata"
	}
	return ""
}

// Suppress statistical claims when the cohorts behind the deltas are incompatible.
func gateMetric(m contract.MetricComparison, reason string) contract.MetricComparison {
	return contract.MetricComparison{MetricID: m.MetricID, Unit: m.Unit, Direction: m.Direction,
		BaselineValue: m.BaselineValue, CandidateValue: m.CandidateValue, BaselineN: m.BaselineN, CandidateN: m.CandidateN,
		Status: "gated", GateReason: reason}
}

func observedRate(id, direction string, k1, n1, k2, n2, min int64, threshold float64) contract.MetricComparison {
	value := func(k, n int64) *float64 {
		if n < min || n == 0 {
			return nil
		}
		pct := 100 * float64(k) / float64(n)
		return &pct
	}
	m := contract.CompareValues(id, "%", direction, value(k1, n1), n1, missingIfZero(n1), value(k2, n2), n2, missingIfZero(n2), min, threshold)
	if m.Status != "gated" {
		m = enrichWithProportionStats(m, k1, n1, k2, n2, DefaultSignificanceAlpha)
	}
	return m
}

func (e *Engine) displayAggregate(ctx context.Context, f storage.QueryFilter) (storage.ScreenLoadAggregate, error) {
	rows, err := e.store.QueryScreenLoads(ctx, f)
	var total storage.ScreenLoadAggregate
	for _, s := range rows {
		total.TTFDHist.Add(s.TTFDHist)
		contract.MergeDDSketch(&total.TTFDSketch, s.TTFDSketch)
		total.TotalCount += s.TotalCount
		total.TTFDCount += s.TTFDCount
	}
	return total, err
}

func (e *Engine) addGateMetrics(ctx context.Context, metrics []contract.MetricComparison, base, cand storage.QueryFilter, a, b storage.Cohort, min int64) ([]contract.MetricComparison, error) {
	// These rates describe observed installs only, not all downloads or active users.
	for _, s := range []struct{ id, key string }{{fatalRate, "fatal"}, {anrRate, "anr"}, {hangRate, "hang"}} {
		metrics = append(metrics, observedRate(s.id, "lower_is_better", a.Distinct[s.key], a.Installs, b.Distinct[s.key], b.Installs, min, 0.5))
	}
	l, err := e.displayAggregate(ctx, base)
	if err != nil {
		return nil, err
	}
	r, err := e.displayAggregate(ctx, cand)
	if err != nil {
		return nil, err
	}
	x := contract.QuantileDurationSketch(l.TTFDSketch, l.TTFDHist, 0.9, min)
	y := contract.QuantileDurationSketch(r.TTFDSketch, r.TTFDHist, 0.9, min)
	latency := contract.CompareValues(fullDisplay, "ms", "lower_is_better", x.Value, x.SampleSize, x.MissingReason, y.Value, y.SampleSize, y.MissingReason, min, 100)
	if latency.Status != "gated" {
		latency = enrichWithSketchOrHistogramStats(latency, l.TTFDSketch, r.TTFDSketch, l.TTFDHist, r.TTFDHist, x, y, DefaultSignificanceAlpha)
	}
	// All attempts, including timeouts and aborts, belong to this denominator.
	coverage := observedRate(displayCoverage, "higher_is_better", l.TTFDCount, l.TotalCount, r.TTFDCount, r.TotalCount, min, 5)
	return append(metrics, latency, coverage), nil
}

func checkEvidence(m contract.MetricComparison, a, b storage.Cohort, min int64, strict bool) contract.MetricComparison {
	if reason := incompatible(a, b, strict); reason != "" {
		return gateMetric(m, reason)
	}
	if !strict || m.Status == "gated" {
		return m
	}
	signal := releaseSignals[m.MetricID]
	if m.MetricID == "scene_fluency_jank_rate_pct" {
		signal = "fluency"
	}
	if m.MetricID == "scene_memory_peak_p90_mib" {
		signal = "resources"
	}
	if m.MetricID == displayCoverage {
		if a.Observations["ttfd"]+a.Observations["incomplete_screen"] != m.BaselineN || b.Observations["ttfd"]+b.Observations["incomplete_screen"] != m.CandidateN {
			return gateMetric(m, "incomplete_install_evidence")
		}
		// Missing display timings alone cannot prove a user-visible slowdown.
		if a.Observations["ttfd"] == 0 || b.Observations["ttfd"] == 0 {
			return gateMetric(m, "missing_ttfd")
		}
	}
	if a.Distinct[signal] < min || b.Distinct[signal] < min {
		return gateMetric(m, "insufficient_distinct_installs")
	}
	// The coverage denominator above includes incomplete attempts. Only the
	// latency metric uses the number of successful timings as its denominator.
	if signal != "all" && m.MetricID != displayCoverage && (a.Observations[signal] != m.BaselineN || b.Observations[signal] != m.CandidateN) {
		return gateMetric(m, "incomplete_install_evidence")
	}
	return m
}

// A model is counted once per observed install, never once per uploaded event.
// Refuse to calculate a distance with missing or conflicting model assignments.
func modelDistance(a, b storage.Cohorts) *float64 {
	var n, m int64
	names := map[string]bool{}
	for k, v := range a.Models {
		n += v
		names[k] = true
	}
	for k, v := range b.Models {
		m += v
		names[k] = true
	}
	if n == 0 || m == 0 || n != a.Total.Installs || m != b.Total.Installs {
		return nil
	}
	var distance float64
	for k := range names {
		distance += math.Abs(float64(a.Models[k])/float64(n) - float64(b.Models[k])/float64(m))
	}
	distance *= 50 // total variation distance in percentage points
	return &distance
}

func sameMemoryKind(groups ...[]storage.ResourceAggregate) bool {
	kinds := map[string]bool{}
	for _, rows := range groups {
		for _, r := range rows {
			if r.ResourceWindows > 0 {
				kinds[r.MemoryKind] = true
			}
		}
	}
	return len(kinds) < 2
}
