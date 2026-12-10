package protocol

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestValidateEnvelopeAndPayloads(t *testing.T) {
	validBatch := BatchEnvelope{
		SchemaVersion: 1,
		SentAtMS:      1763540000000,
		Resource: Resource{
			AppID:       "dev.caliper.demo",
			Platform:    "android",
			Env:         "prod",
			AppVersion:  "1.0.0",
			BuildNumber: "100",
			GitSHA:      "abcdef1234567",
			Adapter:     "native",
			SDKName:     "caliper-android",
			SDKVersion:  "0.1.0",
			InstallHash: "0123456789abcdef",
		},
		Events: []Event{
			{
				EventID:         "evt-startup-0001",
				Kind:            KindStartup,
				OccurredAtMS:    1763539990000,
				ContractVersion: 1,
				Payload:         json.RawMessage(`{"total_duration_ms":650,"native_init_ms":180,"runtime_init_ms":210,"first_frame_ms":140,"cold_start":true,"start_anchor":"application_on_create","end_anchor":"first_content_frame","result":"success"}`),
			},
			{
				EventID:         "evt-fluency-0001",
				Kind:            KindFluencyWindow,
				OccurredAtMS:    1763539991000,
				ContractVersion: 1,
				Scene:           "home_feed",
				Payload:         json.RawMessage(`{"algorithm":"android_frame_metrics_deadline","window_duration_ms":30000,"frame_count":0,"jank_frame_count":0}`),
			},
		},
	}

	if err := validBatch.Validate(); err != nil {
		t.Fatalf("valid batch failed: %v", err)
	}
	for i := range validBatch.Events {
		if _, err := ValidateEvent(&validBatch.Events[i]); err != nil {
			t.Fatalf("event %d failed validation: %v", i, err)
		}
	}

	// Stage conservation violation must be rejected.
	badStartup := Event{
		EventID:         "evt-bad-startup",
		Kind:            KindStartup,
		OccurredAtMS:    1763539990000,
		ContractVersion: 1,
		Payload:         json.RawMessage(`{"total_duration_ms":300,"native_init_ms":200,"first_frame_ms":200,"cold_start":true,"start_anchor":"application_on_create","end_anchor":"first_content_frame","result":"success"}`),
	}
	if _, err := ValidateEvent(&badStartup); err == nil {
		t.Fatal("expected stage conservation violation error")
	}

	// Network bucket conservation mismatch must be rejected.
	badNet := Event{
		EventID:         "evt-bad-net-001",
		Kind:            KindNetworkSummary,
		OccurredAtMS:    1763539990000,
		ContractVersion: 1,
		Payload:         json.RawMessage(`{"window_duration_ms":30000,"call_count":10,"failure_counts":{"http":1},"duration_buckets":[1,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0],"duration_sum_ms":100}`),
	}
	if _, err := ValidateEvent(&badNet); err == nil {
		t.Fatal("expected bucket conservation mismatch error")
	}
}

func TestValidateSessionIDLaunchTypeAndBreadcrumbs(t *testing.T) {
	baseStartupPayload := func(coldStart bool, launchType string) json.RawMessage {
		m := map[string]any{
			"total_duration_ms": 420.0,
			"cold_start":        coldStart,
			"start_anchor":      "process_start",
			"end_anchor":        "first_content_frame",
			"result":            "success",
		}
		if launchType != "" {
			m["launch_type"] = launchType
		}
		b, _ := json.Marshal(m)
		return b
	}

	// 1. session_id validation
	validUUID := "550e8400-e29b-41d4-a716-446655440000"
	ev := Event{
		EventID:         "evt-sess-0001",
		Kind:            KindStartup,
		OccurredAtMS:    1763539990000,
		ContractVersion: 1,
		SessionID:       validUUID,
		Payload:         baseStartupPayload(true, "cold"),
	}
	if _, err := ValidateEvent(&ev); err != nil {
		t.Fatalf("expected valid UUID session_id to pass, got %v", err)
	}
	for _, bad := range []string{"abc1234", "bad id!"} {
		evBad := ev
		evBad.SessionID = bad
		if _, err := ValidateEvent(&evBad); err == nil {
			t.Fatalf("expected invalid session_id %q to fail", bad)
		}
	}

	// 2. launch_type x cold_start matrix
	launchCases := []struct {
		name          string
		coldStart     bool
		launchType    string
		wantOK        bool
		wantEffective string
	}{
		{"cold+true", true, "cold", true, "cold"},
		{"warm+false", false, "warm", true, "warm"},
		{"hot+false", false, "hot", true, "hot"},
		{"empty+true", true, "", true, "cold"},
		{"empty+false", false, "", true, ""},
		{"cold+false", false, "cold", false, ""},
		{"warm+true", true, "warm", false, ""},
		{"hot+true", true, "hot", false, ""},
		{"invalid_lukewarm", false, "lukewarm", false, ""},
	}
	for _, tc := range launchCases {
		e := Event{
			EventID:         "evt-launch-001",
			Kind:            KindStartup,
			OccurredAtMS:    1763539990000,
			ContractVersion: 1,
			Payload:         baseStartupPayload(tc.coldStart, tc.launchType),
		}
		parsed, err := ValidateEvent(&e)
		if tc.wantOK && err != nil {
			t.Fatalf("case %s: expected ok, got %v", tc.name, err)
		}
		if !tc.wantOK && err == nil {
			t.Fatalf("case %s: expected error, got nil", tc.name)
		}
		if tc.wantOK {
			sp := parsed.(StartupPayload)
			if got := sp.EffectiveLaunchType(); got != tc.wantEffective {
				t.Fatalf("case %s: EffectiveLaunchType()=%q want %q", tc.name, got, tc.wantEffective)
			}
		}
	}

	// 3. Breadcrumb bounds (count, per-field, and 32 KiB serialized size)
	makeCrashWithCrumbs := func(crumbs []Breadcrumb) Event {
		p := StabilityPayload{
			Fingerprint: "fp-crumb-test",
			Title:       "NullPointerException",
			Fatal:       true,
			Frames:      []StackFrame{{Symbol: "com.example.Main.run"}},
			Breadcrumbs: crumbs,
		}
		raw, _ := json.Marshal(p)
		return Event{
			EventID:         "evt-crash-crumbs",
			Kind:            KindCrash,
			OccurredAtMS:    1763539995000,
			ContractVersion: 1,
			Payload:         raw,
		}
	}

	ok200 := make([]Breadcrumb, 200)
	for i := range ok200 {
		ok200[i] = Breadcrumb{TimestampMS: 1763539990000 + int64(i), Category: "nav", Message: "screen"}
	}
	e200 := makeCrashWithCrumbs(ok200)
	if _, err := ValidateEvent(&e200); err != nil {
		t.Fatalf("expected 200 valid breadcrumbs to pass, got %v", err)
	}

	tooMany201 := append(append([]Breadcrumb(nil), ok200...), Breadcrumb{TimestampMS: 1763539999999, Category: "nav", Message: "extra"})
	e201 := makeCrashWithCrumbs(tooMany201)
	if _, err := ValidateEvent(&e201); err == nil {
		t.Fatal("expected 201 breadcrumbs to fail")
	}

	eLongMsg := makeCrashWithCrumbs([]Breadcrumb{{TimestampMS: 1763539990000, Category: "log", Message: strings.Repeat("x", 257)}})
	if _, err := ValidateEvent(&eLongMsg); err == nil {
		t.Fatal("expected 257-char breadcrumb message to fail")
	}

	eEmptyCat := makeCrashWithCrumbs([]Breadcrumb{{TimestampMS: 1763539990000, Category: "", Message: "ok"}})
	if _, err := ValidateEvent(&eEmptyCat); err == nil {
		t.Fatal("expected empty breadcrumb category to fail")
	}

	eZeroTS := makeCrashWithCrumbs([]Breadcrumb{{TimestampMS: 0, Category: "nav", Message: "ok"}})
	if _, err := ValidateEvent(&eZeroTS); err == nil {
		t.Fatal("expected timestamp_ms=0 breadcrumb to fail")
	}

	oversized := make([]Breadcrumb, 200)
	msg200 := strings.Repeat("a", 200)
	for i := range oversized {
		oversized[i] = Breadcrumb{TimestampMS: 1763539990000 + int64(i), Category: "log", Message: msg200}
	}
	eOversized := makeCrashWithCrumbs(oversized)
	if _, err := ValidateEvent(&eOversized); err == nil {
		t.Fatal("expected >32 KiB serialized breadcrumbs to fail")
	}
}
