package protocol

import (
	"encoding/json"
	"testing"
)

func TestPowerBounds(t *testing.T) {
	for _, extra := range []string{
		`"battery_pct":101`, `"window_ms":86400001`, `"window_ms":-1`,
		`"battery_temp_c":130`, `"cpu_time_ms":-1`, `"cpu_time_ms":64001`,
		`"location_ms":1001`, `"wake_lock_ms":1002`, `"network_bytes":-1`,
		`"power_source":"mixed","charge_used_uah":0`, `"start_battery_pct":75`,
		`"state":"not_a_state"`, `"thermal_state":"unknown"`, `"window_ms":0,"network_bytes":0`,
	} {
		if _, err := decodePower(json.RawMessage(`{"state":"foreground","thermal_state":"light","window_ms":1000,"power_source":"battery",` + extra + `}`)); err == nil {
			t.Errorf("allowed %s", extra)
		}
	}
	p, err := decodePower(json.RawMessage(`{"state":"background","thermal_state":"unknown","window_ms":600000,"power_source":"battery","battery_temp_c":42,"start_battery_pct":0,"battery_pct":0,"cpu_time_ms":0}`))
	if err != nil || !p.Hot() || p.EndPct == nil || *p.EndPct != 0 {
		t.Fatalf("valid zero or heat lost: %+v, %v", p, err)
	}
}
