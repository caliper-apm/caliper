package clickhouse

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/caliper-apm/caliper/server/internal/protocol"
	"github.com/caliper-apm/caliper/server/internal/storage"
)

// QueryScreenLoads aggregates Zero-Lie TTID/TTFD distributions per screen.
func (s *Store) QueryScreenLoads(ctx context.Context, f storage.QueryFilter) ([]storage.ScreenLoadAggregate, error) {
	sub := f
	sub.Scene = ""
	where := buildWhereClause(sub, false, false)
	if f.Scene != "" {
		where += " AND screen_name = " + quoteSQLString(f.Scene)
	}
	q := fmt.Sprintf(`
SELECT
    screen_name,
    count() AS total_count,
    countIf(result = 'success') AS success_count,
    countIf(result = 'aborted') AS aborted_count,
    countIf(result = 'timeout') AS timeout_count,
    sumForEach(ttid_buckets) AS ttid_buckets,
    sumMapIf(map(ttid_sketch_bin, toUInt64(1)), ttid_sketch_bin != -2147483648) AS ttid_sketch_bins,
    countIf(has_ttfd = 1) AS ttfd_count,
    sumForEach(ttfd_buckets) AS ttfd_buckets,
    sumMapIf(map(ttfd_sketch_bin, toUInt64(1)), ttfd_sketch_bin != -2147483648) AS ttfd_sketch_bins
FROM %s.caliper_screen_load_events FINAL
WHERE %s
GROUP BY screen_name
ORDER BY total_count DESC
LIMIT 200 FORMAT JSON`, s.database, where)

	var resp chJSONResp[struct {
		ScreenName     string               `json:"screen_name"`
		TotalCount     flexInt64            `json:"total_count"`
		SuccessCount   flexInt64            `json:"success_count"`
		AbortedCount   flexInt64            `json:"aborted_count"`
		TimeoutCount   flexInt64            `json:"timeout_count"`
		TTIDBuckets    []flexInt64          `json:"ttid_buckets"`
		TTIDSketchBins map[string]flexInt64 `json:"ttid_sketch_bins"`
		TTFDCount      flexInt64            `json:"ttfd_count"`
		TTFDBuckets    []flexInt64          `json:"ttfd_buckets"`
		TTFDSketchBins map[string]flexInt64 `json:"ttfd_sketch_bins"`
	}]
	if err := s.queryJSON(ctx, q, &resp); err != nil {
		return nil, err
	}
	out := make([]storage.ScreenLoadAggregate, 0, len(resp.Data))
	for _, r := range resp.Data {
		out = append(out, storage.ScreenLoadAggregate{
			ScreenName:   r.ScreenName,
			TotalCount:   int64(r.TotalCount),
			SuccessCount: int64(r.SuccessCount),
			AbortedCount: int64(r.AbortedCount),
			TimeoutCount: int64(r.TimeoutCount),
			TTIDHist:     toHistogram(r.TTIDBuckets),
			TTIDSketch:   toDDSketch(r.TTIDSketchBins),
			TTFDCount:    int64(r.TTFDCount),
			TTFDHist:     toHistogram(r.TTFDBuckets),
			TTFDSketch:   toDDSketch(r.TTFDSketchBins),
			PolicyIDs:    map[string]struct{}{},
		})
	}
	return out, nil
}

func scopeConds(f storage.QueryFilter) []string {
	conds := []string{"1 = 1"}
	if f.AppID != "" {
		conds = append(conds, "app_id = "+quoteSQLString(f.AppID))
	}
	if f.Platform != "" {
		conds = append(conds, "platform = "+quoteSQLString(f.Platform))
	}
	if f.Env != "" {
		conds = append(conds, "env = "+quoteSQLString(f.Env))
	}
	return conds
}

// QuerySpanMetrics aggregates Zero-Lie duration distributions and status counts per span name.
func (s *Store) QuerySpanMetrics(ctx context.Context, f storage.QueryFilter, limit int) ([]storage.SpanMetricAggregate, error) {
	if limit <= 0 {
		limit = 100
	}
	if limit > 200 {
		limit = 200
	}
	where := buildWhereClause(f, true, false)
	q := fmt.Sprintf(`
SELECT
    name,
    count() AS total_count,
    countIf(parent_span_id = '') AS root_count,
    countIf(status = 'ok') AS ok_count,
    countIf(status = 'error') AS error_count,
    countIf(status = 'cancelled') AS cancelled_count,
    sumForEach(duration_buckets) AS duration_buckets,
    sumMapIf(map(duration_sketch_bin, toUInt64(1)), duration_sketch_bin != -2147483648) AS duration_sketch_bins
FROM %s.caliper_spans FINAL
WHERE %s
GROUP BY name
ORDER BY total_count DESC, name ASC
LIMIT %d
FORMAT JSON`, s.database, where, limit)

	var resp chJSONResp[struct {
		Name               string               `json:"name"`
		TotalCount         flexInt64            `json:"total_count"`
		RootCount          flexInt64            `json:"root_count"`
		OkCount            flexInt64            `json:"ok_count"`
		ErrorCount         flexInt64            `json:"error_count"`
		CancelledCount     flexInt64            `json:"cancelled_count"`
		DurationBuckets    []flexInt64          `json:"duration_buckets"`
		DurationSketchBins map[string]flexInt64 `json:"duration_sketch_bins"`
	}]
	if err := s.queryJSON(ctx, q, &resp); err != nil {
		return nil, err
	}
	out := make([]storage.SpanMetricAggregate, 0, len(resp.Data))
	for _, r := range resp.Data {
		out = append(out, storage.SpanMetricAggregate{
			Name:           r.Name,
			TotalCount:     int64(r.TotalCount),
			RootCount:      int64(r.RootCount),
			OkCount:        int64(r.OkCount),
			ErrorCount:     int64(r.ErrorCount),
			CancelledCount: int64(r.CancelledCount),
			DurationHist:   toHistogram(r.DurationBuckets),
			DurationSketch: toDDSketch(r.DurationSketchBins),
		})
	}
	return out, nil
}

// QueryRecentTraces summarizes recent generic span traces ordered by newest start time.
func (s *Store) QueryRecentTraces(ctx context.Context, f storage.QueryFilter, limit int) ([]storage.TraceSummary, error) {
	if limit <= 0 {
		limit = 50
	}
	if limit > 200 {
		limit = 200
	}
	conds := scopeConds(f)
	if f.AppVersion != "" {
		conds = append(conds, "app_version = "+quoteSQLString(f.AppVersion))
	}
	if f.Adapter != "" {
		conds = append(conds, "adapter = "+quoteSQLString(f.Adapter))
	}
	if f.Scene != "" {
		conds = append(conds, "scene = "+quoteSQLString(f.Scene))
	}
	q := fmt.Sprintf(`
SELECT
    trace_id,
    if(argMinIf(name, start_time_ms, parent_span_id = '') != '', argMinIf(name, start_time_ms, parent_span_id = ''), argMin(name, start_time_ms)) AS root_name,
    any(app_id) AS app_id,
    any(platform) AS platform,
    any(env) AS env,
    any(app_version) AS app_version,
    any(adapter) AS adapter,
    any(scene) AS scene,
    anyIf(session_id, session_id != '') AS session_id,
    min(start_time_ms) AS start_time_ms,
    max(toFloat64(start_time_ms) + duration_ms) - toFloat64(min(start_time_ms)) AS total_duration_ms,
    count() AS span_count,
    countIf(status = 'error') AS error_count
FROM %s.caliper_spans FINAL
WHERE %s
GROUP BY trace_id
ORDER BY start_time_ms DESC, trace_id ASC
LIMIT %d
FORMAT JSON`, s.database, strings.Join(conds, " AND "), limit)

	var resp chJSONResp[struct {
		TraceID         string    `json:"trace_id"`
		RootName        string    `json:"root_name"`
		AppID           string    `json:"app_id"`
		Platform        string    `json:"platform"`
		Env             string    `json:"env"`
		AppVersion      string    `json:"app_version"`
		Adapter         string    `json:"adapter"`
		Scene           string    `json:"scene"`
		SessionID       string    `json:"session_id"`
		StartTimeMS     flexInt64 `json:"start_time_ms"`
		TotalDurationMS float64   `json:"total_duration_ms"`
		SpanCount       flexInt64 `json:"span_count"`
		ErrorCount      flexInt64 `json:"error_count"`
	}]
	if err := s.queryJSON(ctx, q, &resp); err != nil {
		return nil, err
	}
	out := make([]storage.TraceSummary, 0, len(resp.Data))
	for _, r := range resp.Data {
		dur := r.TotalDurationMS
		if dur < 0 {
			dur = 0
		}
		out = append(out, storage.TraceSummary{
			TraceID:         r.TraceID,
			RootName:        r.RootName,
			AppID:           r.AppID,
			Platform:        r.Platform,
			Env:             r.Env,
			AppVersion:      r.AppVersion,
			Adapter:         r.Adapter,
			Scene:           r.Scene,
			SessionID:       r.SessionID,
			StartTimeMS:     int64(r.StartTimeMS),
			TotalDurationMS: dur,
			SpanCount:       int(r.SpanCount),
			ErrorCount:      int(r.ErrorCount),
		})
	}
	return out, nil
}

// QueryTraceSpans returns all bounded spans for one W3C trace ordered by start time.
func (s *Store) QueryTraceSpans(ctx context.Context, f storage.QueryFilter, traceID string, limit int) ([]storage.SpanRecord, error) {
	if traceID == "" {
		return nil, errors.New("trace_id is required")
	}
	if limit <= 0 {
		limit = 500
	}
	if limit > 1000 {
		limit = 1000
	}
	conds := append(scopeConds(f), "trace_id = "+quoteSQLString(traceID))
	q := fmt.Sprintf(`
SELECT
    event_id, app_id, platform, env, app_version, build_number, adapter, scene, session_id,
    trace_id, span_id, parent_span_id, name, status, start_time_ms, duration_ms,
    attributes_json, checkpoints_json
FROM %s.caliper_spans FINAL
WHERE %s
ORDER BY start_time_ms ASC, span_id ASC
LIMIT %d
FORMAT JSON`, s.database, strings.Join(conds, " AND "), limit)

	var resp chJSONResp[struct {
		EventID         string    `json:"event_id"`
		AppID           string    `json:"app_id"`
		Platform        string    `json:"platform"`
		Env             string    `json:"env"`
		AppVersion      string    `json:"app_version"`
		BuildNumber     string    `json:"build_number"`
		Adapter         string    `json:"adapter"`
		Scene           string    `json:"scene"`
		SessionID       string    `json:"session_id"`
		TraceID         string    `json:"trace_id"`
		SpanID          string    `json:"span_id"`
		ParentSpanID    string    `json:"parent_span_id"`
		Name            string    `json:"name"`
		Status          string    `json:"status"`
		StartTimeMS     flexInt64 `json:"start_time_ms"`
		DurationMS      float64   `json:"duration_ms"`
		AttributesJSON  string    `json:"attributes_json"`
		CheckpointsJSON string    `json:"checkpoints_json"`
	}]
	if err := s.queryJSON(ctx, q, &resp); err != nil {
		return nil, err
	}
	out := make([]storage.SpanRecord, 0, len(resp.Data))
	for _, r := range resp.Data {
		var attrs map[string]string
		if r.AttributesJSON != "" {
			_ = json.Unmarshal([]byte(r.AttributesJSON), &attrs)
		}
		if len(attrs) == 0 {
			attrs = nil
		}
		var cps []protocol.SpanCheckpoint
		if r.CheckpointsJSON != "" {
			_ = json.Unmarshal([]byte(r.CheckpointsJSON), &cps)
		}
		if len(cps) == 0 {
			cps = nil
		}
		out = append(out, storage.SpanRecord{
			EventID:      r.EventID,
			AppID:        r.AppID,
			Platform:     r.Platform,
			Env:          r.Env,
			AppVersion:   r.AppVersion,
			BuildNumber:  r.BuildNumber,
			Adapter:      r.Adapter,
			Scene:        r.Scene,
			SessionID:    r.SessionID,
			TraceID:      r.TraceID,
			SpanID:       r.SpanID,
			ParentSpanID: r.ParentSpanID,
			Name:         r.Name,
			Status:       r.Status,
			StartTimeMS:  int64(r.StartTimeMS),
			DurationMS:   r.DurationMS,
			Attributes:   attrs,
			Checkpoints:  cps,
		})
	}
	return out, nil
}

// QueryDiagnosticArtifacts returns masked artifact metadata newest first, optionally scoped to one trigger event.
func (s *Store) QueryDiagnosticArtifacts(ctx context.Context, f storage.QueryFilter, triggerEventID string, limit int) ([]storage.DiagnosticArtifactRecord, error) {
	if limit <= 0 {
		limit = 50
	}
	if limit > 500 {
		limit = 500
	}
	conds := scopeConds(f)
	if triggerEventID != "" {
		conds = append(conds, "trigger_event_id = "+quoteSQLString(triggerEventID))
	}
	q := fmt.Sprintf(`
SELECT
    event_id, occurred_at_ms, app_id, platform, env, app_version, build_number, session_id, install_hash,
    artifact_type, trigger_event_id, trigger_kind, content_type, size_bytes, sha256, masked,
    width_px, height_px, upload_status
FROM %s.caliper_diagnostic_artifacts FINAL
WHERE %s
ORDER BY occurred_at_ms DESC, event_id ASC
LIMIT %d
FORMAT JSON`, s.database, strings.Join(conds, " AND "), limit)

	var resp chJSONResp[struct {
		EventID        string    `json:"event_id"`
		OccurredAtMS   flexInt64 `json:"occurred_at_ms"`
		AppID          string    `json:"app_id"`
		Platform       string    `json:"platform"`
		Env            string    `json:"env"`
		AppVersion     string    `json:"app_version"`
		BuildNumber    string    `json:"build_number"`
		SessionID      string    `json:"session_id"`
		InstallHash    string    `json:"install_hash"`
		ArtifactType   string    `json:"artifact_type"`
		TriggerEventID string    `json:"trigger_event_id"`
		TriggerKind    string    `json:"trigger_kind"`
		ContentType    string    `json:"content_type"`
		SizeBytes      flexInt64 `json:"size_bytes"`
		SHA256         string    `json:"sha256"`
		Masked         flexInt64 `json:"masked"`
		WidthPx        flexInt64 `json:"width_px"`
		HeightPx       flexInt64 `json:"height_px"`
		UploadStatus   string    `json:"upload_status"`
	}]
	if err := s.queryJSON(ctx, q, &resp); err != nil {
		return nil, err
	}
	out := make([]storage.DiagnosticArtifactRecord, 0, len(resp.Data))
	for _, r := range resp.Data {
		out = append(out, storage.DiagnosticArtifactRecord{
			EventID:        r.EventID,
			OccurredAtMS:   int64(r.OccurredAtMS),
			AppID:          r.AppID,
			Platform:       r.Platform,
			Env:            r.Env,
			AppVersion:     r.AppVersion,
			BuildNumber:    r.BuildNumber,
			SessionID:      r.SessionID,
			InstallHash:    r.InstallHash,
			ArtifactType:   r.ArtifactType,
			TriggerEventID: r.TriggerEventID,
			TriggerKind:    r.TriggerKind,
			ContentType:    r.ContentType,
			SizeBytes:      int64(r.SizeBytes),
			SHA256:         r.SHA256,
			Masked:         r.Masked == 1,
			WidthPx:        int(r.WidthPx),
			HeightPx:       int(r.HeightPx),
			UploadStatus:   r.UploadStatus,
		})
	}
	return out, nil
}

// GetDiagnosticArtifact returns one artifact metadata record by event_id.
func (s *Store) GetDiagnosticArtifact(ctx context.Context, eventID string) (*storage.DiagnosticArtifactRecord, bool, error) {
	if eventID == "" {
		return nil, false, nil
	}
	q := fmt.Sprintf(`
SELECT
    event_id, occurred_at_ms, app_id, platform, env, app_version, build_number, session_id, install_hash,
    artifact_type, trigger_event_id, trigger_kind, content_type, size_bytes, sha256, masked,
    width_px, height_px, upload_status
FROM %s.caliper_diagnostic_artifacts FINAL
WHERE event_id = %s
LIMIT 1
FORMAT JSON`, s.database, quoteSQLString(eventID))

	var resp chJSONResp[struct {
		EventID        string    `json:"event_id"`
		OccurredAtMS   flexInt64 `json:"occurred_at_ms"`
		AppID          string    `json:"app_id"`
		Platform       string    `json:"platform"`
		Env            string    `json:"env"`
		AppVersion     string    `json:"app_version"`
		BuildNumber    string    `json:"build_number"`
		SessionID      string    `json:"session_id"`
		InstallHash    string    `json:"install_hash"`
		ArtifactType   string    `json:"artifact_type"`
		TriggerEventID string    `json:"trigger_event_id"`
		TriggerKind    string    `json:"trigger_kind"`
		ContentType    string    `json:"content_type"`
		SizeBytes      flexInt64 `json:"size_bytes"`
		SHA256         string    `json:"sha256"`
		Masked         flexInt64 `json:"masked"`
		WidthPx        flexInt64 `json:"width_px"`
		HeightPx       flexInt64 `json:"height_px"`
		UploadStatus   string    `json:"upload_status"`
	}]
	if err := s.queryJSON(ctx, q, &resp); err != nil {
		return nil, false, err
	}
	if len(resp.Data) == 0 {
		return nil, false, nil
	}
	r := resp.Data[0]
	rec := storage.DiagnosticArtifactRecord{
		EventID:        r.EventID,
		OccurredAtMS:   int64(r.OccurredAtMS),
		AppID:          r.AppID,
		Platform:       r.Platform,
		Env:            r.Env,
		AppVersion:     r.AppVersion,
		BuildNumber:    r.BuildNumber,
		SessionID:      r.SessionID,
		InstallHash:    r.InstallHash,
		ArtifactType:   r.ArtifactType,
		TriggerEventID: r.TriggerEventID,
		TriggerKind:    r.TriggerKind,
		ContentType:    r.ContentType,
		SizeBytes:      int64(r.SizeBytes),
		SHA256:         r.SHA256,
		Masked:         r.Masked == 1,
		WidthPx:        int(r.WidthPx),
		HeightPx:       int(r.HeightPx),
		UploadStatus:   r.UploadStatus,
	}
	return &rec, true, nil
}

// MarkDiagnosticArtifactUploaded writes a newer ReplacingMergeTree version with upload_status='uploaded'.
func (s *Store) MarkDiagnosticArtifactUploaded(ctx context.Context, eventID string) error {
	rec, ok, err := s.GetDiagnosticArtifact(ctx, eventID)
	if err != nil {
		return err
	}
	if !ok {
		return errors.New("diagnostic artifact metadata not found")
	}
	masked := uint8(0)
	if rec.Masked {
		masked = 1
	}
	row := map[string]any{
		"event_id":         rec.EventID,
		"ingested_at_ms":   uint64(time.Now().UTC().UnixMilli()),
		"occurred_at_ms":   uint64(rec.OccurredAtMS),
		"day_utc":          time.UnixMilli(rec.OccurredAtMS).UTC().Format("2006-01-02"),
		"app_id":           rec.AppID,
		"platform":         rec.Platform,
		"env":              rec.Env,
		"app_version":      rec.AppVersion,
		"build_number":     rec.BuildNumber,
		"adapter":          "native",
		"policy_id":        "",
		"session_id":       rec.SessionID,
		"install_hash":     rec.InstallHash,
		"artifact_type":    rec.ArtifactType,
		"trigger_event_id": rec.TriggerEventID,
		"trigger_kind":     rec.TriggerKind,
		"content_type":     rec.ContentType,
		"size_bytes":       uint64(rec.SizeBytes),
		"sha256":           rec.SHA256,
		"masked":           masked,
		"width_px":         uint32(rec.WidthPx),
		"height_px":        uint32(rec.HeightPx),
		"upload_status":    "uploaded",
	}
	return s.insertJSONEachRow(ctx, "caliper_diagnostic_artifacts", []any{row})
}
