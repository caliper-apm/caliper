package protocol

import (
	"encoding/json"
	"errors"
	"math"
)

const KindPowerWindow = "power_window"
const LegacyThermalJourney = "device_thermal_state"

// Device readings are context, never an estimate of energy used by an app.
// A zero length observation is a point sample with no interval counters.
type PowerWindow struct {
	State        string              `json:"state"`
	WindowMS     int64               `json:"window_ms"`
	Source       string              `json:"power_source"`
	Thermal      string              `json:"thermal_state"`
	TempC        *float64            `json:"battery_temp_c,omitempty"`
	StartPct     *float64            `json:"start_battery_pct,omitempty"`
	EndPct       *float64            `json:"battery_pct,omitempty"`
	ChargeUsed   *float64            `json:"charge_used_uah,omitempty"`
	Footprint    *float64            `json:"footprint_mib,omitempty"`
	CPUMS        *float64            `json:"cpu_time_ms,omitempty"`
	NetworkBytes *int64              `json:"network_bytes,omitempty"`
	WakeMS       *int64              `json:"wake_lock_ms,omitempty"`
	LocationMS   *int64              `json:"location_ms,omitempty"`
	MetricKit    map[string]*float64 `json:"metric_kit,omitempty"`
	Legacy       bool                `json:"-"`
}

func (p PowerWindow) Hot() bool {
	switch p.Thermal {
	case "serious", "severe", "critical", "emergency":
		return true
	}
	return p.TempC != nil && *p.TempC >= 42
}

func validPowerValue(n *float64, low, high float64) bool {
	return n == nil || (!math.IsNaN(*n) && *n >= low && *n <= high)
}

func decodePower(data json.RawMessage) (PowerWindow, error) {
	var p PowerWindow
	if err := json.Unmarshal(data, &p); err != nil {
		return p, err
	}
	bad := errors.New("invalid power_window measurement or scope")
	// A system report spans the entire app, and may be delivered much later.
	// Do not admit any scene counters or device readings into that scope.
	if p.State == "system_report" {
		if len(p.MetricKit) == 0 || p.Source != "unknown" || p.Thermal != "unknown" ||
			p.WindowMS <= 0 || p.WindowMS > 172800000 || p.StartPct != nil || p.EndPct != nil ||
			p.ChargeUsed != nil || p.TempC != nil || p.Footprint != nil || p.CPUMS != nil ||
			p.NetworkBytes != nil || p.WakeMS != nil || p.LocationMS != nil {
			return p, bad
		}
		for name, n := range p.MetricKit {
			max := float64(p.WindowMS)
			switch name {
			case "foreground_ms", "background_ms", "background_location_ms", "background_audio_ms":
			case "cpu_ms", "gpu_ms":
				max *= 64
			case "wifi_bytes", "cellular_bytes":
				max = 1 << 50
			default:
				return p, bad
			}
			if n == nil || !validPowerValue(n, 0, max) {
				return p, bad
			}
		}
		return p, nil
	}
	if p.MetricKit != nil {
		return p, bad
	}
	switch p.State {
	case "foreground", "background", "unknown":
	default:
		return p, bad
	}
	switch p.Source {
	case "battery", "external", "mixed", "unknown":
	default:
		return p, bad
	}
	switch p.Thermal {
	case "nominal", "fair", "light", "moderate", "serious", "severe", "critical", "emergency", "unknown":
	default:
		return p, bad
	}
	if p.WindowMS < 0 || p.WindowMS > 86400000 || !validPowerValue(p.TempC, -50, 120) ||
		!validPowerValue(p.StartPct, 0, 100) || !validPowerValue(p.EndPct, 0, 100) ||
		!validPowerValue(p.Footprint, 0, 1048576) || !validPowerValue(p.CPUMS, 0, 64*float64(p.WindowMS)) ||
		!validPowerValue(p.ChargeUsed, 0, 100000000) {
		return p, bad
	}
	for _, ms := range []*int64{p.WakeMS, p.LocationMS} {
		if ms != nil && (*ms < 0 || *ms > p.WindowMS) {
			return p, bad
		}
	}
	if p.NetworkBytes != nil && (*p.NetworkBytes < 0 || *p.NetworkBytes > 1<<50) {
		return p, bad
	}
	if p.WindowMS == 0 && (p.StartPct != nil || p.ChargeUsed != nil || p.CPUMS != nil || p.NetworkBytes != nil || p.WakeMS != nil || p.LocationMS != nil) {
		return p, bad
	}
	if p.StartPct != nil && p.EndPct == nil || p.ChargeUsed != nil && p.Source != "battery" {
		return p, bad
	}
	if p.Thermal == "unknown" && p.EndPct == nil && p.TempC == nil && p.Footprint == nil && p.ChargeUsed == nil && p.CPUMS == nil && p.NetworkBytes == nil && p.WakeMS == nil && p.LocationMS == nil {
		return p, bad
	}
	return p, nil
}

// v1.12.1 stored Celsius, percentage and thermal severity in duration fields.
// Keep only explicitly named facts. A missing heat alert does not prove nominal.
func legacyPower(j CustomScenePayload) PowerWindow {
	p := PowerWindow{State: "unknown", Source: "unknown", Thermal: "unknown", Legacy: true}
	switch j.ErrorCode {
	case "THERMAL_CRITICAL":
		p.Thermal = "critical"
	case "THERMAL_SEVERE":
		p.Thermal = "severe"
	case "THERMAL_SERIOUS":
		p.Thermal = "serious"
	}
	for _, stage := range j.Stages {
		v := stage.DurationMS
		switch stage.Name {
		case "battery_pct":
			if v <= 100 {
				p.EndPct = &v
			}
		case "battery_temp_c":
			if v <= 120 {
				p.TempC = &v
			}
		case "footprint_mib":
			p.Footprint = &v
		}
	}
	return p
}
