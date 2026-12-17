package alerts

import (
	"context"
	"encoding/json"
	"fmt"
	"testing"
	"time"

	"github.com/caliper-apm/caliper/server/internal/analytics"
	"github.com/caliper-apm/caliper/server/internal/protocol"
	"github.com/caliper-apm/caliper/server/internal/storage"
)

func TestWindowUsesEventTimeAndGatesMissingData(t *testing.T) {
	ctx := context.Background()
	now := time.Now().UTC().Truncate(time.Second)
	dir := t.TempDir()
	st, err := storage.OpenEmbedded(dir)
	if err != nil {
		t.Fatal(err)
	}
	b := protocol.BatchEnvelope{SchemaVersion: 1, SentAtMS: now.UnixMilli(), Resource: protocol.Resource{AppID: "dev.caliper.test", Platform: "ios", Env: "prod", AppVersion: "1", BuildNumber: "1", SDKName: "test", SDKVersion: "1", InstallHash: "aaaabbbbccccdddd"}}
	for i, age := range []int{86401, 305, 300, 70, 3, -10} {
		failures := 0
		if age == 70 || age == 3 {
			failures = 50
		}
		payload := fmt.Sprintf(`{"window_duration_ms":30000,"call_count":100,"failure_counts":{"http":%d},"duration_buckets":[0,0,0,100,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0],"duration_sum_ms":8000}`, failures)
		b.Events = append(b.Events, protocol.Event{Kind: "network_summary", EventID: fmt.Sprintf("test-window-%d", i), OccurredAtMS: now.Add(-time.Duration(age) * time.Second).UnixMilli(), ContractVersion: 1, Scene: "pay", PolicyID: "full", Payload: json.RawMessage(payload)})
	}
	for i, name := range []string{"submit", "other"} {
		status := "failure"
		if i == 1 {
			status = "success"
		}
		b.Events = append(b.Events, protocol.Event{Kind: "custom_scene", EventID: "test-action-" + name, OccurredAtMS: now.UnixMilli() - 3000, ContractVersion: 1, Scene: "pay", PolicyID: "full", Payload: json.RawMessage(fmt.Sprintf(`{"journey_name":"%s","status":"%s"}`, name, status))})
	}
	if res, err := st.IngestBatch(ctx, &b); err != nil || res.Accepted != 8 {
		t.Fatal(res, err)
	}
	if err := st.Compact(); err != nil {
		t.Fatal(err)
	}
	st.Close()
	st, err = storage.OpenEmbedded(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	eng := NewEngine(st, st, analytics.New(st), nil)
	rule := storage.AlertRule{RuleID: "pay", Name: "pay", AppID: b.Resource.AppID, Platform: "ios", Env: "prod", Scene: "pay", MetricID: "network_api_success_rate_pct", Operator: "lt", Threshold: 95, MinSamples: 1, Enabled: true, WindowMinutes: 5}
	run := func(at time.Time) EvaluationOutcome {
		if _, err := st.UpsertAlertRule(ctx, rule); err != nil {
			t.Fatal(err)
		}
		o, err := eng.EvaluateRule(ctx, rule.RuleID, at)
		if err != nil {
			t.Fatal(err)
		}
		return o
	}
	if o := run(now); o.State != "firing" || o.SampleSize != 200 || o.Window.Failures != 100 || o.Yesterday.Total != 100 || *o.ObservedValue != 50 {
		t.Fatal(o)
	}
	if o := run(now.Add(time.Hour)); o.State != "gated" {
		t.Fatal(o)
	}
	rule.MinFailures = 101
	if o := run(now); o.State != "gated" || o.GateReason != "insufficient_failures" {
		t.Fatal(o)
	}
	rule.DelaySeconds = 15
	rule.MinFailures = 1
	if o := run(now); o.SampleSize != 300 || o.Window.Failures != 50 {
		t.Fatal(o)
	}
	rule.DelaySeconds = 0
	rule.MetricID = "journey_success_rate_pct"
	rule.JourneyName = "submit"
	if o := run(now); o.SampleSize != 1 || *o.ObservedValue != 0 || o.State != "firing" {
		t.Fatal(o)
	}
	rule.WindowMinutes = 60
	if _, err := st.UpsertAlertRule(ctx, rule); err == nil {
		t.Fatal("unexpected window")
	}
}
