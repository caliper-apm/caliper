package clickhouse

import (
	"context"
	"encoding/json"
	"fmt"

	"github.com/caliper-apm/caliper/server/internal/storage"
)

func (s *Store) QueryActions(ctx context.Context, f storage.QueryFilter, after, until int64) ([]storage.ActionRow, error) {
	where := buildWhereClause(f, true, false)
	if f.JourneyName != "" {
		where += " AND journey_name = " + quoteSQLString(f.JourneyName)
	}
	if until != 0 {
		where += fmt.Sprintf(" AND occurred_at_ms > %d AND occurred_at_ms <= %d", after, until)
	}
	q := fmt.Sprintf(`SELECT app_id AS app,platform,env,app_version AS version,build_number AS build,adapter,scene,policy_id AS policy,action_rate AS rate,action_json AS payload,install_hash AS install,occurred_at_ms AS ts
 FROM %s.caliper_custom_scene_events FINAL WHERE %s AND action_json != '' AND journey_name!='device_thermal_state'
 LIMIT %d FORMAT JSON`, s.database, where, storage.MaxImpactRows+1)
	var r chJSONResp[struct {
		App, Platform, Env, Version, Build, Adapter, Scene, Policy, Payload, Install string
		Rate                                                                         int
		TS                                                                           flexInt64
	}]
	if err := s.queryJSON(ctx, q, &r); err != nil {
		return nil, err
	}
	if len(r.Data) > storage.MaxImpactRows {
		return nil, storage.ErrImpactScope
	}
	out := make([]storage.ActionRow, 0, len(r.Data))
	for _, v := range r.Data {
		row := storage.ActionRow{App: v.App, Platform: v.Platform, Env: v.Env, Version: v.Version, Build: v.Build, Adapter: v.Adapter, Scene: v.Scene, Policy: v.Policy}
		row.Rate = v.Rate
		row.At = int64(v.TS)
		row.Install = v.Install
		if err := json.Unmarshal([]byte(v.Payload), &row.Payload); err != nil {
			return nil, err
		}
		out = append(out, row)
	}
	return out, nil
}

func (s *Store) QueryNetworkWindow(ctx context.Context, f storage.QueryFilter, after, until int64) (storage.WindowCounts, error) {
	q := fmt.Sprintf(`SELECT sum(call_count) AS total, sum(fail_http+fail_business+fail_parse+fail_network+fail_timeout) AS failures
 FROM %s.caliper_network_summary_events FINAL WHERE %s AND occurred_at_ms > %d AND occurred_at_ms <= %d FORMAT JSON`, s.database, buildWhereClause(f, true, false), after, until)
	var r chJSONResp[struct{ Total, Failures flexInt64 }]
	var out storage.WindowCounts
	if err := s.queryJSON(ctx, q, &r); err != nil {
		return out, err
	}
	if len(r.Data) > 0 {
		out.Total = int64(r.Data[0].Total)
		out.Failures = int64(r.Data[0].Failures)
	}
	return out, nil
}
