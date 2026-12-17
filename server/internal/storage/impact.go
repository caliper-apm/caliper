package storage

import (
	"context"
	"errors"
	"time"

	"github.com/caliper-apm/caliper/server/internal/protocol"
)

// Bound analytical materialization. A partial result can change the ranking
// or turn a missing terminal into an apparent abandonment.
const MaxImpactRows = 100000

var ErrImpactScope = errors.New("too many action observations, narrow the date, version or entry filter")

type ImpactPoint struct {
	Rate    int
	At      int64
	Install string
	Payload protocol.CustomScenePayload
}
type ActionRow struct {
	ImpactPoint
	App, Platform, Env, Version, Build, Adapter, Scene, Policy string
}
type impactEntry struct {
	Key    rollupKey
	Points []ImpactPoint
}
type NetworkPoint struct {
	At, Calls, Failures int64
}
type networkEntry struct {
	Key    rollupKey
	Points []NetworkPoint
}
type WindowCounts struct {
	Total    int64 `json:"total"`
	Failures int64 `json:"failures"`
}

func (s *EmbeddedStore) QueryActions(ctx context.Context, f QueryFilter, after, until int64) ([]ActionRow, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	var out []ActionRow
	for key, points := range s.actions {
		if !matchesFilter(key, f) {
			continue
		}
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		for _, p := range points {
			if f.JourneyName != "" && p.Payload.JourneyName != f.JourneyName {
				continue
			}
			if p.At <= after || (until != 0 && p.At > until) {
				continue
			}
			if len(out) >= MaxImpactRows {
				return nil, ErrImpactScope
			}
			out = append(out, ActionRow{p, key.AppID, key.Platform, key.Env, key.AppVersion, key.BuildNumber, key.Adapter, key.Scene, key.PolicyID})
		}
	}
	return out, nil
}

// Keep event time rather than receipt time. Only two days of network windows
// are needed for live alerting and yesterday's corresponding interval.
func (s *EmbeddedStore) addNetworkPoint(k rollupKey, p NetworkPoint) {
	cutoff := time.Now().UTC().AddDate(0, 0, -2).Format("2006-01-02")
	if k.DayUTC < cutoff {
		return
	}
	if cutoff > s.lastNetworkDay {
		s.lastNetworkDay = cutoff
		for key := range s.recentNetwork {
			if key.DayUTC < cutoff {
				delete(s.recentNetwork, key)
			}
		}
	}
	s.recentNetwork[k] = append(s.recentNetwork[k], p)
}
func (s *EmbeddedStore) QueryNetworkWindow(ctx context.Context, f QueryFilter, after, until int64) (WindowCounts, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	var out WindowCounts
	for k, points := range s.recentNetwork {
		if !matchesFilter(k, f) {
			continue
		}
		if err := ctx.Err(); err != nil {
			return out, err
		}
		for _, p := range points {
			if p.At > after && p.At <= until {
				out.Total += p.Calls
				out.Failures += p.Failures
			}
		}
	}
	return out, nil
}

func (r AlertRule) ValidateWindow() error {
	if r.MetricID != "network_api_success_rate_pct" && r.MetricID != "journey_success_rate_pct" {
		if r.WindowMinutes != 0 || r.MinFailures != 0 || r.DelaySeconds != 0 || r.JourneyName != "" {
			return errors.New("window settings only apply to journey or network success")
		}
		return nil
	}
	if r.MetricID == "journey_success_rate_pct" && (r.JourneyName == "" || len(r.JourneyName) > 64) {
		return errors.New("journey_name required")
	}
	if r.WindowMinutes != 0 && r.WindowMinutes != 5 && r.WindowMinutes != 15 {
		return errors.New("use 5 or 15 minutes")
	}
	if r.MinFailures < 0 || r.DelaySeconds < 0 || r.DelaySeconds > 300 || r.Threshold < 0 || r.Threshold > 100 {
		return errors.New("invalid success rule threshold, delay or minimum failures")
	}
	return nil
}

// Match the ClickHouse detail TTL. Existing lifetime aggregates are kept
// independently. The wall clock, never an untrusted device timestamp, drives expiry.
func (s *EmbeddedStore) addAction(k rollupKey, p ImpactPoint) {
	today := time.Now().UTC()
	cutoff := today.AddDate(0, 0, -90).Format("2006-01-02")
	if k.DayUTC < cutoff {
		return
	}
	if cutoff > s.lastActionDay {
		s.lastActionDay = cutoff
		for key := range s.actions {
			if key.DayUTC < cutoff {
				delete(s.actions, key)
			}
		}
	}
	s.actions[k] = append(s.actions[k], p)
}
