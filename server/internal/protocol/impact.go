package protocol

import (
	"errors"
	"regexp"
)

// One observed physical transfer. The disposition is exclusive: a duplicate after
// exit must be assigned one reason only. Retry and cache are orthogonal counters.
type Transfer struct {
	Resource    string `json:"resource"`
	Bytes       *int64 `json:"wire_bytes,omitempty"`
	Disposition string `json:"disposition"`
	Retry       bool   `json:"retry,omitempty"`
	CacheHit    *bool  `json:"cache_hit,omitempty"`
}

var impactLabel = regexp.MustCompile(`^[A-Za-z][A-Za-z0-9_.-]{0,47}$`)

func validateImpact(p CustomScenePayload) error {
	if p.AttemptID != "" && (!reTraceID.MatchString(p.AttemptID) || p.AttemptID == zeroTraceID) {
		return errors.New("attempt_id must be a nonzero random 32-character hex identifier")
	}
	if p.Status == "started" && (p.AttemptID == "" || p.DurationMS != nil || p.FeedbackMS != nil || len(p.Transfers)+len(p.Stages) > 0 || p.ErrorCode != "") {
		return errors.New("started needs attempt_id and no terminal measurements")
	}
	if p.FeedbackMS != nil && (p.DurationMS == nil || !isFiniteNonNeg(*p.FeedbackMS) || *p.FeedbackMS > *p.DurationMS) {
		return errors.New("feedback_ms outside operation")
	}
	if p.BudgetMS < 0 || p.BudgetMS > 600000 {
		return errors.New("invalid budget_ms")
	}
	if (p.Experiment != "" || p.Variant != "") && (!impactLabel.MatchString(p.Experiment) || !impactLabel.MatchString(p.Variant)) {
		return errors.New("expected experiment and variant labels")
	}
	switch p.DeviceTier {
	case "", "low", "mid", "high":
	default:
		return errors.New("invalid device_tier")
	}
	switch p.NetworkQuality {
	case "", "weak", "normal", "offline":
	default:
		return errors.New("invalid network_quality")
	}
	if len(p.Transfers) > 16 {
		return errors.New("too many transfers")
	}
	for _, t := range p.Transfers {
		if !impactLabel.MatchString(t.Resource) || (t.Bytes != nil && (*t.Bytes < 0 || *t.Bytes > 1<<40)) {
			return errors.New("invalid resource label or byte count")
		}
		switch t.Disposition {
		case "used", "unused_prefetch", "duplicate", "after_exit", "failed_retry", "unknown":
		default:
			return errors.New("invalid disposition")
		}
		if t.CacheHit != nil && *t.CacheHit && (t.Bytes == nil || *t.Bytes != 0) {
			return errors.New("a local cache hit requires zero transfer bytes")
		}
	}
	return nil
}
