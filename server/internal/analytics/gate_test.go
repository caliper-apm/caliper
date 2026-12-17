package analytics

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"testing"
	"time"

	"github.com/caliper-apm/caliper/server/internal/contract"
	"github.com/caliper-apm/caliper/server/internal/protocol"
	"github.com/caliper-apm/caliper/server/internal/storage"
)

func TestEvaluateReleaseGatePassBlockGated(t *testing.T) {
	ctx := context.Background()
	st, err := storage.OpenEmbedded("")
	if err != nil {
		t.Fatalf("open embedded: %v", err)
	}
	defer st.Close()

	now := time.Now().UTC().UnixMilli()
	ingestStartups := func(ver, build string, count int, durMS float64) {
		evs := make([]protocol.Event, 0, count)
		for i := 0; i < count; i++ {
			payload, _ := json.Marshal(protocol.StartupPayload{
				TotalDurationMS: durMS,
				ColdStart:       true,
				StartAnchor:     "application_on_create",
				EndAnchor:       "first_content_frame",
				Result:          "success",
			})
			evs = append(evs, protocol.Event{
				EventID:         fmt.Sprintf("st-%s-%d", ver, i),
				Kind:            protocol.KindStartup,
				OccurredAtMS:    now,
				ContractVersion: 1,
				PolicyID:        "default_v1",
				Payload:         payload,
			})
		}
		for idx, ev := range evs {
			ev.SampleRatePPM = 1000000
			ev.PolicyID = "default_v1"
			if _, err := st.IngestBatch(ctx, &protocol.BatchEnvelope{
				SchemaVersion: 1,
				SentAtMS:      now,
				Resource: protocol.Resource{
					AppID:       "dev.caliper.demo",
					Platform:    "android",
					Env:         "prod",
					AppVersion:  ver,
					BuildNumber: build,
					SDKName:     "caliper-android",
					SDKVersion:  "1.3.0",
					InstallHash: fmt.Sprintf("%016x", idx+1),
				},
				Events: []protocol.Event{ev},
			}); err != nil {
				t.Fatalf("ingest %s: %v", ver, err)
			}
		}
	}

	// Under-sampled candidate -> must be GATED (exit code 3), never silently PASS!
	ingestStartups("1.0.0", "100", 120, 500)
	ingestStartups("1.0.1", "101", 10, 520)

	eng := New(st)
	gatedRep, err := eng.EvaluateReleaseGate(ctx, st, ReleaseGateRequest{
		AppID:            "dev.caliper.demo",
		Platform:         "android",
		Env:              "prod",
		BaselineVersion:  "1.0.0",
		CandidateVersion: "1.0.1",
	})
	if err != nil {
		t.Fatalf("gate gated: %v", err)
	}
	if gatedRep.Verdict != "gated" || gatedRep.ExitCode != 3 || gatedRep.HealthScore != nil {
		t.Fatalf("expected gated (exit 3), got verdict=%s exit=%d", gatedRep.Verdict, gatedRep.ExitCode)
	}

	// Regressed candidate -> must BLOCK (exit code 2)
	ingestStartups("1.1.0", "110", 120, 2200)
	blockRep, err := eng.EvaluateReleaseGate(ctx, st, ReleaseGateRequest{
		AppID:            "dev.caliper.demo",
		Platform:         "android",
		Env:              "prod",
		BaselineVersion:  "1.0.0",
		CandidateVersion: "1.1.0",
	})
	if err != nil {
		t.Fatalf("gate block: %v", err)
	}
	if blockRep.Verdict != "block" || blockRep.ExitCode != 2 || blockRep.RegressedCount == 0 {
		t.Fatalf("expected block (exit 2), got verdict=%s exit=%d regressed=%d", blockRep.Verdict, blockRep.ExitCode, blockRep.RegressedCount)
	}
	if !strings.Contains(blockRep.MarkdownSummary, "BLOCK") {
		t.Fatalf("expected BLOCK in markdown summary, got:\n%s", blockRep.MarkdownSummary)
	}

	// Recovered candidate with bound symbol -> must PASS (exit code 0) with score 100
	ingestStartups("1.2.0", "120", 120, 480)
	if _, err := st.SaveSymbol(ctx, storage.SymbolRecord{
		SymbolID:    "sym-android-1.2.0-120",
		AppID:       "dev.caliper.demo",
		Platform:    "android",
		Env:         "prod",
		AppVersion:  "1.2.0",
		BuildNumber: "120",
		Kind:        "r8_mapping",
		SHA256:      "deadbeef",
	}, []byte("com.caliper.App -> a.b:\n")); err != nil {
		t.Fatalf("save symbol: %v", err)
	}
	passRep, err := eng.EvaluateReleaseGate(ctx, st, ReleaseGateRequest{
		AppID:              "dev.caliper.demo",
		Platform:           "android",
		Env:                "prod",
		BaselineVersion:    "1.0.0",
		CandidateVersion:   "1.2.0",
		RequireSymbolBound: true,
		RequiredMetrics:    []string{"startup_cold_p95_ms"},
	})
	if err != nil {
		t.Fatalf("gate pass: %v", err)
	}
	if passRep.Verdict != "pass" || passRep.ExitCode != 0 || !passRep.CandidateSymbolBound || passRep.HealthScore == nil || *passRep.HealthScore != 100 {
		t.Fatalf("expected pass score=100 symbolBound=true, got %+v", passRep)
	}
}

func TestGateEvidenceAndSelection(t *testing.T) {
	a := storage.Cohorts{Total: storage.Cohort{Installs: 100}, Models: map[string]int64{"one": 50, "two": 50}}
	b := storage.Cohorts{Total: storage.Cohort{Installs: 100}, Models: map[string]int64{"one": 20, "two": 80}}
	if d := modelDistance(a, b); d == nil || *d < 29.99 || *d > 30.01 {
		t.Fatalf("bad device distance %v", d)
	}
	b.Models["one"] = 10
	if modelDistance(a, b) != nil {
		t.Fatal("partial device mix must not be comparable")
	}
	for _, req := range []ReleaseGateRequest{
		{Scene: " ", BaselineVersion: "1", CandidateVersion: "2"},
		{RequiredMetrics: []string{"made_up"}, BaselineVersion: "1", CandidateVersion: "2"},
		{CriticalScenes: []string{"same", "same"}, BaselineVersion: "1", CandidateVersion: "2"},
		{StartDayUTC: "2026-09-31", BaselineVersion: "1", CandidateVersion: "2"},
	} {
		if req.Validate() == nil {
			t.Fatalf("accepted invalid gate %+v", req)
		}
	}
}

func TestDisplayCoverageCountsIncompleteAttemptsOnce(t *testing.T) {
	m := contract.MetricComparison{MetricID: displayCoverage, BaselineN: 120, CandidateN: 120, Status: "neutral"}
	cohort := func(installs, incomplete int64) storage.Cohort {
		return storage.Cohort{AppID: "demo", Build: "12", Policy: "full", Rate: 1000000, Contract: 1, Installs: 120,
			Distinct: map[string]int64{"ttfd": installs}, Observations: map[string]int64{"ttfd": 110, "incomplete_screen": incomplete}}
	}
	base := cohort(110, 10)
	for _, test := range []struct {
		installs, incomplete int64
		reason               string
	}{
		{100, 10, ""}, {99, 10, "insufficient_distinct_installs"}, {110, 9, "incomplete_install_evidence"},
	} {
		got := checkEvidence(m, base, cohort(test.installs, test.incomplete), 100, true)
		if got.GateReason != test.reason || (got.Status == "gated") != (test.reason != "") {
			t.Fatalf("coverage %+v: %+v", test, got)
		}
	}
	m.MetricID = fullDisplay
	if got := checkEvidence(m, base, base, 100, true); got.GateReason != "incomplete_install_evidence" {
		t.Fatalf("incomplete views must not count as measured latency: %+v", got)
	}
}
