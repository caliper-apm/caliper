package mcp

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"time"

	"github.com/caliper-apm/caliper/server/internal/auth"
	"github.com/caliper-apm/caliper/server/internal/protocol"
	"github.com/caliper-apm/caliper/server/internal/storage"
)

type remoteIPContextKey struct{}

// WithRemoteIP attaches the HTTP caller remote address to ctx so audited MCP tools
// record accurate source metadata in immutable audit logs.
func WithRemoteIP(ctx context.Context, remoteIP string) context.Context {
	return context.WithValue(ctx, remoteIPContextKey{}, strings.TrimSpace(remoteIP))
}

func remoteIPFromContext(ctx context.Context) string {
	if v, ok := ctx.Value(remoteIPContextKey{}).(string); ok && v != "" {
		return v
	}
	return "mcp"
}

const (
	maxTimelineLimit       = 100
	maxTimelineEventCrumbs = 30
	maxLayoutSnapshotBytes = 64 * 1024
)

func requireSessionLookup(principal auth.Principal) (string, auth.Role, error) {
	if principal.Mode == "" {
		// Unscoped local in-process invocation (e.g. HandleRequest).
		actor := strings.TrimSpace(principal.Actor)
		if actor == "" {
			actor = "local-mcp"
		}
		role := principal.Role
		if role == "" {
			role = auth.RoleAdmin
		}
		return actor, role, nil
	}
	if !auth.RoleAllows(principal.Role, auth.PermSessionLookup) {
		return "", "", fmt.Errorf("forbidden: role %q lacks permission %q", principal.Role, auth.PermSessionLookup)
	}
	actor := strings.TrimSpace(principal.Actor)
	if actor == "" {
		actor = "mcp-caller"
	}
	return actor, principal.Role, nil
}

func extendedToolDefinitions() []ToolDefinition {
	scopeProps := func() map[string]any {
		return map[string]any{
			"app_id":        map[string]any{"type": "string", "description": "Optional app identifier filter"},
			"platform":      map[string]any{"type": "string", "enum": []string{"android", "ios"}, "description": "Mobile platform (android or ios)"},
			"env":           map[string]any{"type": "string", "description": "Environment (default: prod)"},
			"app_version":   map[string]any{"type": "string", "description": "Optional app version filter"},
			"adapter":       map[string]any{"type": "string", "enum": []string{"native", "react-native", "flutter"}, "description": "Optional tech stack adapter filter"},
			"scene":         map[string]any{"type": "string", "description": "Optional screen/scene filter"},
			"device_model":  map[string]any{"type": "string", "description": "Optional device model slice"},
			"os_version":    map[string]any{"type": "string", "description": "Optional OS version slice"},
			"start_day_utc": map[string]any{"type": "string", "description": "Optional inclusive UTC start date (YYYY-MM-DD)"},
			"end_day_utc":   map[string]any{"type": "string", "description": "Optional inclusive UTC end date (YYYY-MM-DD)"},
		}
	}

	return []ToolDefinition{
		{
			Name:        "caliper_get_session_timeline",
			Description: "Fetch an RBAC-protected, immutably audited chronological session timeline (startups, screen loads, spans, network, fluency/resources, and stability events with inline breadcrumbs) by session_id, user_hash, or install_hash. Requires operator/admin role in RBAC mode and an audit reason (>= 4 chars).",
			InputSchema: map[string]any{
				"type": "object",
				"properties": map[string]any{
					"app_id":       map[string]any{"type": "string"},
					"platform":     map[string]any{"type": "string", "enum": []string{"android", "ios"}},
					"session_id":   map[string]any{"type": "string", "description": "Target session_id (e.g. from caliper_inspect_issue.sample_session_id)"},
					"user_hash":    map[string]any{"type": "string", "description": "Optional non-PII user_hash"},
					"install_hash": map[string]any{"type": "string", "description": "Optional non-PII install_hash"},
					"reason":       map[string]any{"type": "string", "description": "Mandatory audit justification / ticket ID (min 4 chars)"},
					"limit":        map[string]any{"type": "integer", "description": "Max timeline events to return (default 50, max 100)"},
				},
				"required": []string{"reason"},
			},
		},
		{
			Name:        "caliper_list_artifacts",
			Description: "List Zero-PII masked post-crash/ANR diagnostic artifacts (wireframe PNGs and caliper.layout_snapshot.v1 JSON trees) with install_hash stripped.",
			InputSchema: map[string]any{
				"type": "object",
				"properties": map[string]any{
					"app_id":           map[string]any{"type": "string"},
					"platform":         map[string]any{"type": "string", "enum": []string{"android", "ios"}},
					"env":              map[string]any{"type": "string"},
					"trigger_event_id": map[string]any{"type": "string", "description": "Optional crash/ANR trigger event_id filter"},
					"limit":            map[string]any{"type": "integer", "description": "Max artifacts to return (default 25, max 100)"},
				},
			},
		},
		{
			Name:        "caliper_inspect_layout_snapshot",
			Description: "Fetch an RBAC-protected, immutably audited Zero-PII caliper.layout_snapshot.v1 JSON UI hierarchy tree for a masked diagnostic artifact event_id. Rejects binary PNGs and unmasked artifacts. Requires operator/admin role in RBAC mode and an audit reason (>= 4 chars).",
			InputSchema: map[string]any{
				"type": "object",
				"properties": map[string]any{
					"event_id": map[string]any{"type": "string", "description": "Diagnostic artifact event_id returned by caliper_list_artifacts"},
					"reason":   map[string]any{"type": "string", "description": "Mandatory audit justification / ticket ID (min 4 chars)"},
				},
				"required": []string{"event_id", "reason"},
			},
		},
		{
			Name:        "caliper_startup_report",
			Description: "Fetch Zero-Lie 3-stage Cold Start report (DDSketch ±2% P50/P90/P95/P99, native/runtime/first-frame breakdown, staged coverage) alongside strictly isolated Warm and Hot launch distributions.",
			InputSchema: map[string]any{
				"type":       "object",
				"properties": scopeProps(),
				"required":   []string{"platform"},
			},
		},
		{
			Name:        "caliper_fluency_report",
			Description: "Fetch Zero-Lie per-scene Fluency & Jank reports isolated by platform algorithm (Android FrameMetrics DEADLINE vs heuristic, iOS CADisplayLink, Flutter UI vs Raster split, zero-frame window isolation, and sample main-thread stall stacks).",
			InputSchema: map[string]any{
				"type":       "object",
				"properties": scopeProps(),
				"required":   []string{"platform"},
			},
		},
		{
			Name:        "caliper_resource_report",
			Description: "Fetch per-scene process CPU averages, DDSketch ±2% resident memory peak quantiles (Android PSS / iOS phys_footprint P50/P90/P95/P99), and React Native JS LongTask summaries.",
			InputSchema: map[string]any{
				"type": "object",
				"properties": func() map[string]any {
					p := scopeProps()
					p["include_power"] = map[string]any{"type": "boolean", "description": "Include device thermal and battery evidence plus process activity by foreground/background (never app energy)."}
					return p
				}(),
				"required": []string{"platform"},
			},
		},
		{
			Name:        "caliper_screen_loads",
			Description: "Fetch Zero-Lie per-screen TTID (success-only) and non-imputed TTFD distributions (DDSketch ±2% P50/P90/P95/P99, ttfd_coverage_pct, n>=10 gate).",
			InputSchema: map[string]any{
				"type":       "object",
				"properties": scopeProps(),
				"required":   []string{"platform"},
			},
		},
		{
			Name:        "caliper_span_metrics",
			Description: "Fetch Zero-Lie aggregated per-span-name duration quantiles (DDSketch ±2% P50/P90/P95/P99), root counts, and error/cancelled rates across generic W3C spans.",
			InputSchema: map[string]any{
				"type": "object",
				"properties": func() map[string]any {
					p := scopeProps()
					p["limit"] = map[string]any{"type": "integer", "description": "Max distinct span names (default 50, max 200)"}
					return p
				}(),
				"required": []string{"platform"},
			},
		},
		{
			Name:        "caliper_list_traces",
			Description: "List recent generic W3C span traces ordered newest first (trace_id, root span name, duration, span count, error count, and session_id).",
			InputSchema: map[string]any{
				"type": "object",
				"properties": func() map[string]any {
					p := scopeProps()
					p["limit"] = map[string]any{"type": "integer", "description": "Max traces to return (default 25, max 100)"}
					return p
				}(),
				"required": []string{"platform"},
			},
		},
		{
			Name:        "caliper_inspect_trace",
			Description: "Inspect the full parent/child W3C span waterfall (attributes, checkpoints, durations, status, and session link) for a specific 32-hex trace_id.",
			InputSchema: map[string]any{
				"type": "object",
				"properties": map[string]any{
					"trace_id": map[string]any{"type": "string", "description": "32 lowercase hex W3C trace_id returned by caliper_list_traces"},
					"app_id":   map[string]any{"type": "string"},
					"platform": map[string]any{"type": "string", "enum": []string{"android", "ios"}},
					"env":      map[string]any{"type": "string"},
					"limit":    map[string]any{"type": "integer", "description": "Max spans in waterfall (default 200, max 200)"},
				},
				"required": []string{"trace_id"},
			},
		},
		{
			Name:        "caliper_network_report",
			Description: "Fetch logical API 5-domain failure denominator, HTTP status code distribution, and per-operation 5-stage native transport waterfalls (DNS/TCP/TLS/TTFB/Body + connection reuse).",
			InputSchema: map[string]any{
				"type":       "object",
				"properties": scopeProps(),
				"required":   []string{"platform"},
			},
		},
		{
			Name:        "caliper_network_samples",
			Description: "List bounded individual network transport waterfall samples (with DNS/TCP/TLS/TTFB/Body timings, HTTP status, W3C trace_id/span_id, and install_hash stripped) for slow/error request drill-down.",
			InputSchema: map[string]any{
				"type": "object",
				"properties": func() map[string]any {
					p := scopeProps()
					p["operation"] = map[string]any{"type": "string", "description": "Optional endpoint/operation filter (e.g. /api/v1/feed)"}
					p["only_issues"] = map[string]any{"type": "boolean", "description": "Return only failed/timeout/slow samples"}
					p["limit"] = map[string]any{"type": "integer", "description": "Max samples (default 30, max 100)"}
					return p
				}(),
				"required": []string{"platform"},
			},
		},
		{
			Name:        "caliper_custom_journeys",
			Description: "Fetch Zero-Lie custom multi-stage business journey reports (overall P50/P90/P95/P99, success/failure/timeout/cancelled counts, ordered stage P50/P90/P95 waterfalls, and error codes).",
			InputSchema: map[string]any{
				"type":       "object",
				"properties": scopeProps(),
				"required":   []string{"platform"},
			},
		},
		{
			Name:        "caliper_timeseries",
			Description: "Fetch Zero-Lie daily UTC time-series trends (startup P50/P90/P95/P99, fluency jank %, API success & P90, CPU/memory peaks, and stability counts; missing days remain null and are never zero-filled).",
			InputSchema: map[string]any{
				"type":       "object",
				"properties": scopeProps(),
				"required":   []string{"platform"},
			},
		},
		{
			Name:        "caliper_breakdown",
			Description: "Slice mobile APM health across a chosen dimension: version, adapter (native/react-native/flutter), scene, device, or os.",
			InputSchema: map[string]any{
				"type": "object",
				"properties": func() map[string]any {
					p := scopeProps()
					p["dimension"] = map[string]any{"type": "string", "enum": []string{"version", "adapter", "scene", "device", "os"}, "description": "Breakdown dimension"}
					return p
				}(),
				"required": []string{"platform", "dimension"},
			},
		},
		{
			Name:        "caliper_list_releases",
			Description: "List discovered and CI-registered app builds including git_sha, symbol_id, binary_size_bytes, binary_artifact_kind (apk/aab/ipa), and event volume.",
			InputSchema: map[string]any{
				"type": "object",
				"properties": map[string]any{
					"app_id":   map[string]any{"type": "string"},
					"platform": map[string]any{"type": "string", "enum": []string{"android", "ios"}},
					"env":      map[string]any{"type": "string"},
				},
			},
		},
		{
			Name:        "caliper_list_symbols",
			Description: "List uploaded build-bound symbol archives (r8_mapping, dsym, native_elf, hermes_sourcemap, flutter_dwarf, breakpad) to verify symbolication coverage.",
			InputSchema: map[string]any{
				"type": "object",
				"properties": map[string]any{
					"app_id":       map[string]any{"type": "string"},
					"platform":     map[string]any{"type": "string", "enum": []string{"android", "ios"}},
					"app_version":  map[string]any{"type": "string"},
					"build_number": map[string]any{"type": "string"},
				},
			},
		},
		{
			Name:        "caliper_ops_status",
			Description: "Inspect Caliper operational health: storage engine stats, symbol coverage %, zero-frame isolation ratio, active /v1/policy lease, sanitized alert rules (webhook secrets redacted) & recent incidents, plus recent CPU profile and heap snapshot counts.",
			InputSchema: map[string]any{
				"type": "object",
				"properties": map[string]any{
					"app_id":   map[string]any{"type": "string"},
					"platform": map[string]any{"type": "string", "enum": []string{"android", "ios"}},
					"env":      map[string]any{"type": "string"},
				},
				"required": []string{"platform"},
			},
		},
	}
}

type filterArgs struct {
	AppID       string `json:"app_id"`
	Platform    string `json:"platform"`
	Env         string `json:"env"`
	AppVersion  string `json:"app_version"`
	Adapter     string `json:"adapter"`
	Scene       string `json:"scene"`
	DeviceModel string `json:"device_model"`
	OSVersion   string `json:"os_version"`
	StartDayUTC string `json:"start_day_utc"`
	EndDayUTC   string `json:"end_day_utc"`
}

func resolveScopedFilter(principal auth.Principal, args filterArgs, requirePlatform bool) (storage.QueryFilter, string) {
	scopedAppID, status, code, msg := auth.ResolveAppScope(principal, args.AppID)
	if status != 0 {
		return storage.QueryFilter{}, fmt.Sprintf("%s: %s", code, msg)
	}
	if requirePlatform && args.Platform != "android" && args.Platform != "ios" {
		return storage.QueryFilter{}, "platform must be 'android' or 'ios'"
	}
	if args.Platform != "" && args.Platform != "android" && args.Platform != "ios" {
		return storage.QueryFilter{}, "platform must be 'android' or 'ios'"
	}
	env := args.Env
	if env == "" {
		env = "prod"
	}
	return storage.QueryFilter{
		AppID:       scopedAppID,
		Platform:    args.Platform,
		Env:         env,
		AppVersion:  args.AppVersion,
		Adapter:     args.Adapter,
		Scene:       args.Scene,
		DeviceModel: args.DeviceModel,
		OSVersion:   args.OSVersion,
		StartDayUTC: args.StartDayUTC,
		EndDayUTC:   args.EndDayUTC,
	}, ""
}

func (s *Server) callExtendedTool(ctx context.Context, principal auth.Principal, name string, rawArgs json.RawMessage) (CallToolResult, bool) {
	switch name {
	case "caliper_get_session_timeline":
		var args struct {
			AppID       string `json:"app_id"`
			Platform    string `json:"platform"`
			SessionID   string `json:"session_id"`
			UserHash    string `json:"user_hash"`
			InstallHash string `json:"install_hash"`
			Reason      string `json:"reason"`
			Limit       int    `json:"limit"`
		}
		if err := unmarshalArgs(rawArgs, &args); err != nil {
			return toolErr(err.Error()), true
		}
		actor, role, err := requireSessionLookup(principal)
		if err != nil {
			return toolErr(err.Error()), true
		}
		scopedAppID, status, code, msg := auth.ResolveAppScope(principal, args.AppID)
		if status != 0 {
			return toolErr(fmt.Sprintf("%s: %s", code, msg)), true
		}
		sessionID := strings.TrimSpace(args.SessionID)
		userHash := strings.TrimSpace(args.UserHash)
		installHash := strings.TrimSpace(args.InstallHash)
		reason := strings.TrimSpace(args.Reason)
		if sessionID == "" && userHash == "" && installHash == "" {
			return toolErr("missing_target: session_id, user_hash, or install_hash is required"), true
		}
		if sessionID != "" && !protocol.ValidSessionID(sessionID) {
			return toolErr("invalid_session_id: session_id must be 8-64 chars of [A-Za-z0-9-]"), true
		}
		if len(reason) < 4 {
			return toolErr("missing_audit_reason: audit reason (min 4 chars) is strictly required"), true
		}
		if s.meta == nil {
			return toolErr("audit_log_failed: metadata store unavailable for fail-closed audit logging"), true
		}
		limit := args.Limit
		if limit <= 0 {
			limit = 50
		}
		if limit > maxTimelineLimit {
			limit = maxTimelineLimit
		}
		events, err := s.store.QuerySessionTimeline(ctx, storage.SessionLookupFilter{
			AppID:       scopedAppID,
			Platform:    strings.TrimSpace(args.Platform),
			SessionID:   sessionID,
			InstallHash: installHash,
			UserHash:    userHash,
			Limit:       limit,
		})
		if err != nil {
			return toolErr(err.Error()), true
		}
		targetType := "install_hash"
		targetHash := installHash
		if userHash != "" {
			targetType = "user_hash"
			targetHash = userHash
		}
		if sessionID != "" {
			targetType = "session_id"
			targetHash = sessionID
		}
		if err := s.meta.AppendAuditLog(ctx, storage.AuditLogEntry{
			TimestampMS: time.Now().UTC().UnixMilli(),
			Actor:       actor,
			Role:        string(role),
			Action:      "session_lookup",
			TargetType:  targetType,
			TargetHash:  targetHash,
			Reason:      reason,
			RemoteIP:    remoteIPFromContext(ctx),
			ResultCount: len(events),
		}); err != nil {
			return toolErr("audit_log_failed: refusing to return session timeline without persisted audit entry: " + err.Error()), true
		}
		// Bound inline breadcrumbs per event to keep coding-agent context budgets predictable.
		omittedCrumbs := 0
		bounded := make([]storage.SessionTimelineEvent, len(events))
		for i, ev := range events {
			bounded[i] = ev
			if len(ev.Breadcrumbs) > maxTimelineEventCrumbs {
				omittedCrumbs += len(ev.Breadcrumbs) - maxTimelineEventCrumbs
				bounded[i].Breadcrumbs = ev.Breadcrumbs[len(ev.Breadcrumbs)-maxTimelineEventCrumbs:]
			}
		}
		out := map[string]any{
			"target_type": targetType,
			"target_hash": targetHash,
			"reason":      reason,
			"actor":       actor,
			"count":       len(bounded),
			"events":      bounded,
		}
		if omittedCrumbs > 0 {
			out["truncation"] = map[string]int{"omitted_breadcrumbs": omittedCrumbs}
		}
		return toolJSON(out), true

	case "caliper_list_artifacts":
		var args struct {
			AppID          string `json:"app_id"`
			Platform       string `json:"platform"`
			Env            string `json:"env"`
			TriggerEventID string `json:"trigger_event_id"`
			Limit          int    `json:"limit"`
		}
		if err := unmarshalArgs(rawArgs, &args); err != nil {
			return toolErr(err.Error()), true
		}
		f, errMsg := resolveScopedFilter(principal, filterArgs{
			AppID:    args.AppID,
			Platform: args.Platform,
			Env:      args.Env,
		}, false)
		if errMsg != "" {
			return toolErr(errMsg), true
		}
		limit := args.Limit
		if limit <= 0 {
			limit = 25
		}
		if limit > 100 {
			limit = 100
		}
		arts, err := s.store.QueryDiagnosticArtifacts(ctx, f, strings.TrimSpace(args.TriggerEventID), limit)
		if err != nil {
			return toolErr(err.Error()), true
		}
		for i := range arts {
			arts[i].InstallHash = ""
		}
		return toolJSON(map[string]any{
			"count":     len(arts),
			"artifacts": arts,
		}), true

	case "caliper_inspect_layout_snapshot":
		var args struct {
			EventID string `json:"event_id"`
			Reason  string `json:"reason"`
		}
		if err := unmarshalArgs(rawArgs, &args); err != nil {
			return toolErr(err.Error()), true
		}
		actor, role, err := requireSessionLookup(principal)
		if err != nil {
			return toolErr(err.Error()), true
		}
		eventID := strings.TrimSpace(args.EventID)
		reason := strings.TrimSpace(args.Reason)
		if eventID == "" {
			return toolErr("event_id is required"), true
		}
		if len(reason) < 4 {
			return toolErr("missing_audit_reason: audit reason (min 4 chars) is strictly required"), true
		}
		if s.meta == nil {
			return toolErr("audit_log_failed: metadata store unavailable for fail-closed audit logging"), true
		}
		art, found, err := s.store.GetDiagnosticArtifact(ctx, eventID)
		if err != nil {
			return toolErr(err.Error()), true
		}
		if !found || art == nil {
			return toolErr("artifact_not_found: diagnostic artifact not found"), true
		}
		if _, status, code, msg := auth.ResolveAppScope(principal, art.AppID); status != 0 {
			return toolErr(fmt.Sprintf("%s: %s", code, msg)), true
		}
		if !art.Masked {
			return toolErr("unmasked_artifact_blocked: unmasked artifacts cannot be served"), true
		}
		if art.ArtifactType != "layout_snapshot" || !strings.Contains(strings.ToLower(art.ContentType), "json") {
			return toolErr(fmt.Sprintf("unsupported_artifact_type: %q (%s) is binary; use GET /v1/diagnostics/artifacts/%s/content with an audit reason to inspect wireframe PNGs", art.ArtifactType, art.ContentType, art.EventID)), true
		}
		data, ok, err := s.meta.GetDiagnosticArtifactBlob(ctx, art.EventID)
		if err != nil {
			return toolErr(err.Error()), true
		}
		if !ok {
			return toolErr("artifact_blob_missing: layout snapshot binary content has not been uploaded yet"), true
		}
		if err := s.meta.AppendAuditLog(ctx, storage.AuditLogEntry{
			TimestampMS: time.Now().UTC().UnixMilli(),
			Actor:       actor,
			Role:        string(role),
			Action:      "artifact_view",
			TargetType:  "diagnostic_artifact",
			TargetHash:  art.EventID,
			Reason:      reason,
			RemoteIP:    remoteIPFromContext(ctx),
			ResultCount: 1,
		}); err != nil {
			return toolErr("audit_log_failed: refusing to return layout snapshot without persisted audit entry: " + err.Error()), true
		}
		sanitized := *art
		sanitized.InstallHash = ""
		out := map[string]any{
			"artifact": &sanitized,
			"actor":    actor,
			"reason":   reason,
		}
		if len(data) > maxLayoutSnapshotBytes {
			out["layout_snapshot_preview"] = string(data[:maxLayoutSnapshotBytes])
			out["truncated"] = true
			out["total_bytes"] = len(data)
		} else {
			var parsed any
			if err := json.Unmarshal(data, &parsed); err == nil {
				out["layout_snapshot"] = parsed
			} else {
				out["layout_snapshot_raw"] = string(data)
			}
		}
		return toolJSON(out), true

	case "caliper_startup_report":
		var args filterArgs
		if err := unmarshalArgs(rawArgs, &args); err != nil {
			return toolErr(err.Error()), true
		}
		f, errMsg := resolveScopedFilter(principal, args, true)
		if errMsg != "" {
			return toolErr(errMsg), true
		}
		rep, err := s.engine.Startup(ctx, f)
		if err != nil {
			return toolErr(err.Error()), true
		}
		return toolJSON(rep), true

	case "caliper_fluency_report":
		var args filterArgs
		if err := unmarshalArgs(rawArgs, &args); err != nil {
			return toolErr(err.Error()), true
		}
		f, errMsg := resolveScopedFilter(principal, args, true)
		if errMsg != "" {
			return toolErr(errMsg), true
		}
		rep, err := s.engine.Fluency(ctx, f)
		if err != nil {
			return toolErr(err.Error()), true
		}
		return toolJSON(map[string]any{"count": len(rep), "scenes": rep}), true

	case "caliper_resource_report":
		var args struct {
			filterArgs
			IncludePower bool `json:"include_power"`
		}
		if err := unmarshalArgs(rawArgs, &args); err != nil {
			return toolErr(err.Error()), true
		}
		f, errMsg := resolveScopedFilter(principal, args.filterArgs, true)
		if errMsg != "" {
			return toolErr(errMsg), true
		}
		rep, err := s.engine.Resources(ctx, f)
		if err != nil {
			return toolErr(err.Error()), true
		}
		result := map[string]any{"count": len(rep), "scenes": rep}
		if args.IncludePower {
			rows, err := s.store.QueryPower(ctx, f)
			if err != nil {
				return toolErr(err.Error()), true
			}
			byState := map[string]storage.PowerTotals{}
			for _, b := range rows {
				if byState[b.State] == nil {
					byState[b.State] = storage.PowerTotals{}
				}
				byState[b.State].Add(b.Totals)
			}
			result["power_by_state"] = byState
			result["power_scope"] = "Device battery and thermal context only. Device drop pp/h = drop_pp * 3600000 / drain_ms. CPU % of one core = 100 * cpu_time_ms / cpu_covered_ms. Missing or zero coverage means unavailable. Snapshots cannot estimate power. system_report contains independent MetricKit totals. Divide each mx_* value by its own mx_*_n for a mean per reporting period. Never merge these with scene windows."
		}
		return toolJSON(result), true

	case "caliper_screen_loads":
		var args filterArgs
		if err := unmarshalArgs(rawArgs, &args); err != nil {
			return toolErr(err.Error()), true
		}
		f, errMsg := resolveScopedFilter(principal, args, true)
		if errMsg != "" {
			return toolErr(errMsg), true
		}
		screens, err := s.engine.ScreenLoads(ctx, f)
		if err != nil {
			return toolErr(err.Error()), true
		}
		return toolJSON(map[string]any{"count": len(screens), "screens": screens}), true

	case "caliper_span_metrics":
		var args struct {
			filterArgs
			Limit int `json:"limit"`
		}
		if err := unmarshalArgs(rawArgs, &args); err != nil {
			return toolErr(err.Error()), true
		}
		f, errMsg := resolveScopedFilter(principal, args.filterArgs, true)
		if errMsg != "" {
			return toolErr(errMsg), true
		}
		limit := args.Limit
		if limit <= 0 {
			limit = 50
		}
		if limit > 200 {
			limit = 200
		}
		spans, err := s.engine.SpanMetrics(ctx, f, limit)
		if err != nil {
			return toolErr(err.Error()), true
		}
		return toolJSON(map[string]any{"count": len(spans), "spans": spans}), true

	case "caliper_list_traces":
		var args struct {
			filterArgs
			Limit int `json:"limit"`
		}
		if err := unmarshalArgs(rawArgs, &args); err != nil {
			return toolErr(err.Error()), true
		}
		f, errMsg := resolveScopedFilter(principal, args.filterArgs, true)
		if errMsg != "" {
			return toolErr(errMsg), true
		}
		limit := args.Limit
		if limit <= 0 {
			limit = 25
		}
		if limit > 100 {
			limit = 100
		}
		traces, err := s.store.QueryRecentTraces(ctx, f, limit)
		if err != nil {
			return toolErr(err.Error()), true
		}
		return toolJSON(map[string]any{"count": len(traces), "traces": traces}), true

	case "caliper_inspect_trace":
		var args struct {
			TraceID  string `json:"trace_id"`
			AppID    string `json:"app_id"`
			Platform string `json:"platform"`
			Env      string `json:"env"`
			Limit    int    `json:"limit"`
		}
		if err := unmarshalArgs(rawArgs, &args); err != nil {
			return toolErr(err.Error()), true
		}
		traceID := strings.ToLower(strings.TrimSpace(args.TraceID))
		if !isValidHexTraceID(traceID) {
			return toolErr("invalid_trace_id: trace_id must be 32 non-zero lowercase hex characters"), true
		}
		f, errMsg := resolveScopedFilter(principal, filterArgs{
			AppID:    args.AppID,
			Platform: args.Platform,
			Env:      args.Env,
		}, false)
		if errMsg != "" {
			return toolErr(errMsg), true
		}
		limit := args.Limit
		if limit <= 0 || limit > 200 {
			limit = 200
		}
		spans, err := s.store.QueryTraceSpans(ctx, f, traceID, limit)
		if err != nil {
			return toolErr(err.Error()), true
		}
		return toolJSON(map[string]any{
			"trace_id": traceID,
			"count":    len(spans),
			"spans":    spans,
		}), true

	case "caliper_network_report":
		var args filterArgs
		if err := unmarshalArgs(rawArgs, &args); err != nil {
			return toolErr(err.Error()), true
		}
		f, errMsg := resolveScopedFilter(principal, args, true)
		if errMsg != "" {
			return toolErr(errMsg), true
		}
		rep, err := s.engine.Network(ctx, f)
		if err != nil {
			return toolErr(err.Error()), true
		}
		return toolJSON(rep), true

	case "caliper_network_samples":
		var args struct {
			filterArgs
			Operation  string `json:"operation"`
			OnlyIssues bool   `json:"only_issues"`
			Limit      int    `json:"limit"`
		}
		if err := unmarshalArgs(rawArgs, &args); err != nil {
			return toolErr(err.Error()), true
		}
		f, errMsg := resolveScopedFilter(principal, args.filterArgs, true)
		if errMsg != "" {
			return toolErr(errMsg), true
		}
		limit := args.Limit
		if limit <= 0 {
			limit = 30
		}
		if limit > 100 {
			limit = 100
		}
		samples, err := s.store.QueryNetworkSamples(ctx, f, strings.TrimSpace(args.Operation), args.OnlyIssues, limit)
		if err != nil {
			return toolErr(err.Error()), true
		}
		for i := range samples {
			samples[i].InstallHash = ""
		}
		return toolJSON(map[string]any{"count": len(samples), "samples": samples}), true

	case "caliper_custom_journeys":
		var args filterArgs
		if err := unmarshalArgs(rawArgs, &args); err != nil {
			return toolErr(err.Error()), true
		}
		f, errMsg := resolveScopedFilter(principal, args, true)
		if errMsg != "" {
			return toolErr(errMsg), true
		}
		journeys, err := s.engine.CustomJourneys(ctx, f)
		if err != nil {
			return toolErr(err.Error()), true
		}
		return toolJSON(map[string]any{"count": len(journeys), "journeys": journeys}), true

	case "caliper_timeseries":
		var args filterArgs
		if err := unmarshalArgs(rawArgs, &args); err != nil {
			return toolErr(err.Error()), true
		}
		f, errMsg := resolveScopedFilter(principal, args, true)
		if errMsg != "" {
			return toolErr(errMsg), true
		}
		points, err := s.engine.DailyTrends(ctx, f)
		if err != nil {
			return toolErr(err.Error()), true
		}
		return toolJSON(map[string]any{"count": len(points), "points": points}), true

	case "caliper_breakdown":
		var args struct {
			filterArgs
			Dimension string `json:"dimension"`
		}
		if err := unmarshalArgs(rawArgs, &args); err != nil {
			return toolErr(err.Error()), true
		}
		f, errMsg := resolveScopedFilter(principal, args.filterArgs, true)
		if errMsg != "" {
			return toolErr(errMsg), true
		}
		dim := strings.TrimSpace(args.Dimension)
		if dim == "" {
			return toolErr("dimension is required (version, adapter, scene, device, or os)"), true
		}
		slices, err := s.engine.Breakdown(ctx, s.meta, f, dim)
		if err != nil {
			return toolErr(err.Error()), true
		}
		return toolJSON(map[string]any{"dimension": dim, "count": len(slices), "slices": slices}), true

	case "caliper_list_releases":
		var args struct {
			AppID    string `json:"app_id"`
			Platform string `json:"platform"`
			Env      string `json:"env"`
		}
		if err := unmarshalArgs(rawArgs, &args); err != nil {
			return toolErr(err.Error()), true
		}
		f, errMsg := resolveScopedFilter(principal, filterArgs{
			AppID:    args.AppID,
			Platform: args.Platform,
			Env:      args.Env,
		}, false)
		if errMsg != "" {
			return toolErr(errMsg), true
		}
		if s.meta == nil {
			return toolErr("metadata store unavailable"), true
		}
		rels, err := s.meta.ListReleases(ctx, f.AppID, f.Platform, f.Env)
		if err != nil {
			return toolErr(err.Error()), true
		}
		return toolJSON(map[string]any{"count": len(rels), "releases": rels}), true

	case "caliper_list_symbols":
		var args struct {
			AppID       string `json:"app_id"`
			Platform    string `json:"platform"`
			AppVersion  string `json:"app_version"`
			BuildNumber string `json:"build_number"`
		}
		if err := unmarshalArgs(rawArgs, &args); err != nil {
			return toolErr(err.Error()), true
		}
		scopedAppID, status, code, msg := auth.ResolveAppScope(principal, args.AppID)
		if status != 0 {
			return toolErr(fmt.Sprintf("%s: %s", code, msg)), true
		}
		if args.Platform != "" && args.Platform != "android" && args.Platform != "ios" {
			return toolErr("platform must be 'android' or 'ios'"), true
		}
		if s.meta == nil {
			return toolErr("metadata store unavailable"), true
		}
		syms, err := s.meta.ListSymbols(ctx, scopedAppID, args.Platform, strings.TrimSpace(args.AppVersion), strings.TrimSpace(args.BuildNumber))
		if err != nil {
			return toolErr(err.Error()), true
		}
		// Strip local server storage paths for security hygiene.
		for i := range syms {
			syms[i].StoragePath = ""
		}
		return toolJSON(map[string]any{"count": len(syms), "symbols": syms}), true

	case "caliper_ops_status":
		var args struct {
			AppID    string `json:"app_id"`
			Platform string `json:"platform"`
			Env      string `json:"env"`
		}
		if err := unmarshalArgs(rawArgs, &args); err != nil {
			return toolErr(err.Error()), true
		}
		f, errMsg := resolveScopedFilter(principal, filterArgs{
			AppID:    args.AppID,
			Platform: args.Platform,
			Env:      args.Env,
		}, true)
		if errMsg != "" {
			return toolErr(errMsg), true
		}
		stats := s.store.Stats(ctx)
		fl, _ := s.engine.Fluency(ctx, f)
		var totalFlWin, zeroFlWin int64
		for _, row := range fl {
			totalFlWin += row.TotalWindows
			zeroFlWin += row.ZeroFrameWindows
		}
		var zeroFramePct *float64
		if totalFlWin > 0 {
			v := (float64(zeroFlWin) / float64(totalFlWin)) * 100.0
			zeroFramePct = &v
		}

		out := map[string]any{
			"platform":              f.Platform,
			"env":                   f.Env,
			"storage_engine":        stats.Engine,
			"total_stored_events":   stats.TotalEvents,
			"fluency_total_windows": totalFlWin,
			"fluency_zero_windows":  zeroFlWin,
			"zero_frame_ratio_pct":  zeroFramePct,
		}
		if s.meta != nil {
			rels, _ := s.meta.ListReleases(ctx, f.AppID, f.Platform, f.Env)
			syms, _ := s.meta.ListSymbols(ctx, f.AppID, f.Platform, "", "")
			mapped := map[string]struct{}{}
			for _, sym := range syms {
				mapped[sym.AppVersion+"|"+sym.BuildNumber] = struct{}{}
			}
			mappedRels := 0
			for _, rel := range rels {
				if _, ok := mapped[rel.AppVersion+"|"+rel.BuildNumber]; ok || rel.SymbolID != "" {
					mappedRels++
				}
			}
			var symCovPct *float64
			if len(rels) > 0 {
				v := (float64(mappedRels) / float64(len(rels))) * 100.0
				symCovPct = &v
			}
			out["total_releases"] = len(rels)
			out["symbol_mapped_releases"] = mappedRels
			out["symbol_coverage_pct"] = symCovPct
			out["symbol_bundles_count"] = len(syms)

			if f.AppID != "" {
				if pol, err := s.meta.GetPolicy(ctx, f.AppID, f.Platform, f.Env); err == nil {
					out["policy"] = pol
				}
			}

			rules, _ := s.meta.ListAlertRules(ctx, f.AppID, f.Platform)
			type safeAlertRule struct {
				RuleID        string  `json:"rule_id"`
				Name          string  `json:"name"`
				AppID         string  `json:"app_id"`
				Platform      string  `json:"platform"`
				Env           string  `json:"env"`
				MetricID      string  `json:"metric_id"`
				Operator      string  `json:"operator"`
				Threshold     float64 `json:"threshold"`
				MinSamples    int64   `json:"min_samples"`
				WebhookFormat string  `json:"webhook_format"`
				Enabled       bool    `json:"enabled"`
			}
			safeRules := make([]safeAlertRule, 0, len(rules))
			allowedRuleIDs := make(map[string]struct{}, len(rules))
			for _, r := range rules {
				allowedRuleIDs[r.RuleID] = struct{}{}
				safeRules = append(safeRules, safeAlertRule{
					RuleID:        r.RuleID,
					Name:          r.Name,
					AppID:         r.AppID,
					Platform:      r.Platform,
					Env:           r.Env,
					MetricID:      r.MetricID,
					Operator:      r.Operator,
					Threshold:     r.Threshold,
					MinSamples:    r.MinSamples,
					WebhookFormat: r.WebhookFormat,
					Enabled:       r.Enabled,
				})
			}
			out["alert_rules"] = safeRules

			allInc, _ := s.meta.ListAlertIncidents(ctx, "")
			scopedInc := make([]storage.AlertIncident, 0)
			for _, inc := range allInc {
				if f.AppID != "" && inc.AppID != f.AppID {
					continue
				}
				if f.Platform != "" && inc.Platform != f.Platform {
					continue
				}
				if len(allowedRuleIDs) > 0 {
					if _, ok := allowedRuleIDs[inc.RuleID]; !ok && f.AppID != "" {
						continue
					}
				}
				scopedInc = append(scopedInc, inc)
				if len(scopedInc) >= 20 {
					break
				}
			}
			out["recent_alert_incidents"] = scopedInc
		}

		profiles, _ := s.store.QueryCPUProfiles(ctx, f, "", 10)
		heaps, _ := s.store.QueryHeapSnapshots(ctx, f, 10)
		out["recent_cpu_profiles_count"] = len(profiles)
		out["recent_heap_snapshots_count"] = len(heaps)
		return toolJSON(out), true
	}

	return CallToolResult{}, false
}

func isValidHexTraceID(s string) bool {
	if len(s) != 32 {
		return false
	}
	allZero := true
	for i := 0; i < len(s); i++ {
		c := s[i]
		if !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')) {
			return false
		}
		if c != '0' {
			allZero = false
		}
	}
	return !allZero
}
