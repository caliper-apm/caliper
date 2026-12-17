package main

import (
	"encoding/json"

	"github.com/caliper-apm/caliper/server/internal/protocol"
)

// One independent 20-minute observation per sampled installation. Reuse
// neither frame counts nor event RNG, so existing comparisons stay stable.
func powerExample(first protocol.Event, platform, adapter, version string, n int) protocol.Event {
	scene := "home_feed"
	if adapter == "react-native" {
		scene = "streaming_reader"
	} else if n%3 == 0 {
		scene = "media_gallery"
	}
	state := "foreground"
	if n%2 == 0 {
		state = "background"
	}
	regressed := version == "1.1.0"
	scale := 1.0 + float64(n%7)*0.04
	thermal := "nominal"
	temp := 33.0 + float64(n%4)
	cpu := 124000.0
	drop := 2.0
	network := int64(13000000)
	wake := int64(800)
	location := int64(0)
	if state == "background" {
		cpu = 8800
		drop = 0
		network = 340000
		if n%10 == 0 {
			drop = 1
		}
		if regressed {
			cpu = 89000
			drop = 1
			network = 9600000
			wake = 152000
			location = 94000
			if n%4 == 0 {
				drop = 2
			}
		}
	} else if regressed {
		cpu = 280000
		drop = 4
		network = 22100000
	}
	if regressed && (n%5 == 0 || (scene == "media_gallery" && n%3 == 0)) {
		thermal = "severe"
		if platform == "ios" {
			thermal = "serious"
		}
		temp = 43.5
	} else if n%7 == 0 {
		thermal = "critical"
		temp = 45
	}
	start := float64(88 - n%30)
	p := protocol.PowerWindow{WindowMS: 1200000, State: state, Source: "battery", Thermal: thermal, StartPct: &start, EndPct: floatPtr(start - drop), CPUMS: floatPtr(cpu * scale), NetworkBytes: &network, LocationMS: &location}
	if platform == "android" {
		p.TempC = &temp
		p.WakeMS = &wake
		p.ChargeUsed = floatPtr(drop * 45000)
	} else {
		p.Footprint = floatPtr(180 * scale)
	}
	if n%11 == 0 {
		p.Source = "external"
		p.EndPct = floatPtr(start + 2)
		p.ChargeUsed = nil
	}
	payload, _ := json.Marshal(p)
	return protocol.Event{EventID: "pwr-" + first.EventID, Kind: protocol.KindPowerWindow, OccurredAtMS: first.OccurredAtMS, ContractVersion: 1, PolicyID: first.PolicyID, Scene: scene, Payload: payload}
}

// These periods are independent of the scene windows. Their network and
// runtime counters must never contribute to the scene denominators.
func metricKitExample(first protocol.Event, version string, n int) protocol.Event {
	scale := 1 + float64(n%7)*0.04
	factor := 1.0
	if version == "1.1.0" {
		factor = 4
	}
	p := protocol.PowerWindow{WindowMS: 86400000, State: "system_report", Source: "unknown", Thermal: "unknown", MetricKit: map[string]*float64{
		"foreground_ms": floatPtr(1800000 * scale), "background_ms": floatPtr(240000 * factor * scale),
		"background_location_ms": floatPtr(12500 * factor * scale), "background_audio_ms": floatPtr(43000 * scale),
		"cpu_ms": floatPtr(180000 * factor * scale), "gpu_ms": floatPtr(72000 * scale),
		"wifi_bytes": floatPtr(float64(int64(75000000 * factor * scale))), "cellular_bytes": floatPtr(float64(int64(15000000 * factor * scale))),
	}}
	payload, _ := json.Marshal(p)
	return protocol.Event{EventID: "mx-" + first.EventID, Kind: protocol.KindPowerWindow, OccurredAtMS: first.OccurredAtMS, ContractVersion: 1, PolicyID: first.PolicyID, Scene: "metrickit", Payload: payload}
}
