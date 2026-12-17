package main

import (
	"crypto/sha256"
	"encoding/json"
	"fmt"

	"github.com/caliper-apm/caliper/server/internal/protocol"
)

// The same media action has two entry points and two prefetch treatments.
// Draw from an independent deterministic stream so historical fixtures stay stable.
func actionExample(first protocol.Event, version string, tier deviceTier) []protocol.Event {
	h := sha256.Sum256([]byte(first.EventID))
	variant, scene, device, network := "adaptive", "home_feed", "mid", "normal"
	if h[0]%2 == 0 {
		variant = "eager"
	}
	if h[1]%3 == 0 {
		scene = "media_gallery"
	}
	if tier.startupScale > 1 {
		device = "low"
	} else if tier.startupScale < 1 {
		device = "high"
	}
	if h[2]%3 == 0 {
		network = "weak"
	}
	p := protocol.CustomScenePayload{JourneyName: "open_media", AttemptID: fmt.Sprintf("%x", h[:16]), BudgetMS: 1500, Experiment: "prefetch", Variant: variant, DeviceTier: device, NetworkQuality: network, Status: "started"}
	event := func(phase string, at int64) protocol.Event {
		payload, _ := json.Marshal(p)
		return protocol.Event{EventID: phase + "-" + first.EventID, Kind: protocol.KindCustomScene, OccurredAtMS: at, ContractVersion: 1, PolicyID: first.PolicyID, SampleRatePPM: 1000000, Scene: scene, Payload: payload}
	}
	regressed := version == "1.1.0" && scene == "home_feed"
	eager := variant == "eager"
	delay := float64(150 + int(h[3])*2)
	if network == "weak" {
		delay += 540
	}
	if regressed {
		delay += 310
		if eager {
			delay += 1020
		}
	}
	decode := float64(50+int(h[4])%75) * tier.startupScale
	if regressed && device == "low" {
		decode += 710
	}
	feedback := float64(36 + h[5]%40)
	duration := feedback + decode + delay
	status := "success"
	if h[6]%41 == 0 {
		status = "failure"
	}
	if duration > 1500 && h[7]%3 != 0 {
		status = "cancelled"
		if h[8]%3 == 0 {
			status = "timeout"
		}
	}
	start := event("begin", first.OccurredAtMS-int64(duration))
	if h[9]%61 == 0 {
		return []protocol.Event{start}
	}
	p.Status = status
	p.FeedbackMS = &feedback
	p.DurationMS = &duration
	p.Stages = []protocol.SceneStage{{Name: "first_feedback", DurationMS: feedback}, {Name: "fetch", DurationMS: delay}, {Name: "decode", DurationMS: decode}}
	if status == "timeout" {
		p.ErrorCode = "fetch_deadline"
	} else if status == "failure" {
		p.ErrorCode = "bad_media"
	}
	add := func(resource string, n int64, reason string, retry, hit bool) {
		p.Transfers = append(p.Transfers, protocol.Transfer{Resource: resource, Bytes: &n, Disposition: reason, Retry: retry, CacheHit: &hit})
	}
	if status == "timeout" || h[10]%9 == 0 {
		add("manifest", 18320, "failed_retry", false, false)
		add("manifest", 24560, "used", true, false)
	}
	if h[11]%5 == 0 {
		add("cover", 0, "used", false, true)
	} else {
		add("cover", 126480, "used", false, false)
	}
	if status == "cancelled" {
		add("segment", 310000, "after_exit", false, false)
	} else {
		add("segment", 512000, "used", false, false)
	}
	if eager || h[12]%5 == 0 {
		size := int64(148000)
		if regressed && eager {
			size = 1890000
		}
		if h[13]%3 == 0 {
			add("next_clip", size, "used", false, false)
		} else {
			add("next_clip", size, "unused_prefetch", false, false)
		}
	}
	if regressed && h[14]%3 == 0 {
		add("cover", 126480, "duplicate", false, false)
	}
	return []protocol.Event{start, event("end", first.OccurredAtMS)}
}
