package storage

import (
	"context"
	"sort"

	"github.com/caliper-apm/caliper/server/internal/protocol"
)

// Only additive measurements cross storage boundaries. Each counter has
// its own coverage denominator so missing readings never become zeroes.
type PowerTotals map[string]float64

func (m PowerTotals) Add(p PowerTotals) {
	for key, v := range p {
		m[key] += v
	}
}

func PowerContribution(p protocol.PowerWindow) PowerTotals {
	ms := float64(p.WindowMS)
	if p.State == "system_report" {
		m := PowerTotals{"reports": 1, "report_ms": ms}
		for k, v := range p.MetricKit {
			m["mx_"+k] = *v
			m["mx_"+k+"_n"] = 1
		}
		return m
	}
	m := PowerTotals{"samples": 1, "observed_ms": ms, "source_" + p.Source: 1, "thermal_" + p.Thermal: 1}
	if p.Legacy {
		m["legacy"] = 1
	}
	if p.Thermal != "unknown" || p.TempC != nil {
		m["heat_n"] = 1
	}
	if p.Hot() {
		m["hot"] = 1
	}
	if p.TempC != nil {
		m["temp_c_sum"] = *p.TempC
		m["temp_n"] = 1
	}
	if p.Footprint != nil {
		m["footprint_mib_sum"] = *p.Footprint
		m["footprint_n"] = 1
	}
	if p.EndPct != nil {
		m["battery_pct_sum"] = *p.EndPct
		m["battery_n"] = 1
	}
	// Five minutes limits quantization noise from whole-percentage gauges.
	// Never pair observations across installs, sessions or scene boundaries.
	if p.Source == "battery" && ms >= 300000 {
		if p.StartPct != nil && p.EndPct != nil && *p.StartPct >= *p.EndPct {
			m["drop_pp"] = *p.StartPct - *p.EndPct
			m["drain_ms"] = ms
			m["drain_n"] = 1
		}
		if p.ChargeUsed != nil {
			m["charge_used_uah"] = *p.ChargeUsed
			m["charge_n"] = 1
			m["charge_ms"] = ms
		}
	}
	if p.CPUMS != nil {
		m["cpu_time_ms"] = *p.CPUMS
		m["cpu_n"] = 1
		m["cpu_covered_ms"] = ms
	}
	if p.NetworkBytes != nil {
		m["network_bytes"] = float64(*p.NetworkBytes)
		m["network_n"] = 1
		m["network_covered_ms"] = ms
	}
	if p.WakeMS != nil {
		m["wake_lock_ms"] = float64(*p.WakeMS)
		m["wake_n"] = 1
		m["wake_covered_ms"] = ms
	}
	if p.LocationMS != nil {
		m["location_ms"] = float64(*p.LocationMS)
		m["location_n"] = 1
		m["location_covered_ms"] = ms
	}
	return m
}

type powerKey struct {
	Key   rollupKey
	State string
}
type powerEntry struct {
	Key    powerKey
	Totals PowerTotals
}

type PowerScope struct {
	Day     string `json:"day_utc"`
	Version string `json:"app_version"`
	Scene   string `json:"scene"`
	State   string `json:"state"`
	Policy  string `json:"policy_id"`
}
type PowerBucket struct {
	PowerScope
	Totals PowerTotals `json:"totals"`
}

func (s *EmbeddedStore) QueryPower(_ context.Context, f QueryFilter) ([]PowerBucket, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	grouped := map[PowerScope]PowerTotals{}
	for key, m := range s.power {
		k := key.Key
		if !matchesFilter(k, f) {
			continue
		}
		group := PowerScope{k.DayUTC, k.AppVersion, k.Scene, key.State, k.PolicyID}
		if grouped[group] == nil {
			grouped[group] = PowerTotals{}
		}
		grouped[group].Add(m)
	}
	out := make([]PowerBucket, 0, len(grouped))
	for k, m := range grouped {
		out = append(out, PowerBucket{k, m})
	}
	sort.Slice(out, func(i, j int) bool {
		a, b := out[i], out[j]
		if a.Day != b.Day {
			return a.Day < b.Day
		}
		if a.Version != b.Version {
			return a.Version < b.Version
		}
		if a.Scene != b.Scene {
			return a.Scene < b.Scene
		}
		if a.State != b.State {
			return a.State < b.State
		}
		return a.Policy < b.Policy
	})
	return out, nil
}
