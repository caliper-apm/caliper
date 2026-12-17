package storage

import (
	"context"
	"encoding/json"
	"testing"

	"github.com/caliper-apm/caliper/server/internal/protocol"
)

func TestPowerIndependentCoverage(t *testing.T) {
	start, end, zero, charge := 91.0, 90.0, 0.0, 1500.0
	p := protocol.PowerWindow{State: "background", WindowMS: 300000, Source: "battery", StartPct: &start, EndPct: &end, CPUMS: &zero, ChargeUsed: &charge}
	totals := PowerContribution(p)
	p.CPUMS = nil
	p.ChargeUsed = nil
	for _, source := range []string{"mixed", "external", "unknown"} {
		p.Source = source
		totals.Add(PowerContribution(p))
	}
	p.Source = "battery"
	p.WindowMS = 299999
	totals.Add(PowerContribution(p))
	p.WindowMS = 600000
	p.StartPct = &zero
	totals.Add(PowerContribution(p))
	p.StartPct = nil
	totals.Add(PowerContribution(p))
	p.StartPct = &end
	totals.Add(PowerContribution(p))
	if totals["samples"] != 8 || totals["drain_n"] != 2 || totals["drop_pp"] != 1 || totals["drain_ms"] != 900000 ||
		totals["cpu_n"] != 1 || totals["charge_n"] != 1 || totals["charge_ms"] != 300000 || totals["cpu_covered_ms"] != 300000 {
		t.Fatal(totals)
	}
	if v, ok := totals["cpu_time_ms"]; !ok || v != 0 {
		t.Fatal("observed zero lost")
	}
	if _, ok := totals["network_bytes"]; ok {
		t.Fatal("missing counter became zero")
	}
}

func TestPowerWALCompactionAndLegacyPoints(t *testing.T) {
	dir := t.TempDir()
	ctx := context.Background()
	batch := &protocol.BatchEnvelope{SchemaVersion: 1, SentAtMS: 1763540000000, Resource: protocol.Resource{
		AppID: "dev.caliper.demo", Platform: "android", Env: "prod", AppVersion: "1.0.0", BuildNumber: "100", Adapter: "native", SDKName: "caliper-android", SDKVersion: "1.12.1", InstallHash: "0123456789abcdef",
	}}
	event := func(id, kind, payload string) protocol.Event {
		return protocol.Event{EventID: id, Kind: kind, Payload: json.RawMessage(payload), Scene: "editor", OccurredAtMS: 1763539990000, ContractVersion: 1, PolicyID: "default_v1"}
	}
	batch.Events = []protocol.Event{
		event("event-point-1", protocol.KindCustomScene, `{"journey_name":"device_thermal_state","status":"failure","duration_ms":43.8,"error_code":"THERMAL_SEVERE","stages":[{"name":"battery_temp_c","duration_ms":43.8},{"name":"battery_pct","duration_ms":62}]}`),
		event("event-power-2", protocol.KindPowerWindow, `{"state":"background","power_source":"battery","window_ms":600000,"thermal_state":"nominal","battery_pct":60,"start_battery_pct":62,"network_bytes":0}`),
	}
	for i := 0; i < 3; i++ {
		s, err := OpenEmbedded(dir)
		if err != nil {
			t.Fatal(err)
		}
		result, err := s.IngestBatch(ctx, batch)
		if err != nil || (i == 0 && result.Accepted != 2) || (i > 0 && result.Duplicates != 2) {
			t.Fatalf("%+v %v", result, err)
		}
		filter := QueryFilter{AppID: "dev.caliper.demo", Platform: "android", Env: "prod", Scene: "editor"}
		rows, err := s.QueryPower(ctx, filter)
		if err != nil || len(rows) != 2 || rows[0].Totals["drop_pp"] != 2 || rows[1].Totals["temp_c_sum"] != 43.8 || rows[1].Totals["battery_pct_sum"] != 62 || rows[1].Totals["legacy"] != 1 || rows[1].Totals["drain_n"] != 0 {
			t.Fatalf("stage %d %+v %v", i, rows, err)
		}
		if journeys, err := s.QueryCustomScenes(ctx, filter); err != nil || len(journeys) != 0 {
			t.Fatalf("thermal point leaked into journeys %+v %v", journeys, err)
		}
		filter.AppVersion = "2.0.0"
		if rows, err := s.QueryPower(ctx, filter); err != nil || len(rows) != 0 {
			t.Fatal(rows, err)
		}
		if i == 1 {
			if err := s.Compact(); err != nil {
				t.Fatal(err)
			}
		}
		if err := s.Close(); err != nil {
			t.Fatal(err)
		}
	}
}

func TestSystemPowerReportIsolation(t *testing.T) {
	event := protocol.Event{EventID: "mx-period-1", Kind: protocol.KindPowerWindow, OccurredAtMS: 1763539990000, ContractVersion: 1, Scene: "metrickit"}
	for i, body := range []string{
		`{"background_ms":0,"gpu_ms":3200}`, `{"fake":3}`, `{"cpu_ms":-1}`, `{"wifi_bytes":null}`, `{}`,
		`{"background_ms":3},"battery_pct":30`,
	} {
		event.Payload = json.RawMessage(`{"state":"system_report","power_source":"unknown","thermal_state":"unknown","window_ms":86400000,"metric_kit":` + body + `}`)
		parsed, err := protocol.ValidateEvent(&event)
		if i != 0 {
			if err == nil {
				t.Error("invalid MetricKit payload accepted", body)
			}
			continue
		}
		if err != nil {
			t.Fatal(err)
		}
		totals := PowerContribution(parsed.(protocol.PowerWindow))
		if len(totals) != 6 || totals["reports"] != 1 || totals["mx_gpu_ms"] != 3200 || totals["mx_background_ms_n"] != 1 {
			t.Fatal(totals)
		}
		event.Scene = "editor"
		if _, err := protocol.ValidateEvent(&event); err == nil {
			t.Fatal("system report acquired scene context")
		}
		event.Scene = "metrickit"
	}
}
