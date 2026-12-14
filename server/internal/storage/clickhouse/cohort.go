package clickhouse

import (
	"context"
	"fmt"
	"strings"

	"github.com/caliper-apm/caliper/server/internal/storage"
)

// QueryCohorts unions install hashes on the server, never returning identifiers.
// The short timeline TTL is intentional. The gate cross-checks totals with the
// longer-lived rollups so expired or partially migrated evidence cannot pass.
func (s *Store) QueryCohorts(ctx context.Context, f storage.QueryFilter) (storage.Cohorts, error) {
	where := buildWhereClause(f, false, false)
	if f.Scene != "" {
		where += " AND gate_scene = " + quoteSQLString(f.Scene)
	}
	signals := []string{"startup", "fluency", "resources", "network", "ttfd", "incomplete_screen", "fatal", "anr", "hang"}
	var distinct, obs []string
	for _, sig := range signals {
		distinct = append(distinct, "uniqExactIf(install_hash, gate_signal = '"+sig+"')")
		obs = append(obs, "sumIf(gate_n, gate_signal = '"+sig+"')")
	}
	extraCols, extraSets := "", ""
	if f.GateBreakdown {
		extraCols = "device_model, gate_fingerprint, 1-grouping(device_model) AS is_model, 1-grouping(gate_fingerprint) AS is_issue, "
		extraSets = ", (device_model), (gate_fingerprint)"
	}
	q := fmt.Sprintf(`
SELECT %sgrouping(gate_scene) AS total, gate_scene, uniqExact(install_hash) AS installs,
    any(app_id) AS app, any(build_number) AS build, any(policy_id) AS policy,
    any(contract_version) AS ver, any(sample_rate_ppm) AS rate,
    uniqExact(tuple(app_id,build_number,policy_id,contract_version,sample_rate_ppm)) AS variants,
    [%s] AS counts, [%s] AS observations
FROM %s.caliper_session_timeline FINAL
WHERE %s GROUP BY GROUPING SETS ((gate_scene), ()%s) FORMAT JSON`, extraCols,
		strings.Join(distinct, ","), strings.Join(obs, ","), s.database, where, extraSets)
	var resp chJSONResp[struct {
		Total, Installs, Variants flexInt64
		IsModel                   flexInt64 `json:"is_model"`
		IsIssue                   flexInt64 `json:"is_issue"`
		Model                     string    `json:"device_model"`
		Issue                     string    `json:"gate_fingerprint"`
		Scene                     string    `json:"gate_scene"`
		App, Build, Policy        string
		Ver, Rate                 int
		Counts, Observations      []flexInt64
	}]
	if err := s.queryJSON(ctx, q, &resp); err != nil {
		return storage.Cohorts{}, err
	}
	out := storage.Cohorts{Models: map[string]int64{}, FatalIssues: map[string]int64{}, Scenes: map[string]storage.Cohort{}}
	for _, r := range resp.Data {
		if r.IsModel == 1 {
			if r.Model != "" {
				out.Models[r.Model] = int64(r.Installs)
			}
			continue
		}
		if r.IsIssue == 1 {
			if r.Issue != "" {
				out.FatalIssues[r.Issue] = int64(r.Installs)
			}
			continue
		}
		if len(r.Counts) != len(signals) || len(r.Observations) != len(signals) {
			return storage.Cohorts{}, fmt.Errorf("invalid gate evidence row")
		}
		c := storage.Cohort{Installs: int64(r.Installs), AppID: r.App, Build: r.Build, Policy: r.Policy, Contract: r.Ver, Rate: r.Rate, Mixed: r.Variants > 1,
			Distinct: map[string]int64{"all": int64(r.Installs)}, Observations: map[string]int64{}}
		for i, key := range signals {
			c.Distinct[key] = int64(r.Counts[i])
			c.Observations[key] = int64(r.Observations[i])
		}
		if c.Mixed {
			c.AppID, c.Build, c.Policy, c.Contract, c.Rate = "", "", "", 0, 0
		}
		if r.Total == 1 {
			out.Total = c
		} else {
			out.Scenes[r.Scene] = c
		}
	}
	return out, nil
}
