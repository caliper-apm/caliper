package analytics

import (
	"cmp"
	"context"
	"slices"
	"time"

	"github.com/caliper-apm/caliper/server/internal/contract"
	"github.com/caliper-apm/caliper/server/internal/protocol"
	"github.com/caliper-apm/caliper/server/internal/storage"
)

// Keep the release, entry, sampling policy and latency budget separate. The
// same action name in different contexts need not have comparable traffic.
type ActionScope struct {
	Rate    int    `json:"sample_rate_ppm"`
	App     string `json:"app"`
	Name    string `json:"name"`
	Scene   string `json:"scene"`
	Version string `json:"version"`
	Build   string `json:"build"`
	Policy  string `json:"policy"`
	Budget  int    `json:"budget_ms"`
}
type Outcomes struct {
	Confirmed         int      `json:"confirmed"`
	ExposedInstalls   int      `json:"exposed_installs,omitempty"`
	ConvertedInstalls int      `json:"converted_installs,omitempty"`
	Crossovers        int      `json:"crossovers,omitempty"`
	Started           int      `json:"started"`
	Matched           int      `json:"matched"`
	Completed         int      `json:"completed"`
	Success           int      `json:"success"`
	Failure           int      `json:"failure"`
	Timeout           int      `json:"timeout"`
	Cancelled         int      `json:"cancelled"`
	Timed             int      `json:"timed"`
	OnTime            int      `json:"on_time"`
	ExcessMS          float64  `json:"excess_ms"`
	FeedbackN         int      `json:"feedback_n"`
	FeedbackMS        float64  `json:"feedback_ms"`
	SuccessPct        *float64 `json:"success_pct"`
	Missing           string   `json:"missing_reason,omitempty"`
	Transfers         int      `json:"transfers"`
	Measured          int      `json:"measured"`
	Wire              int64    `json:"wire"`
	Waste             int64    `json:"waste"`
	Unknown           int64    `json:"unknown_bytes"`
}
type ResourceUse struct {
	Count      int              `json:"count"`
	Measured   int              `json:"measured"`
	Wire       int64            `json:"wire"`
	Waste      int64            `json:"waste"`
	Reasons    map[string]int64 `json:"reasons"`
	Retries    int              `json:"retries"`
	RetryBytes int64            `json:"retry_bytes"`
	CacheKnown int              `json:"cache_known"`
	Hits       int              `json:"hits"`
}
type ActionExample struct {
	At        int64                 `json:"at"`
	Status    string                `json:"status"`
	Duration  *float64              `json:"duration_ms"`
	Feedback  *float64              `json:"feedback_ms"`
	Error     string                `json:"error,omitempty"`
	Stages    []protocol.SceneStage `json:"stages,omitempty"`
	Transfers []protocol.Transfer   `json:"transfers,omitempty"`
	Network   string                `json:"network,omitempty"`
	Tier      string                `json:"tier,omitempty"`
	Variant   string                `json:"variant,omitempty"`
}
type ActionGroup struct {
	ActionScope
	Total    Outcomes `json:"total"`
	Installs int      `json:"installs"`
	Affected int      `json:"affected"`
	// Upper-inclusive milliseconds, then overflow and missing.
	Bands       [6]Outcomes                     `json:"bands"`
	Devices     map[string]*Outcomes            `json:"devices,omitempty"`
	Networks    map[string]*Outcomes            `json:"networks,omitempty"`
	Days        map[string]*Outcomes            `json:"days"`
	Experiments map[string]map[string]*Outcomes `json:"experiments,omitempty"`
	Resources   map[string]*ResourceUse         `json:"resources,omitempty"`
	Examples    []ActionExample                 `json:"examples,omitempty"`
}
type ActionReport struct {
	Groups  []*ActionGroup `json:"groups"`
	Missing string         `json:"missing_reason,omitempty"`
}

type attemptKey struct {
	App, Platform, Env, Install, Adapter, ID string
	Scope                                    ActionScope
}
type attempt struct{ start, end *storage.ActionRow }

func scope(r *storage.ActionRow) ActionScope {
	return ActionScope{r.Rate, r.App, r.Payload.JourneyName, r.Scene, r.Version, r.Build, r.Policy, r.Payload.BudgetMS}
}

// The first terminal wins even if envelopes arrive out of order. A terminal
// without a recorded start is still evidence, never an inferred start.
func attempts(rows []storage.ActionRow) []attempt {
	indexes := map[attemptKey]int{}
	var out []attempt
	for i := range rows {
		r := &rows[i]
		id := r.Payload.AttemptID
		if id == "" {
			out = append(out, attempt{end: r})
			continue
		}
		k := attemptKey{r.App, r.Platform, r.Env, r.Install, r.Adapter, id, scope(r)}
		idx, ok := indexes[k]
		if !ok {
			idx = len(out)
			indexes[k] = idx
			out = append(out, attempt{})
		}
		a := &out[idx]
		ptr := &a.end
		if r.Payload.Status == "started" {
			ptr = &a.start
		}
		if *ptr == nil || r.At < (*ptr).At {
			*ptr = r
		}
	}
	return out
}
func wasted(t protocol.Transfer) bool {
	return t.Disposition != "used" && t.Disposition != "unknown"
}
func (o *Outcomes) add(a attempt) {
	if a.start != nil {
		o.Started++
		if a.end != nil {
			o.Matched++
			if a.end.Payload.Status == "success" {
				o.Confirmed++
			}
		}
	}
	if a.end == nil {
		return
	}
	p := a.end.Payload
	o.Completed++
	switch p.Status {
	case "success":
		o.Success++
	case "failure":
		o.Failure++
	case "cancelled":
		o.Cancelled++
	case "timeout":
		o.Timeout++
	}
	if p.DurationMS != nil {
		o.Timed++
		if p.BudgetMS > 0 {
			o.ExcessMS += max(0, *p.DurationMS-float64(p.BudgetMS))
			if p.Status == "success" && *p.DurationMS <= float64(p.BudgetMS) {
				o.OnTime++
			}
		}
	}
	if p.FeedbackMS != nil {
		o.FeedbackN++
		o.FeedbackMS += *p.FeedbackMS
	}
	for _, t := range p.Transfers {
		o.Transfers++
		if t.Bytes == nil {
			continue
		}
		o.Measured++
		o.Wire += *t.Bytes
		if wasted(t) {
			o.Waste += *t.Bytes
		}
		if t.Disposition == "unknown" {
			o.Unknown += *t.Bytes
		}
	}
}
func (o *Outcomes) finish() {
	switch {
	case o.Completed == 0:
		o.Missing = contract.MissingNoObservations
	case o.Completed < contract.DefaultDisplayMinSamples:
		o.Missing = contract.MissingInsufficientSamples
	default:
		v := 100 * float64(o.Success) / float64(o.Completed)
		o.SuccessPct = &v
	}
}
func addGroup(m map[string]*Outcomes, key string, a attempt) {
	if key == "" {
		key = "unknown"
	}
	if m[key] == nil {
		m[key] = &Outcomes{}
	}
	m[key].add(a)
}
func (g *ActionGroup) record(a attempt) {
	r := a.end
	if r == nil {
		r = a.start
	}
	p := r.Payload
	g.Total.add(a)
	addGroup(g.Devices, p.DeviceTier, a)
	addGroup(g.Networks, p.NetworkQuality, a)
	addGroup(g.Days, time.UnixMilli(r.At).UTC().Format("2006-01-02"), a)
	// Assignment belongs to the start even when a later client label changed.
	if a.start != nil {
		p.Experiment = a.start.Payload.Experiment
		p.Variant = a.start.Payload.Variant
	}
	if p.Experiment != "" {
		if g.Experiments[p.Experiment] == nil {
			g.Experiments[p.Experiment] = map[string]*Outcomes{}
		}
		addGroup(g.Experiments[p.Experiment], p.Variant, a)
	}
	if a.end == nil {
		return
	}
	band := 5
	if p.DurationMS != nil {
		band = 0
		for _, t := range []float64{300, 1000, 2000, 5000} {
			if *p.DurationMS > t {
				band++
			}
		}
	}
	g.Bands[band].add(attempt{end: r})
	for _, t := range p.Transfers {
		res := g.Resources[t.Resource]
		if res == nil {
			res = &ResourceUse{Reasons: map[string]int64{}}
			g.Resources[t.Resource] = res
		}
		res.Count++
		if t.Retry {
			res.Retries++
		}
		if t.CacheHit != nil {
			res.CacheKnown++
			if *t.CacheHit {
				res.Hits++
			}
		}
		if t.Bytes != nil {
			res.Measured++
			res.Wire += *t.Bytes
			res.Reasons[t.Disposition] += *t.Bytes
			if wasted(t) {
				res.Waste += *t.Bytes
			}
			if t.Retry {
				res.RetryBytes += *t.Bytes
			}
		}
	}
	// Keep a bounded set of slow examples, prioritizing failures. Never expose the install or attempt identifier in analytics.
	ex := ActionExample{r.At, p.Status, p.DurationMS, p.FeedbackMS, p.ErrorCode, p.Stages, p.Transfers, p.NetworkQuality, p.DeviceTier, p.Variant}
	g.Examples = append(g.Examples, ex)
	slices.SortFunc(g.Examples, func(a, b ActionExample) int {
		if a.Status == "success" && b.Status != "success" {
			return 1
		}
		if b.Status == "success" && a.Status != "success" {
			return -1
		}
		if a.Duration != nil && b.Duration == nil {
			return -1
		}
		if a.Duration == nil && b.Duration != nil {
			return 1
		}
		if a.Duration != nil && *a.Duration != *b.Duration {
			return cmp.Compare(*b.Duration, *a.Duration)
		}
		return cmp.Compare(b.At, a.At)
	})
	if len(g.Examples) > 3 {
		g.Examples = g.Examples[:3]
	}
}

func (e *Engine) Actions(ctx context.Context, f storage.QueryFilter) (ActionReport, error) {
	rows, err := e.store.QueryActions(ctx, f, 0, 0)
	if err != nil {
		return ActionReport{}, err
	}
	groups := map[ActionScope]*ActionGroup{}
	type audience struct {
		group   *ActionGroup
		install string
	}
	seen := map[audience]bool{}
	type assignment struct {
		audience
		test string
	}
	type exposure struct {
		variant          string
		converted, mixed bool
	}
	assignments := map[assignment]exposure{}
	out := ActionReport{Groups: []*ActionGroup{}}
	for _, a := range attempts(rows) {
		r := a.end
		if r == nil {
			r = a.start
		}
		k := scope(r)
		g := groups[k]
		if g == nil {
			g = &ActionGroup{ActionScope: k, Days: map[string]*Outcomes{}, Devices: map[string]*Outcomes{}, Networks: map[string]*Outcomes{}, Experiments: map[string]map[string]*Outcomes{}, Resources: map[string]*ResourceUse{}}
			groups[k] = g
			out.Groups = append(out.Groups, g)
		}
		if a.end != nil && r.Install != "" {
			u := audience{g, r.Install}
			was, exists := seen[u]
			if !exists {
				g.Installs++
			}
			bad := r.Payload.Status != "success" || (k.Budget > 0 && r.Payload.DurationMS != nil && *r.Payload.DurationMS > float64(k.Budget))
			if bad && !was {
				g.Affected++
			}
			seen[u] = was || bad
		}
		g.record(a)
		if a.start != nil && a.start.Payload.Experiment != "" {
			p := a.start.Payload
			id := assignment{audience{g, r.Install}, p.Experiment}
			visit, exists := assignments[id]
			if !exists {
				visit.variant = p.Variant
			}
			visit.mixed = visit.mixed || p.Variant != visit.variant || (a.end != nil && (r.Payload.Experiment != p.Experiment || r.Payload.Variant != p.Variant))
			visit.converted = visit.converted || a.end != nil && r.Payload.Status == "success"
			assignments[id] = visit
		}
	}
	// Count an installation once for each experiment. A device observed on
	// both sides cannot be counted as an independent member of either arm.
	for id, ex := range assignments {
		buckets := id.group.Experiments[id.test]
		if ex.mixed {
			for _, bucket := range buckets {
				bucket.Crossovers++
			}
			continue
		}
		if b := buckets[ex.variant]; b != nil {
			b.ExposedInstalls++
			if ex.converted {
				b.ConvertedInstalls++
			}
		}
	}
	for _, g := range out.Groups {
		g.Total.finish()
		for i := range g.Bands {
			g.Bands[i].finish()
		}
		for _, m := range []map[string]*Outcomes{g.Days, g.Devices, g.Networks} {
			for _, v := range m {
				v.finish()
			}
		}
		for _, m := range g.Experiments {
			for _, v := range m {
				v.finish()
			}
		}
	}
	if len(out.Groups) == 0 {
		out.Missing = contract.MissingNoObservations
	}
	slices.SortFunc(out.Groups, func(a, b *ActionGroup) int {
		return cmp.Or(cmp.Compare(b.Affected, a.Affected), cmp.Compare(b.Total.Waste, a.Total.Waste), cmp.Compare(a.App, b.App), cmp.Compare(a.Name, b.Name), cmp.Compare(a.Scene, b.Scene), cmp.Compare(a.Version, b.Version), cmp.Compare(a.Build, b.Build), cmp.Compare(a.Policy, b.Policy), cmp.Compare(a.Budget, b.Budget), cmp.Compare(a.Rate, b.Rate))
	})
	return out, nil
}

func (e *Engine) JourneyWindow(ctx context.Context, f storage.QueryFilter, name string, after, until int64) (storage.WindowCounts, error) {
	var c storage.WindowCounts
	f.JourneyName = name
	rows, err := e.store.QueryActions(ctx, f, after, until)
	if err != nil {
		return c, err
	}
	for _, a := range attempts(rows) {
		if a.end == nil || a.end.Payload.JourneyName != name {
			continue
		}
		c.Total++
		if a.end.Payload.Status != "success" {
			c.Failures++
		}
	}
	return c, nil
}
