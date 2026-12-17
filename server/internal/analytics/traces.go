package analytics

import (
	"context"

	"github.com/caliper-apm/caliper/server/internal/contract"
	"github.com/caliper-apm/caliper/server/internal/storage"
)

// JourneyStageReport summarizes one ordered stage inside a custom business journey trace.
type JourneyStageReport struct {
	Name        string                  `json:"name"`
	SampleCount int64                   `json:"sample_count"`
	P50MS       contract.QuantileResult `json:"p50_ms"`
	P90MS       contract.QuantileResult `json:"p90_ms"`
	P95MS       contract.QuantileResult `json:"p95_ms"`
}

// CustomJourneyReport exposes Zero-Lie duration quantiles, success rates, and child stage waterfalls
// for custom business transactions (e.g. article_open_to_readable, feed_refresh_pipeline).
type CustomJourneyReport struct {
	SuccessBuckets  []HistogramBucket       `json:"success_duration_buckets,omitempty"`
	JourneyName     string                  `json:"journey_name"`
	TotalCount      int64                   `json:"total_count"`
	SuccessCount    int64                   `json:"success_count"`
	FailureCount    int64                   `json:"failure_count"`
	TimeoutCount    int64                   `json:"timeout_count"`
	CancelledCount  int64                   `json:"cancelled_count"`
	SuccessRatePct  *float64                `json:"success_rate_pct"`
	MissingReason   string                  `json:"missing_reason,omitempty"`
	DurationP50     contract.QuantileResult `json:"duration_p50_ms"`
	DurationP90     contract.QuantileResult `json:"duration_p90_ms"`
	DurationP95     contract.QuantileResult `json:"duration_p95_ms"`
	DurationP99     contract.QuantileResult `json:"duration_p99_ms"`
	DurationBuckets []HistogramBucket       `json:"duration_buckets,omitempty"`
	Stages          []JourneyStageReport    `json:"stages,omitempty"`
	ErrorCodes      map[string]int64        `json:"error_codes,omitempty"`
}

// CustomJourneys computes Zero-Lie aggregates for all custom_scene business journeys in scope.
func (e *Engine) CustomJourneys(ctx context.Context, f storage.QueryFilter) ([]CustomJourneyReport, error) {
	aggs, err := e.store.QueryCustomScenes(ctx, f)
	if err != nil {
		return nil, err
	}
	out := make([]CustomJourneyReport, 0, len(aggs))
	for _, a := range aggs {
		rep := CustomJourneyReport{
			SuccessBuckets:  DurationBucketsSlice(a.SuccessHist),
			JourneyName:     a.JourneyName,
			TotalCount:      a.TotalCount,
			SuccessCount:    a.SuccessCount,
			FailureCount:    a.FailureCount,
			TimeoutCount:    a.TimeoutCount,
			CancelledCount:  a.CancelledCount,
			DurationP50:     contract.QuantileDurationSketch(a.DurationSketch, a.DurationHist, 0.50, contract.DefaultDisplayMinSamples),
			DurationP90:     contract.QuantileDurationSketch(a.DurationSketch, a.DurationHist, 0.90, contract.DefaultDisplayMinSamples),
			DurationP95:     contract.QuantileDurationSketch(a.DurationSketch, a.DurationHist, 0.95, contract.DefaultDisplayMinSamples),
			DurationP99:     contract.QuantileDurationSketch(a.DurationSketch, a.DurationHist, 0.99, contract.DefaultDisplayMinSamples),
			DurationBuckets: DurationBucketsSlice(a.DurationHist),
			ErrorCodes:      a.ErrorCodes,
		}
		if a.MissingSuccessHist || a.DurationHist.Total() == 0 {
			rep.SuccessBuckets = nil
		}
		if a.TotalCount == 0 {
			rep.MissingReason = contract.MissingNoObservations
		} else if a.TotalCount < contract.DefaultDisplayMinSamples {
			rep.MissingReason = contract.MissingInsufficientSamples
		} else {
			sr := (float64(a.SuccessCount) / float64(a.TotalCount)) * 100.0
			rep.SuccessRatePct = &sr
		}
		for _, stName := range a.StageOrder {
			h := a.StageHists[stName]
			var sk *contract.DDSketch
			if a.StageSketches != nil {
				sk = a.StageSketches[stName]
			}
			n := h.Total()
			if sk != nil && sk.Total() > n {
				n = sk.Total()
			}
			rep.Stages = append(rep.Stages, JourneyStageReport{
				Name:        stName,
				SampleCount: n,
				P50MS:       contract.QuantileDurationSketch(sk, h, 0.50, contract.DefaultDisplayMinSamples),
				P90MS:       contract.QuantileDurationSketch(sk, h, 0.90, contract.DefaultDisplayMinSamples),
				P95MS:       contract.QuantileDurationSketch(sk, h, 0.95, contract.DefaultDisplayMinSamples),
			})
		}
		out = append(out, rep)
	}
	return out, nil
}

// ScreenLoadReport exposes Zero-Lie TTID and optional TTFD distributions per screen.
// TTID is computed strictly from successful loads; TTFD is never imputed when omitted.
type ScreenLoadReport struct {
	ScreenName      string                  `json:"screen_name"`
	TotalCount      int64                   `json:"total_count"`
	SuccessCount    int64                   `json:"success_count"`
	AbortedCount    int64                   `json:"aborted_count"`
	TimeoutCount    int64                   `json:"timeout_count"`
	SuccessRatePct  *float64                `json:"success_rate_pct"`
	MissingReason   string                  `json:"missing_reason,omitempty"`
	TTIDP50         contract.QuantileResult `json:"ttid_p50_ms"`
	TTIDP90         contract.QuantileResult `json:"ttid_p90_ms"`
	TTIDP95         contract.QuantileResult `json:"ttid_p95_ms"`
	TTIDP99         contract.QuantileResult `json:"ttid_p99_ms"`
	TTIDBuckets     []HistogramBucket       `json:"ttid_buckets,omitempty"`
	TTFDCount       int64                   `json:"ttfd_count"`
	TTFDCoveragePct *float64                `json:"ttfd_coverage_pct"`
	TTFDP50         contract.QuantileResult `json:"ttfd_p50_ms"`
	TTFDP90         contract.QuantileResult `json:"ttfd_p90_ms"`
	TTFDP95         contract.QuantileResult `json:"ttfd_p95_ms"`
	TTFDP99         contract.QuantileResult `json:"ttfd_p99_ms"`
}

// ScreenLoads computes Zero-Lie per-screen TTID/TTFD reports.
func (e *Engine) ScreenLoads(ctx context.Context, f storage.QueryFilter) ([]ScreenLoadReport, error) {
	aggs, err := e.store.QueryScreenLoads(ctx, f)
	if err != nil {
		return nil, err
	}
	out := make([]ScreenLoadReport, 0, len(aggs))
	for _, a := range aggs {
		rep := ScreenLoadReport{
			ScreenName:   a.ScreenName,
			TotalCount:   a.TotalCount,
			SuccessCount: a.SuccessCount,
			AbortedCount: a.AbortedCount,
			TimeoutCount: a.TimeoutCount,
			TTIDP50:      contract.QuantileDurationSketch(a.TTIDSketch, a.TTIDHist, 0.50, contract.DefaultDisplayMinSamples),
			TTIDP90:      contract.QuantileDurationSketch(a.TTIDSketch, a.TTIDHist, 0.90, contract.DefaultDisplayMinSamples),
			TTIDP95:      contract.QuantileDurationSketch(a.TTIDSketch, a.TTIDHist, 0.95, contract.DefaultDisplayMinSamples),
			TTIDP99:      contract.QuantileDurationSketch(a.TTIDSketch, a.TTIDHist, 0.99, contract.DefaultDisplayMinSamples),
			TTIDBuckets:  DurationBucketsSlice(a.TTIDHist),
			TTFDCount:    a.TTFDCount,
			TTFDP50:      contract.QuantileDurationSketch(a.TTFDSketch, a.TTFDHist, 0.50, contract.DefaultDisplayMinSamples),
			TTFDP90:      contract.QuantileDurationSketch(a.TTFDSketch, a.TTFDHist, 0.90, contract.DefaultDisplayMinSamples),
			TTFDP95:      contract.QuantileDurationSketch(a.TTFDSketch, a.TTFDHist, 0.95, contract.DefaultDisplayMinSamples),
			TTFDP99:      contract.QuantileDurationSketch(a.TTFDSketch, a.TTFDHist, 0.99, contract.DefaultDisplayMinSamples),
		}
		if a.TotalCount == 0 {
			rep.MissingReason = contract.MissingNoObservations
		} else if a.TotalCount < contract.DefaultDisplayMinSamples {
			rep.MissingReason = contract.MissingInsufficientSamples
		} else {
			sr := (float64(a.SuccessCount) / float64(a.TotalCount)) * 100.0
			rep.SuccessRatePct = &sr
		}
		if a.SuccessCount > 0 {
			cov := (float64(a.TTFDCount) / float64(a.SuccessCount)) * 100.0
			rep.TTFDCoveragePct = &cov
		}
		out = append(out, rep)
	}
	return out, nil
}

// SpanMetricReport exposes Zero-Lie duration quantiles and status breakdown per generic span name.
type SpanMetricReport struct {
	Name            string                  `json:"name"`
	TotalCount      int64                   `json:"total_count"`
	RootCount       int64                   `json:"root_count"`
	OkCount         int64                   `json:"ok_count"`
	ErrorCount      int64                   `json:"error_count"`
	CancelledCount  int64                   `json:"cancelled_count"`
	ErrorRatePct    *float64                `json:"error_rate_pct"`
	MissingReason   string                  `json:"missing_reason,omitempty"`
	DurationP50     contract.QuantileResult `json:"duration_p50_ms"`
	DurationP90     contract.QuantileResult `json:"duration_p90_ms"`
	DurationP95     contract.QuantileResult `json:"duration_p95_ms"`
	DurationP99     contract.QuantileResult `json:"duration_p99_ms"`
	DurationBuckets []HistogramBucket       `json:"duration_buckets,omitempty"`
}

// SpanMetrics computes Zero-Lie per-span-name latency and error rate rollups.
func (e *Engine) SpanMetrics(ctx context.Context, f storage.QueryFilter, limit int) ([]SpanMetricReport, error) {
	aggs, err := e.store.QuerySpanMetrics(ctx, f, limit)
	if err != nil {
		return nil, err
	}
	out := make([]SpanMetricReport, 0, len(aggs))
	for _, a := range aggs {
		rep := SpanMetricReport{
			Name:            a.Name,
			TotalCount:      a.TotalCount,
			RootCount:       a.RootCount,
			OkCount:         a.OkCount,
			ErrorCount:      a.ErrorCount,
			CancelledCount:  a.CancelledCount,
			DurationP50:     contract.QuantileDurationSketch(a.DurationSketch, a.DurationHist, 0.50, contract.DefaultDisplayMinSamples),
			DurationP90:     contract.QuantileDurationSketch(a.DurationSketch, a.DurationHist, 0.90, contract.DefaultDisplayMinSamples),
			DurationP95:     contract.QuantileDurationSketch(a.DurationSketch, a.DurationHist, 0.95, contract.DefaultDisplayMinSamples),
			DurationP99:     contract.QuantileDurationSketch(a.DurationSketch, a.DurationHist, 0.99, contract.DefaultDisplayMinSamples),
			DurationBuckets: DurationBucketsSlice(a.DurationHist),
		}
		if a.TotalCount == 0 {
			rep.MissingReason = contract.MissingNoObservations
		} else if a.TotalCount < contract.DefaultDisplayMinSamples {
			rep.MissingReason = contract.MissingInsufficientSamples
		} else {
			er := (float64(a.ErrorCount) / float64(a.TotalCount)) * 100.0
			rep.ErrorRatePct = &er
		}
		out = append(out, rep)
	}
	return out, nil
}
