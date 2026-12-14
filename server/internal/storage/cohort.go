package storage

import (
	"context"
	"strings"

	"github.com/caliper-apm/caliper/server/internal/protocol"
)

// GateSignal describes the denominator contributed by a validated event. Install
// counts must never be inferred from the number of windows, frames or calls.
func GateSignal(e protocol.Event, parsed any) (scene, signal string, observations int64) {
	scene = e.Scene
	if scene == "" {
		scene = "unknown"
	}
	switch p := parsed.(type) {
	case protocol.StartupPayload:
		if p.EffectiveLaunchType() == "cold" && p.Result == "success" {
			return scene, "startup", 1
		}
	case protocol.ResourceWindowPayload:
		return scene, "resources", 1
	case protocol.NetworkSummaryPayload:
		if p.CallCount > 0 {
			return scene, "network", p.CallCount
		}
	case protocol.FluencyWindowPayload:
		if p.FrameCount > 0 {
			return scene, "fluency", 1
		}
	case protocol.ScreenLoadPayload:
		scene = p.ScreenName
		if p.Result == "success" && p.TTFDMS != nil {
			return scene, "ttfd", 1
		}
		return scene, "incomplete_screen", 1
	case protocol.StabilityPayload:
		if e.Kind == protocol.KindCrash && p.Fatal {
			return scene, "fatal", 1
		}
		if e.Kind == protocol.KindANR {
			switch {
			case p.ExceptionType == "WatchdogHang", p.ExceptionType == "LOOPER_SLOW_DISPATCH",
				p.ExceptionType == "SIGQUIT", p.ExceptionType == "ANR_SIGQUIT", strings.HasPrefix(p.ExceptionType, "ExternalLag_"):
				return scene, "hang", 1
			}
			return scene, "anr", 1
		}
	}
	return scene, "", 0
}

// Cohort only exposes cardinalities. Install identifiers stay in the store.
type Cohort struct {
	Installs     int64            `json:"installs"`
	Distinct     map[string]int64 `json:"distinct_installs"`
	Observations map[string]int64 `json:"observations"`
	AppID        string           `json:"app_id"`
	Build        string           `json:"build_number"`
	Policy       string           `json:"policy_id"`
	Contract     int              `json:"contract_version"`
	Rate         int              `json:"sample_rate_ppm"`
	Mixed        bool             `json:"mixed_metadata"`
}

type Cohorts struct {
	Total  Cohort
	Scenes map[string]Cohort
	// Used only inside the gate. Never expose raw device or issue keys in reports.
	Models, FatalIssues map[string]int64
}

type cohortKey struct {
	Scope                    rollupKey
	Contract, Rate           int
	Signal, FatalFingerprint string
}
type cohortBucket struct {
	Key          cohortKey
	Installs     map[string]bool
	Observations int64
}

func (s *EmbeddedStore) indexCohort(k rollupKey, hash string, e protocol.Event, parsed any) {
	scene, signal, n := GateSignal(e, parsed)
	k.Scene = scene
	key := cohortKey{Scope: k, Contract: e.ContractVersion, Rate: e.SampleRatePPM, Signal: signal}
	if signal == "fatal" {
		key.FatalFingerprint = parsed.(protocol.StabilityPayload).Fingerprint
	}
	if s.cohorts == nil {
		s.cohorts = make(map[cohortKey]*cohortBucket)
	}
	row := s.cohorts[key]
	if row == nil {
		row = &cohortBucket{Key: key, Installs: make(map[string]bool)}
		s.cohorts[key] = row
	}
	row.Installs[hash] = true
	row.Observations += n
}

type cohortBuilder struct {
	Cohort
	sets map[string]map[string]bool
}

func (b *cohortBuilder) add(v *cohortBucket) {
	k := v.Key
	if b.sets == nil {
		b.sets = make(map[string]map[string]bool)
		b.Cohort = Cohort{AppID: k.Scope.AppID, Build: k.Scope.BuildNumber, Policy: k.Scope.PolicyID, Contract: k.Contract, Rate: k.Rate,
			Distinct: map[string]int64{}, Observations: map[string]int64{}}
	}
	if b.AppID != k.Scope.AppID || b.Build != k.Scope.BuildNumber || b.Policy != k.Scope.PolicyID || b.Contract != k.Contract || b.Rate != k.Rate {
		b.Mixed = true
		b.AppID, b.Build, b.Policy, b.Contract, b.Rate = "", "", "", 0, 0
	}
	for _, name := range []string{"all", k.Signal} {
		if name == "" {
			continue
		}
		if b.sets[name] == nil {
			b.sets[name] = make(map[string]bool)
		}
		for hash := range v.Installs {
			b.sets[name][hash] = true
		}
		b.Distinct[name] = int64(len(b.sets[name]))
	}
	b.Installs = b.Distinct["all"]
	if k.Signal != "" {
		b.Observations[k.Signal] += v.Observations
	}
}

// Calculate the union across days and scenes rather than adding daily counts.
func (s *EmbeddedStore) QueryCohorts(ctx context.Context, f QueryFilter) (Cohorts, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	var total cohortBuilder
	models, issues := map[string]map[string]bool{}, map[string]map[string]bool{}
	add := func(dst map[string]map[string]bool, key string, installs map[string]bool) {
		if key == "" {
			return
		}
		if dst[key] == nil {
			dst[key] = map[string]bool{}
		}
		for id := range installs {
			dst[key][id] = true
		}
	}
	scenes := make(map[string]*cohortBuilder)
	for key, bucket := range s.cohorts {
		if err := ctx.Err(); err != nil {
			return Cohorts{}, err
		}
		if !matchesFilter(key.Scope, f) {
			continue
		}
		total.add(bucket)
		if f.GateBreakdown {
			add(models, key.Scope.DeviceModel, bucket.Installs)
			add(issues, key.FatalFingerprint, bucket.Installs)
		}
		name := key.Scope.Scene
		if scenes[name] == nil {
			scenes[name] = new(cohortBuilder)
		}
		scenes[name].add(bucket)
	}
	out := Cohorts{Total: total.Cohort, Scenes: make(map[string]Cohort, len(scenes))}
	for scene, b := range scenes {
		out.Scenes[scene] = b.Cohort
	}
	out.Models, out.FatalIssues = map[string]int64{}, map[string]int64{}
	for k, v := range models {
		out.Models[k] = int64(len(v))
	}
	for k, v := range issues {
		out.FatalIssues[k] = int64(len(v))
	}
	return out, nil
}
