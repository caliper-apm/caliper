package protocol

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"
)

func mkEvent(kind string, payload any) Event {
	raw, _ := json.Marshal(payload)
	return Event{
		EventID:         "evt-m1b-0001",
		Kind:            kind,
		OccurredAtMS:    1763539990000,
		ContractVersion: 1,
		Payload:         raw,
	}
}

func f64(v float64) *float64 { return &v }

func TestValidateScreenLoadSpanAndDiagnosticArtifact(t *testing.T) {
	// --- screen_load ---
	screenCases := []struct {
		name   string
		p      ScreenLoadPayload
		wantOK bool
	}{
		{"success_ttid_only", ScreenLoadPayload{ScreenName: "product_detail", TTIDMS: f64(320), Result: "success"}, true},
		{"success_ttid_ttfd", ScreenLoadPayload{ScreenName: "product_detail", TTIDMS: f64(320), TTFDMS: f64(910), Result: "success"}, true},
		{"aborted_no_ttid", ScreenLoadPayload{ScreenName: "product_detail", Result: "aborted"}, true},
		{"success_missing_ttid", ScreenLoadPayload{ScreenName: "product_detail", Result: "success"}, false},
		{"ttfd_lt_ttid", ScreenLoadPayload{ScreenName: "product_detail", TTIDMS: f64(500), TTFDMS: f64(400), Result: "success"}, false},
		{"ttfd_without_ttid", ScreenLoadPayload{ScreenName: "product_detail", TTFDMS: f64(400), Result: "timeout"}, false},
		{"bad_result", ScreenLoadPayload{ScreenName: "product_detail", TTIDMS: f64(300), Result: "done"}, false},
		{"empty_name", ScreenLoadPayload{ScreenName: "", TTIDMS: f64(300), Result: "success"}, false},
		{"ttid_out_of_range", ScreenLoadPayload{ScreenName: "product_detail", TTIDMS: f64(600001), Result: "success"}, false},
	}
	for _, tc := range screenCases {
		ev := mkEvent(KindScreenLoad, tc.p)
		_, err := ValidateEvent(&ev)
		if tc.wantOK && err != nil {
			t.Fatalf("screen_load %s: expected ok, got %v", tc.name, err)
		}
		if !tc.wantOK && err == nil {
			t.Fatalf("screen_load %s: expected error", tc.name)
		}
	}

	// --- span ---
	validSpan := func() SpanPayload {
		return SpanPayload{
			TraceID:      "4bf92f3577b34da6a3ce929d0e0e4736",
			SpanID:       "00f067aa0ba902b7",
			ParentSpanID: "a1b2c3d4e5f60718",
			Name:         "checkout.load_cart",
			StartTimeMS:  1763539990000,
			DurationMS:   240,
			Status:       "ok",
			Attributes:   map[string]string{"cache.hit": "false", "items": "3"},
			Checkpoints:  []SpanCheckpoint{{Name: "db_done", OffsetMS: 120}},
		}
	}
	ev := mkEvent(KindSpan, validSpan())
	if _, err := ValidateEvent(&ev); err != nil {
		t.Fatalf("valid span rejected: %v", err)
	}
	spanMutations := map[string]func(*SpanPayload){
		"zero_trace_id":      func(p *SpanPayload) { p.TraceID = strings.Repeat("0", 32) },
		"uppercase_span_id":  func(p *SpanPayload) { p.SpanID = "00F067AA0BA902B7" },
		"parent_eq_span":     func(p *SpanPayload) { p.ParentSpanID = p.SpanID },
		"bad_status":         func(p *SpanPayload) { p.Status = "unknown" },
		"empty_name":         func(p *SpanPayload) { p.Name = "" },
		"zero_start":         func(p *SpanPayload) { p.StartTimeMS = 0 },
		"bad_attr_key":       func(p *SpanPayload) { p.Attributes = map[string]string{"Bad Key": "x"} },
		"long_attr_value":    func(p *SpanPayload) { p.Attributes = map[string]string{"k": strings.Repeat("v", 129)} },
		"checkpoint_overrun": func(p *SpanPayload) { p.Checkpoints = []SpanCheckpoint{{Name: "late", OffsetMS: 241}} },
		"too_many_attrs": func(p *SpanPayload) {
			p.Attributes = map[string]string{}
			for i := 0; i < 17; i++ {
				p.Attributes[fmt.Sprintf("k%d", i)] = "v"
			}
		},
		"too_many_checkpoints": func(p *SpanPayload) {
			p.Checkpoints = nil
			for i := 0; i < 17; i++ {
				p.Checkpoints = append(p.Checkpoints, SpanCheckpoint{Name: fmt.Sprintf("c%d", i), OffsetMS: 1})
			}
		},
	}
	for name, mutate := range spanMutations {
		p := validSpan()
		mutate(&p)
		ev := mkEvent(KindSpan, p)
		if _, err := ValidateEvent(&ev); err == nil {
			t.Fatalf("span %s: expected error", name)
		}
	}

	// --- diagnostic_artifact ---
	sha := strings.Repeat("ab", 32)
	validShot := DiagnosticArtifactPayload{
		ArtifactType: "screenshot", TriggerEventID: "evt-crash-0001", TriggerKind: "crash",
		ContentType: "image/webp", SizeBytes: 48_000, SHA256: sha, Masked: true, WidthPx: 1080, HeightPx: 2400,
	}
	validLayout := DiagnosticArtifactPayload{
		ArtifactType: "layout_snapshot", TriggerEventID: "evt-anr-0001", TriggerKind: "anr",
		ContentType: "application/json", SizeBytes: 9_000, SHA256: sha, Masked: true,
	}
	for name, p := range map[string]DiagnosticArtifactPayload{"screenshot": validShot, "layout": validLayout} {
		ev := mkEvent(KindDiagnosticArtifact, p)
		if _, err := ValidateEvent(&ev); err != nil {
			t.Fatalf("valid artifact %s rejected: %v", name, err)
		}
	}

	unmasked := validShot
	unmasked.Masked = false
	evU := mkEvent(KindDiagnosticArtifact, unmasked)
	if _, err := ValidateEvent(&evU); err == nil || !strings.Contains(err.Error(), "masked must be true") {
		t.Fatalf("expected Zero-PII masked rejection, got %v", err)
	}

	artifactMutations := map[string]func(*DiagnosticArtifactPayload){
		"screenshot_json_type": func(p *DiagnosticArtifactPayload) { p.ContentType = "application/json" },
		"zero_size":            func(p *DiagnosticArtifactPayload) { p.SizeBytes = 0 },
		"oversized":            func(p *DiagnosticArtifactPayload) { p.SizeBytes = MaxDiagnosticArtifactBytes + 1 },
		"bad_sha":              func(p *DiagnosticArtifactPayload) { p.SHA256 = "xyz" },
		"bad_trigger_kind":     func(p *DiagnosticArtifactPayload) { p.TriggerKind = "fluency_window" },
		"short_trigger_id":     func(p *DiagnosticArtifactPayload) { p.TriggerEventID = "e1" },
		"bad_type":             func(p *DiagnosticArtifactPayload) { p.ArtifactType = "video" },
		"huge_width":           func(p *DiagnosticArtifactPayload) { p.WidthPx = 9000 },
	}
	for name, mutate := range artifactMutations {
		p := validShot
		mutate(&p)
		ev := mkEvent(KindDiagnosticArtifact, p)
		if _, err := ValidateEvent(&ev); err == nil {
			t.Fatalf("artifact %s: expected error", name)
		}
	}
}

func TestFluencyStallFrameBounds(t *testing.T) {
	valid := StackFrame{Module: "Gallery", Symbol: "draw", Address: "0x5704", AddressKind: "return"}
	for _, tc := range []struct {
		frames []StackFrame
		ok     bool
	}{
		{[]StackFrame{valid}, true},
		{[]StackFrame{{Symbol: "draw", Address: "not-an-address"}}, false},
		{[]StackFrame{{Symbol: "draw", AddressKind: "lr"}}, false},
		{[]StackFrame{{Symbol: strings.Repeat("x", 257)}}, false},
		{append(make([]StackFrame, 32), valid), false},
	} {
		ev := mkEvent(KindFluencyWindow, FluencyWindowPayload{Algorithm: "ios_display_link", WindowDurationMS: 300, FrameCount: 2, StallFrames: tc.frames})
		if _, err := ValidateEvent(&ev); (err == nil) != tc.ok {
			t.Fatalf("unexpected result for %d frames: %v", len(tc.frames), err)
		}
	}
}
