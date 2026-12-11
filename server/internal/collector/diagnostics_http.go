package collector

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/caliper-apm/caliper/server/internal/auth"
	"github.com/caliper-apm/caliper/server/internal/otlp"
	"github.com/caliper-apm/caliper/server/internal/profiler"
	"github.com/caliper-apm/caliper/server/internal/protocol"
	"github.com/caliper-apm/caliper/server/internal/storage"
)

func (h *Handler) registerV1DiagnosticsRoutes() {
	// CPU Flamegraphs & Trimmed Heap / OOM Deep Diagnostics
	h.mux.HandleFunc("GET /v1/diagnostics/profiles", h.withPerm(auth.PermReadAnalytics, h.handleListCPUProfiles))
	h.mux.HandleFunc("GET /v1/diagnostics/profiles/{profile_id}/flamegraph", h.withPerm(auth.PermReadAnalytics, h.handleGetFlamegraph))
	h.mux.HandleFunc("GET /v1/diagnostics/heap", h.withPerm(auth.PermReadAnalytics, h.handleListHeapSnapshots))
	h.mux.HandleFunc("POST /v1/diagnostics/heap/compare", h.withPerm(auth.PermReadAnalytics, h.handleCompareHeapSnapshots))
	h.mux.HandleFunc("GET /v1/diagnostics/artifacts", h.withPerm(auth.PermReadAnalytics, h.handleListDiagnosticArtifacts))
	h.mux.HandleFunc("POST /v1/diagnostics/artifacts/{event_id}/upload", h.withPerm(auth.PermIngest, h.handleUploadDiagnosticArtifact))
	h.mux.HandleFunc("GET /v1/diagnostics/artifacts/{event_id}/content", h.handleGetDiagnosticArtifactContent)

	// Screen Load (TTID/TTFD), Aggregated Span Metrics & Generic Span Waterfall Analytics
	h.mux.HandleFunc("GET /v1/analytics/screen-loads", h.withPerm(auth.PermReadAnalytics, h.handleScreenLoads))
	h.mux.HandleFunc("GET /v1/analytics/spans", h.withPerm(auth.PermReadAnalytics, h.handleSpanMetrics))
	h.mux.HandleFunc("GET /v1/analytics/traces", h.withPerm(auth.PermReadAnalytics, h.handleListTraces))
	h.mux.HandleFunc("GET /v1/analytics/traces/{trace_id}", h.withPerm(auth.PermReadAnalytics, h.handleGetTraceSpans))

	// Audited Remote Log Retrieval Tasks
	h.mux.HandleFunc("POST /v1/diagnostics/log-tasks", h.handleCreateRemoteLogTask)
	h.mux.HandleFunc("GET /v1/diagnostics/log-tasks", h.withPerm(auth.PermReadAnalytics, h.handleListRemoteLogTasks))
	h.mux.HandleFunc("GET /v1/diagnostics/log-tasks/pending", h.withPerm(auth.PermIngest, h.handlePollPendingLogTasks))
	h.mux.HandleFunc("POST /v1/diagnostics/log-tasks/{task_id}/upload", h.withPerm(auth.PermIngest, h.handleUploadRemoteLog))
	h.mux.HandleFunc("GET /v1/diagnostics/log-tasks/{task_id}/content", h.handleGetRemoteLogContent)

	// Full OTLP/HTTP JSON Interoperability
	h.mux.HandleFunc("POST /v1/otlp/v1/traces", h.withPerm(auth.PermIngest, h.handleOTLPTraces))
	h.mux.HandleFunc("POST /v1/otlp/v1/logs", h.withPerm(auth.PermIngest, h.handleOTLPLogs))
	h.mux.HandleFunc("GET /v1/otlp/export", h.withPerm(auth.PermReadAnalytics, h.handleOTLPExportMetrics))
	h.mux.HandleFunc("GET /v1/otlp/export/traces", h.withPerm(auth.PermReadAnalytics, h.handleOTLPExportTraces))
}

func (h *Handler) handleListCPUProfiles(w http.ResponseWriter, r *http.Request) {
	f, ok := h.parseFilterOrWriteError(w, r)
	if !ok {
		return
	}
	runtime := strings.TrimSpace(r.URL.Query().Get("runtime"))
	limit := 25
	if raw := r.URL.Query().Get("limit"); raw != "" {
		if n, err := strconv.Atoi(raw); err == nil && n > 0 && n <= 100 {
			limit = n
		}
	}
	list, err := h.store.QueryCPUProfiles(r.Context(), f, runtime, limit)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "query_failed", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"profiles": list})
}

func (h *Handler) handleGetFlamegraph(w http.ResponseWriter, r *http.Request) {
	profileID := r.PathValue("profile_id")
	rec, ok, err := h.store.GetCPUProfile(r.Context(), profileID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "query_failed", err.Error())
		return
	}
	if !ok {
		writeError(w, http.StatusNotFound, "profile_not_found", "cpu profile not found")
		return
	}
	if _, allowed := h.resolveAppScopeOrWriteError(w, r, rec.AppID); !allowed {
		return
	}
	fg := profiler.BuildFlamegraph(r.Context(), *rec, h.symbolicator)
	writeJSON(w, http.StatusOK, fg)
}

func (h *Handler) handleListHeapSnapshots(w http.ResponseWriter, r *http.Request) {
	f, ok := h.parseFilterOrWriteError(w, r)
	if !ok {
		return
	}
	list, err := h.store.QueryHeapSnapshots(r.Context(), f, 25)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "query_failed", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"snapshots": list})
}

func (h *Handler) handleCompareHeapSnapshots(w http.ResponseWriter, r *http.Request) {
	var req struct {
		AppID            string `json:"app_id"`
		Platform         string `json:"platform"`
		Env              string `json:"env"`
		BaselineVersion  string `json:"baseline_version"`
		CandidateVersion string `json:"candidate_version"`
		Scene            string `json:"scene,omitempty"`
	}
	if err := json.NewDecoder(io.LimitReader(r.Body, 1<<20)).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_json", err.Error())
		return
	}
	if req.Platform != "android" && req.Platform != "ios" {
		writeError(w, http.StatusBadRequest, "invalid_request", "platform must be android or ios")
		return
	}
	if req.BaselineVersion == "" || req.CandidateVersion == "" {
		writeError(w, http.StatusBadRequest, "invalid_request", "baseline_version and candidate_version are required")
		return
	}
	scopedAppID, ok := h.resolveAppScopeOrWriteError(w, r, req.AppID)
	if !ok {
		return
	}
	req.AppID = scopedAppID
	if req.Env == "" {
		req.Env = "prod"
	}
	baseSnaps, err := h.store.QueryHeapSnapshots(r.Context(), storage.QueryFilter{
		AppID: req.AppID, Platform: req.Platform, Env: req.Env, AppVersion: req.BaselineVersion, Scene: req.Scene,
	}, 50)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "query_failed", err.Error())
		return
	}
	candSnaps, err := h.store.QueryHeapSnapshots(r.Context(), storage.QueryFilter{
		AppID: req.AppID, Platform: req.Platform, Env: req.Env, AppVersion: req.CandidateVersion, Scene: req.Scene,
	}, 50)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "query_failed", err.Error())
		return
	}
	diff := profiler.CompareHeapSnapshots(r.Context(), req.Platform, req.BaselineVersion, req.CandidateVersion, baseSnaps, candSnaps, h.symbolicator)
	writeJSON(w, http.StatusOK, diff)
}

func (h *Handler) handleCreateRemoteLogTask(w http.ResponseWriter, r *http.Request) {
	var req struct {
		AppID      string `json:"app_id"`
		Platform   string `json:"platform"`
		TargetType string `json:"target_type"`
		TargetHash string `json:"target_hash"`
		Reason     string `json:"reason"`
		MaxBytes   int64  `json:"max_bytes,omitempty"`
		TTLSec     int64  `json:"ttl_sec,omitempty"`
	}
	if err := json.NewDecoder(io.LimitReader(r.Body, 1<<20)).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_json", err.Error())
		return
	}
	principal, status, code, msg := h.authz.Authorize(r, auth.PermSessionLookup, req.AppID)
	if status != 0 {
		writeError(w, status, code, msg)
		return
	}
	if len(strings.TrimSpace(req.Reason)) < 4 {
		writeError(w, http.StatusBadRequest, "missing_audit_reason", "audit reason (min 4 chars) is required to create a remote log task")
		return
	}
	now := time.Now().UTC().UnixMilli()
	ttlMS := req.TTLSec * 1000
	if ttlMS <= 0 || ttlMS > 24*3600*1000 {
		ttlMS = 3600_000
	}
	// Fail-closed audit log recorded before creating task.
	if err := h.meta.AppendAuditLog(r.Context(), storage.AuditLogEntry{
		TimestampMS: now,
		Actor:       principal.Actor,
		Role:        string(principal.Role),
		Action:      "remote_log_request",
		TargetType:  req.TargetType,
		TargetHash:  req.TargetHash,
		Reason:      strings.TrimSpace(req.Reason),
		RemoteIP:    r.RemoteAddr,
		ResultCount: 1,
	}); err != nil {
		writeError(w, http.StatusInternalServerError, "audit_log_failed", err.Error())
		return
	}

	task, err := h.meta.CreateRemoteLogTask(r.Context(), storage.RemoteLogTask{
		AppID:       req.AppID,
		Platform:    req.Platform,
		TargetType:  req.TargetType,
		TargetHash:  strings.TrimSpace(req.TargetHash),
		Reason:      strings.TrimSpace(req.Reason),
		RequestedBy: principal.Actor,
		MaxBytes:    req.MaxBytes,
		CreatedAtMS: now,
		ExpiresAtMS: now + ttlMS,
	})
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid_task", err.Error())
		return
	}
	writeJSON(w, http.StatusCreated, task)
}

func (h *Handler) handleListRemoteLogTasks(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	tasks, err := h.meta.ListRemoteLogTasks(r.Context(), q.Get("app_id"), q.Get("platform"))
	if err != nil {
		writeError(w, http.StatusInternalServerError, "query_failed", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"tasks": tasks})
}

func (h *Handler) handlePollPendingLogTasks(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	tasks, err := h.meta.PollPendingLogTasks(
		r.Context(),
		q.Get("app_id"),
		q.Get("platform"),
		q.Get("install_hash"),
		q.Get("user_hash"),
		time.Now().UTC().UnixMilli(),
	)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "poll_failed", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"tasks": tasks})
}

func (h *Handler) handleUploadRemoteLog(w http.ResponseWriter, r *http.Request) {
	taskID := r.PathValue("task_id")
	reader, closer, err := openBoundedBody(r, h.cfg.MaxPayloadSize)
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid_encoding", err.Error())
		return
	}
	defer closer()

	raw, err := io.ReadAll(io.LimitReader(reader, h.cfg.MaxPayloadSize+1))
	if err != nil {
		writeError(w, http.StatusBadRequest, "read_failed", err.Error())
		return
	}
	if int64(len(raw)) > h.cfg.MaxPayloadSize {
		writeError(w, http.StatusRequestEntityTooLarge, "payload_too_large", "remote log payload exceeds limit")
		return
	}
	sum := sha256.Sum256(raw)
	digest := hex.EncodeToString(sum[:])

	completed, err := h.meta.CompleteRemoteLogTask(r.Context(), taskID, raw, digest, time.Now().UTC().UnixMilli())
	if err != nil {
		writeError(w, http.StatusBadRequest, "upload_failed", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, completed)
}

func (h *Handler) handleGetRemoteLogContent(w http.ResponseWriter, r *http.Request) {
	taskID := r.PathValue("task_id")
	reason := strings.TrimSpace(r.URL.Query().Get("reason"))
	principal, status, code, msg := h.authz.Authorize(r, auth.PermSessionLookup, r.URL.Query().Get("app_id"))
	if status != 0 {
		writeError(w, status, code, msg)
		return
	}
	if len(reason) < 4 {
		writeError(w, http.StatusBadRequest, "missing_audit_reason", "audit reason (min 4 chars) is required to inspect remote logs")
		return
	}
	task, content, ok, err := h.meta.GetRemoteLogContent(r.Context(), taskID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "read_failed", err.Error())
		return
	}
	if !ok {
		writeError(w, http.StatusNotFound, "task_not_found", "remote log task not found")
		return
	}
	if err := h.meta.AppendAuditLog(r.Context(), storage.AuditLogEntry{
		TimestampMS: time.Now().UTC().UnixMilli(),
		Actor:       principal.Actor,
		Role:        string(principal.Role),
		Action:      "remote_log_read",
		TargetType:  task.TargetType,
		TargetHash:  task.TargetHash,
		Reason:      reason,
		RemoteIP:    r.RemoteAddr,
		ResultCount: len(content),
	}); err != nil {
		writeError(w, http.StatusInternalServerError, "audit_log_failed", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"task":    task,
		"content": string(content),
	})
}

func (h *Handler) handleOTLPTraces(w http.ResponseWriter, r *http.Request) {
	reader, closer, err := openBoundedBody(r, h.cfg.MaxPayloadSize)
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid_encoding", err.Error())
		return
	}
	defer closer()

	var req otlp.ExportTraceServiceRequest
	if err := json.NewDecoder(io.LimitReader(reader, h.cfg.MaxPayloadSize)).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_otlp_json", err.Error())
		return
	}
	batches, err := otlp.TranslateTraces(req)
	if err != nil {
		writeError(w, http.StatusBadRequest, "translate_failed", err.Error())
		return
	}
	accepted, duplicates, rejected := 0, 0, 0
	for _, b := range batches {
		if _, status, code, msg := h.authz.Authorize(r, auth.PermIngest, b.Resource.AppID); status != 0 {
			writeError(w, status, code, msg)
			return
		}
		res, err := h.store.IngestBatch(r.Context(), b)
		if err != nil {
			rejected += len(b.Events)
			continue
		}
		accepted += res.Accepted
		duplicates += res.Duplicates
		rejected += res.Rejected
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"partialSuccess": map[string]any{"rejectedSpans": rejected},
		"caliper":        map[string]any{"accepted": accepted, "duplicates": duplicates, "rejected": rejected},
	})
}

func (h *Handler) handleOTLPLogs(w http.ResponseWriter, r *http.Request) {
	reader, closer, err := openBoundedBody(r, h.cfg.MaxPayloadSize)
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid_encoding", err.Error())
		return
	}
	defer closer()

	var req otlp.ExportLogsServiceRequest
	if err := json.NewDecoder(io.LimitReader(reader, h.cfg.MaxPayloadSize)).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_otlp_json", err.Error())
		return
	}
	batches, err := otlp.TranslateLogs(req)
	if err != nil {
		writeError(w, http.StatusBadRequest, "translate_failed", err.Error())
		return
	}
	accepted, rejected := 0, 0
	for _, b := range batches {
		if _, status, code, msg := h.authz.Authorize(r, auth.PermIngest, b.Resource.AppID); status != 0 {
			writeError(w, status, code, msg)
			return
		}
		res, err := h.store.IngestBatch(r.Context(), b)
		if err != nil {
			rejected += len(b.Events)
			continue
		}
		accepted += res.Accepted
		rejected += res.Rejected
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"partialSuccess": map[string]any{"rejectedLogRecords": rejected},
		"caliper":        map[string]any{"accepted": accepted, "rejected": rejected},
	})
}

func (h *Handler) handleOTLPExportMetrics(w http.ResponseWriter, r *http.Request) {
	f, ok := h.parseFilterOrWriteError(w, r)
	if !ok {
		return
	}
	ov, err := h.engine.Overview(r.Context(), f)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "export_failed", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, otlp.ExportOverviewAsOTLPMetrics(f.AppID, ov))
}

func (h *Handler) handleOTLPExportTraces(w http.ResponseWriter, r *http.Request) {
	f, ok := h.parseFilterOrWriteError(w, r)
	if !ok {
		return
	}
	q := r.URL.Query()
	op := q.Get("operation")
	traceID := strings.ToLower(strings.TrimSpace(q.Get("trace_id")))
	limit := 100
	if raw := q.Get("limit"); raw != "" {
		if parsed, convErr := strconv.Atoi(raw); convErr == nil && parsed > 0 && parsed <= 200 {
			limit = parsed
		}
	}
	samples, err := h.store.QueryNetworkSamples(r.Context(), f, op, false, limit)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "export_failed", err.Error())
		return
	}
	if traceID != "" {
		filtered := make([]storage.NetworkTransportSample, 0, len(samples))
		for _, smp := range samples {
			if strings.EqualFold(smp.TraceID, traceID) {
				filtered = append(filtered, smp)
			}
		}
		samples = filtered
	}
	var spans []storage.SpanRecord
	if traceID != "" {
		if sp, spErr := h.store.QueryTraceSpans(r.Context(), f, traceID, limit); spErr == nil {
			spans = sp
		}
	} else if traces, trErr := h.store.QueryRecentTraces(r.Context(), f, 20); trErr == nil {
		for _, tr := range traces {
			if len(spans) >= limit {
				break
			}
			if sp, spErr := h.store.QueryTraceSpans(r.Context(), f, tr.TraceID, limit-len(spans)); spErr == nil {
				spans = append(spans, sp...)
			}
		}
	}
	writeJSON(w, http.StatusOK, otlp.MergeOTLPTraces(
		otlp.ExportNetworkSamplesAsOTLPTraces(f.AppID, samples),
		otlp.ExportSpansAsOTLPTraces(f.AppID, spans),
	))
}

// handleListDiagnosticArtifacts returns masked crash screenshot / layout snapshot metadata
// (optionally scoped to one trigger event). Pseudonymous install hashes are never exposed here.
func (h *Handler) handleListDiagnosticArtifacts(w http.ResponseWriter, r *http.Request) {
	f, ok := h.parseFilterOrWriteError(w, r)
	if !ok {
		return
	}
	triggerEventID := strings.TrimSpace(r.URL.Query().Get("trigger_event_id"))
	if triggerEventID != "" && (len(triggerEventID) < 8 || len(triggerEventID) > 64) {
		writeError(w, http.StatusBadRequest, "invalid_trigger_event_id", "trigger_event_id must be 8-64 chars")
		return
	}
	list, err := h.store.QueryDiagnosticArtifacts(r.Context(), f, triggerEventID, 50)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "query_failed", err.Error())
		return
	}
	for i := range list {
		list[i].InstallHash = ""
	}
	writeJSON(w, http.StatusOK, map[string]any{"artifacts": list})
}

func isValidW3CTraceID(s string) bool {
	if len(s) != 32 || s == "00000000000000000000000000000000" {
		return false
	}
	for _, r := range s {
		if !((r >= '0' && r <= '9') || (r >= 'a' && r <= 'f')) {
			return false
		}
	}
	return true
}

func (h *Handler) handleScreenLoads(w http.ResponseWriter, r *http.Request) {
	f, ok := h.parseFilterOrWriteError(w, r)
	if !ok {
		return
	}
	screens, err := h.engine.ScreenLoads(r.Context(), f)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "query_failed", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"screens": screens})
}

func (h *Handler) handleSpanMetrics(w http.ResponseWriter, r *http.Request) {
	f, ok := h.parseFilterOrWriteError(w, r)
	if !ok {
		return
	}
	limit := 100
	if raw := r.URL.Query().Get("limit"); raw != "" {
		if n, err := strconv.Atoi(raw); err == nil && n > 0 && n <= 200 {
			limit = n
		}
	}
	spans, err := h.engine.SpanMetrics(r.Context(), f, limit)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "query_failed", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"count": len(spans), "spans": spans})
}

func (h *Handler) handleListTraces(w http.ResponseWriter, r *http.Request) {
	f, ok := h.parseFilterOrWriteError(w, r)
	if !ok {
		return
	}
	limit := 50
	if raw := r.URL.Query().Get("limit"); raw != "" {
		if n, err := strconv.Atoi(raw); err == nil && n > 0 && n <= 200 {
			limit = n
		}
	}
	traces, err := h.store.QueryRecentTraces(r.Context(), f, limit)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "query_failed", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"traces": traces})
}

func (h *Handler) handleGetTraceSpans(w http.ResponseWriter, r *http.Request) {
	f, ok := h.parseFilterOrWriteError(w, r)
	if !ok {
		return
	}
	traceID := strings.ToLower(strings.TrimSpace(r.PathValue("trace_id")))
	if !isValidW3CTraceID(traceID) {
		writeError(w, http.StatusBadRequest, "invalid_trace_id", "trace_id must be 32 non-zero lowercase hex characters")
		return
	}
	limit := 500
	if raw := r.URL.Query().Get("limit"); raw != "" {
		if n, err := strconv.Atoi(raw); err == nil && n > 0 && n <= 1000 {
			limit = n
		}
	}
	spans, err := h.store.QueryTraceSpans(r.Context(), f, traceID, limit)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "query_failed", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"trace_id": traceID,
		"spans":    spans,
	})
}

// handleUploadDiagnosticArtifact ingests the masked binary payload (screenshot or layout snapshot JSON)
// corresponding to a previously ingested diagnostic_artifact metadata event, verifying exact SHA-256 and
// Zero-PII masked=true before persisting to objectstore.Store.
func (h *Handler) handleUploadDiagnosticArtifact(w http.ResponseWriter, r *http.Request) {
	eventID := strings.TrimSpace(r.PathValue("event_id"))
	art, found, err := h.store.GetDiagnosticArtifact(r.Context(), eventID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "lookup_failed", err.Error())
		return
	}
	if !found || art == nil {
		writeError(w, http.StatusNotFound, "artifact_not_found", "diagnostic_artifact metadata event must be ingested before uploading binary content")
		return
	}
	if !art.Masked {
		writeError(w, http.StatusBadRequest, "unmasked_artifact_rejected", "unmasked artifacts are strictly rejected by Zero-PII policy")
		return
	}
	maxBytes := int64(protocol.MaxDiagnosticArtifactBytes)
	reader, closer, err := openBoundedBody(r, maxBytes)
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid_encoding", err.Error())
		return
	}
	defer closer()

	raw, err := io.ReadAll(io.LimitReader(reader, maxBytes+1))
	if err != nil {
		writeError(w, http.StatusBadRequest, "read_failed", err.Error())
		return
	}
	if int64(len(raw)) == 0 {
		writeError(w, http.StatusBadRequest, "empty_payload", "artifact binary payload must not be empty")
		return
	}
	if int64(len(raw)) > maxBytes {
		writeError(w, http.StatusRequestEntityTooLarge, "payload_too_large", "artifact payload exceeds 2 MiB cap")
		return
	}
	if art.SizeBytes > 0 && int64(len(raw)) != art.SizeBytes {
		writeError(w, http.StatusBadRequest, "size_mismatch", "uploaded payload size does not match metadata size_bytes")
		return
	}
	sum := sha256.Sum256(raw)
	digest := hex.EncodeToString(sum[:])
	if !strings.EqualFold(digest, art.SHA256) {
		writeError(w, http.StatusBadRequest, "sha256_mismatch", "uploaded payload sha256 does not match metadata sha256")
		return
	}
	if _, err := h.meta.SaveDiagnosticArtifactBlob(r.Context(), art.EventID, art.ContentType, raw); err != nil {
		writeError(w, http.StatusInternalServerError, "store_failed", err.Error())
		return
	}
	if err := h.store.MarkDiagnosticArtifactUploaded(r.Context(), art.EventID); err != nil {
		writeError(w, http.StatusInternalServerError, "mark_uploaded_failed", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"event_id":      art.EventID,
		"artifact_type": art.ArtifactType,
		"content_type":  art.ContentType,
		"size_bytes":    len(raw),
		"sha256":        digest,
		"masked":        true,
		"upload_status": "uploaded",
	})
}

// handleGetDiagnosticArtifactContent serves an uploaded masked screenshot or layout snapshot JSON
// after enforcing RBAC (PermSessionLookup) and persisting an immutable audit trail entry.
func (h *Handler) handleGetDiagnosticArtifactContent(w http.ResponseWriter, r *http.Request) {
	eventID := strings.TrimSpace(r.PathValue("event_id"))
	reason := strings.TrimSpace(r.URL.Query().Get("reason"))
	principal, _, status, code, msg := h.authz.AuthorizeScoped(r, auth.PermSessionLookup, strings.TrimSpace(r.URL.Query().Get("app_id")))
	if status != 0 {
		writeError(w, status, code, msg)
		return
	}
	if len(reason) < 4 {
		writeError(w, http.StatusBadRequest, "missing_audit_reason", "audit reason (min 4 chars) is strictly required to view diagnostic artifact content")
		return
	}
	art, found, err := h.store.GetDiagnosticArtifact(r.Context(), eventID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "lookup_failed", err.Error())
		return
	}
	if !found || art == nil {
		writeError(w, http.StatusNotFound, "artifact_not_found", "diagnostic artifact not found")
		return
	}
	if _, appStatus, appCode, appMsg := auth.ResolveAppScope(principal, art.AppID); appStatus != 0 {
		writeError(w, appStatus, appCode, appMsg)
		return
	}
	if !art.Masked {
		writeError(w, http.StatusForbidden, "unmasked_artifact_blocked", "unmasked artifacts cannot be served")
		return
	}
	data, ok, err := h.meta.GetDiagnosticArtifactBlob(r.Context(), art.EventID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "blob_read_failed", err.Error())
		return
	}
	if !ok {
		writeError(w, http.StatusNotFound, "artifact_blob_missing", "artifact binary content has not been uploaded yet")
		return
	}
	if err := h.meta.AppendAuditLog(r.Context(), storage.AuditLogEntry{
		TimestampMS: time.Now().UTC().UnixMilli(),
		Actor:       principal.Actor,
		Role:        string(principal.Role),
		Action:      "artifact_view",
		TargetType:  "diagnostic_artifact",
		TargetHash:  art.EventID,
		Reason:      reason,
		RemoteIP:    r.RemoteAddr,
		ResultCount: 1,
	}); err != nil {
		writeError(w, http.StatusInternalServerError, "audit_log_failed", "refusing to serve artifact without persisted audit entry: "+err.Error())
		return
	}
	w.Header().Set("Content-Type", art.ContentType)
	w.Header().Set("Content-Security-Policy", "default-src 'none'; sandbox")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(data)
}
