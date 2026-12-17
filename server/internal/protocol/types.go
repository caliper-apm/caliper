package protocol

import (
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"regexp"

	"github.com/caliper-apm/caliper/server/internal/contract"
)

var stallAddress = regexp.MustCompile(`^(?:0[xX])?[[:xdigit:]]{1,16}$`)

const (
	CurrentSchemaVersion     = 1
	MaxBatchEvents           = 200
	MaxPayloadBytes          = 2 * 1024 * 1024 // 2 MiB uncompressed cap per request
	MaxBreadcrumbs           = 200
	MaxBreadcrumbCategoryLen = 32
	MaxBreadcrumbMessageLen  = 256
	MaxBreadcrumbsBytes      = 32 * 1024
)

// Supported event kinds matching spec/protocol/envelope.schema.json.
const (
	KindStartup        = "startup"
	KindCrash          = "crash"
	KindANR            = "anr"
	KindAbnormalExit   = "abnormal_exit"
	KindFluencyWindow  = "fluency_window"
	KindResourceWindow = "resource_window"
	KindJSLongTask     = "js_longtask_window"
	KindNetworkSummary = "network_summary"
	KindNetworkStage   = "network_transport"
	KindCustomScene    = "custom_scene"
	KindCPUProfile     = "cpu_profile"
	KindHeapSnapshot   = "heap_snapshot"

	KindScreenLoad         = "screen_load"
	KindSpan               = "span"
	KindDiagnosticArtifact = "diagnostic_artifact"
)

// Bounds for generic spans and diagnostic artifact metadata.
const (
	MaxSpanAttributes          = 16
	MaxSpanCheckpoints         = 16
	MaxSpanAttrValueLen        = 128
	MaxDiagnosticArtifactBytes = 2 * 1024 * 1024
	MaxArtifactDimensionPx     = 8192
)

var (
	reRetainer  = regexp.MustCompile(`^[a-zA-Z_$][a-zA-Z0-9_$./<>#:\[\]-]*$`)
	reHexHash   = regexp.MustCompile(`^[a-fA-F0-9]{7,64}$`)
	reInstall   = regexp.MustCompile(`^[a-f0-9]{16,64}$`)
	reSessionID = regexp.MustCompile(`^[A-Za-z0-9-]{8,64}$`)
	reTraceID   = regexp.MustCompile(`^[a-f0-9]{32}$`)
	reSpanID    = regexp.MustCompile(`^[a-f0-9]{16}$`)
	reSpanAttr  = regexp.MustCompile(`^[a-z0-9_.]{1,32}$`)
	reSHA256    = regexp.MustCompile(`^[a-f0-9]{64}$`)
)

// ValidSessionID reports whether s is a valid 8-64 character alphanumeric/hyphen session identifier.
func ValidSessionID(s string) bool {
	return reSessionID.MatchString(s)
}

const (
	zeroTraceID = "00000000000000000000000000000000"
	zeroSpanID  = "0000000000000000"
)

// BatchEnvelope is the top-level ingestion payload sent by Native & RN SDKs.
type BatchEnvelope struct {
	SchemaVersion int      `json:"schema_version"`
	SentAtMS      int64    `json:"sent_at_ms"`
	Resource      Resource `json:"resource"`
	Events        []Event  `json:"events"`
}

// Resource binds every ingested batch to an exact build and platform identity.
type Resource struct {
	AppID       string `json:"app_id"`
	Platform    string `json:"platform"` // "android" | "ios"
	Env         string `json:"env"`      // "prod" | "staging" | "dev"
	AppVersion  string `json:"app_version"`
	BuildNumber string `json:"build_number"`
	GitSHA      string `json:"git_sha,omitempty"`
	SymbolID    string `json:"symbol_id,omitempty"`
	Adapter     string `json:"adapter,omitempty"` // "native" | "react-native" | "flutter"
	SDKName     string `json:"sdk_name"`
	SDKVersion  string `json:"sdk_version"`
	InstallHash string `json:"install_hash"`
	UserHash    string `json:"user_hash,omitempty"` // optional client-hashed UID (never raw PII)
	OSVersion   string `json:"os_version,omitempty"`
	DeviceModel string `json:"device_model,omitempty"`
}

// Event is one bounded telemetry record inside a batch.
type Event struct {
	EventID         string          `json:"event_id"`
	Kind            string          `json:"kind"`
	OccurredAtMS    int64           `json:"occurred_at_ms"`
	ContractVersion int             `json:"contract_version"`
	Scene           string          `json:"scene,omitempty"`
	WindowID        string          `json:"window_id,omitempty"`
	SessionID       string          `json:"session_id,omitempty"`
	PolicyID        string          `json:"policy_id,omitempty"`
	SampleRatePPM   int             `json:"sample_rate_ppm,omitempty"`
	Payload         json.RawMessage `json:"payload"`
}

// StartupPayload tracks single-anchor multi-stage startup timing.
type StartupPayload struct {
	TotalDurationMS float64  `json:"total_duration_ms"`
	NativeInitMS    *float64 `json:"native_init_ms,omitempty"`
	RuntimeInitMS   *float64 `json:"runtime_init_ms,omitempty"`
	FirstFrameMS    *float64 `json:"first_frame_ms,omitempty"`
	ColdStart       bool     `json:"cold_start"`
	LaunchType      string   `json:"launch_type,omitempty"` // "cold" | "warm" | "hot"
	StartAnchor     string   `json:"start_anchor"`
	EndAnchor       string   `json:"end_anchor"`
	Result          string   `json:"result"` // "success" | "aborted" | "timeout"
}

// EffectiveLaunchType returns launch_type if explicitly set, "cold" for legacy
// cold_start=true payloads, or "" for legacy non-cold payloads with unknown type.
func (p StartupPayload) EffectiveLaunchType() string {
	if p.LaunchType != "" {
		return p.LaunchType
	}
	if p.ColdStart {
		return "cold"
	}
	return ""
}

// StackFrame represents one raw or symbolicated frame.
type StackFrame struct {
	AddressKind string `json:"address_kind,omitempty"` // pc or unadjusted return address
	Module      string `json:"module,omitempty"`
	Symbol      string `json:"symbol"`
	File        string `json:"file,omitempty"`
	Line        int    `json:"line,omitempty"`
	Address     string `json:"address,omitempty"`
	BuildID     string `json:"build_id,omitempty"` // Optional ELF GNU build-id or Mach-O LC_UUID for exact multi-ABI DWARF matching
	InApp       bool   `json:"in_app,omitempty"`
	Inlined     bool   `json:"inlined,omitempty"`
}

// Breadcrumb records a bounded trail of pre-fault lifecycle/user events.
type Breadcrumb struct {
	TimestampMS int64  `json:"timestamp_ms"`
	Category    string `json:"category"`
	Message     string `json:"message"`
}

// StabilityPayload covers crash, ANR, and abnormal_exit records.
type StabilityPayload struct {
	Fingerprint       string       `json:"fingerprint"`
	Title             string       `json:"title"`
	Fatal             bool         `json:"fatal"`
	ExceptionType     string       `json:"exception_type,omitempty"`
	ThreadName        string       `json:"thread_name,omitempty"`
	ExitReason        string       `json:"exit_reason,omitempty"`
	ProcessImportance string       `json:"process_importance,omitempty"`
	Frames            []StackFrame `json:"frames"`
	Breadcrumbs       []Breadcrumb `json:"breadcrumbs,omitempty"`
}

// FluencyWindowPayload tracks frame rendering smoothness and optional same-window stall stack.
type FluencyWindowPayload struct {
	Algorithm            string       `json:"algorithm"` // android_frame_metrics_deadline | android_frame_metrics_heuristic | ios_display_link | flutter_frame_timings
	WindowDurationMS     int64        `json:"window_duration_ms"`
	FrameCount           int64        `json:"frame_count"`
	JankFrameCount       int64        `json:"jank_frame_count"`
	SevereJankFrameCount int64        `json:"severe_jank_frame_count,omitempty"`
	UIJankFrameCount     int64        `json:"ui_jank_frame_count,omitempty"`
	RasterJankFrameCount int64        `json:"raster_jank_frame_count,omitempty"`
	RefreshRateHz        float64      `json:"refresh_rate_hz,omitempty"`
	FrameDurationBuckets []int64      `json:"frame_duration_buckets,omitempty"`
	StallFrames          []StackFrame `json:"stall_frames,omitempty"`
	StallStack           []string     `json:"stall_stack,omitempty"`
}

// ResourceWindowPayload tracks low-frequency process CPU and resident memory readings.
type ResourceWindowPayload struct {
	WindowDurationMS int64   `json:"window_duration_ms"`
	CPUPct           float64 `json:"cpu_pct"`
	MemoryKind       string  `json:"memory_kind"` // android_pss_kib | android_rss_kib | ios_phys_footprint_kib
	MemoryPeakKiB    float64 `json:"memory_peak_kib"`
	MemoryAvgKiB     float64 `json:"memory_avg_kib,omitempty"`
	SampleCount      int     `json:"sample_count"`
}

// JSLongTaskPayload tracks React Native JS main-thread blocking windows (optional RN adapter).
type JSLongTaskPayload struct {
	WindowDurationMS int64   `json:"window_duration_ms"`
	LongTaskCount    int64   `json:"longtask_count"`
	TotalBlockingMS  float64 `json:"total_blocking_ms"`
	MaxTaskMS        float64 `json:"max_task_ms"`
	DroppedEntries   int64   `json:"dropped_entries,omitempty"`
}

// NetworkFailureCounts breaks down logical API call failures by domain.
type NetworkFailureCounts struct {
	HTTP     int64 `json:"http,omitempty"`
	Business int64 `json:"business,omitempty"`
	Parse    int64 `json:"parse,omitempty"`
	Network  int64 `json:"network,omitempty"`
	Timeout  int64 `json:"timeout,omitempty"`
}

// Total returns total failed calls across all failure domains.
func (f NetworkFailureCounts) Total() int64 {
	return f.HTTP + f.Business + f.Parse + f.Network + f.Timeout
}

// NetworkSummaryPayload tracks allowlisted logical API denominator & latency histogram per window.
type NetworkSummaryPayload struct {
	WindowDurationMS int64                `json:"window_duration_ms"`
	CallCount        int64                `json:"call_count"`
	FailureCounts    NetworkFailureCounts `json:"failure_counts"`
	DurationBuckets  []int64              `json:"duration_buckets"`
	DurationSumMS    float64              `json:"duration_sum_ms"`
}

// NetworkTransportPayload tracks sampled Native transport stages (OkHttp / URLSession).
type NetworkTransportPayload struct {
	Operation        string   `json:"operation"`
	Method           string   `json:"method"`
	StatusCode       int      `json:"status_code,omitempty"`
	Result           string   `json:"result"` // "success" | "failed" | "timeout" | "cancelled"
	DNSMS            *float64 `json:"dns_ms,omitempty"`
	TCPMS            *float64 `json:"tcp_ms,omitempty"`
	TLSMS            *float64 `json:"tls_ms,omitempty"`
	TTFBMS           *float64 `json:"ttfb_ms,omitempty"`
	BodyMS           *float64 `json:"body_ms,omitempty"`
	TotalMS          float64  `json:"total_ms"`
	ConnectionReused bool     `json:"connection_reused,omitempty"`
	Protocol         string   `json:"protocol,omitempty"`
	NetworkType      string   `json:"network_type,omitempty"`
	TraceID          string   `json:"trace_id,omitempty"` // W3C Trace Context 32 lower-hex trace-id
	SpanID           string   `json:"span_id,omitempty"`  // W3C Trace Context 16 lower-hex parent-id/span-id
}

// SceneStage captures one ordered stage duration inside a custom business journey trace.
type SceneStage struct {
	Name       string  `json:"name"`
	DurationMS float64 `json:"duration_ms"`
}

// CustomScenePayload tracks arbitrary business journeys with explicit start/terminal outcome
// and optional ordered child stage durations for multi-stage waterfall attribution.
type CustomScenePayload struct {
	AttemptID      string       `json:"attempt_id,omitempty"`
	BudgetMS       int          `json:"budget_ms,omitempty"`
	FeedbackMS     *float64     `json:"feedback_ms,omitempty"`
	Experiment     string       `json:"experiment,omitempty"`
	Variant        string       `json:"variant,omitempty"`
	DeviceTier     string       `json:"device_tier,omitempty"`
	NetworkQuality string       `json:"network_quality,omitempty"`
	Transfers      []Transfer   `json:"transfers,omitempty"`
	JourneyName    string       `json:"journey_name"`
	Status         string       `json:"status"` // "success" | "failure" | "cancelled" | "timeout"
	DurationMS     *float64     `json:"duration_ms,omitempty"`
	ErrorCode      string       `json:"error_code,omitempty"`
	Stages         []SceneStage `json:"stages,omitempty"`
}

// ProfileStackSample holds one folded root-to-leaf callstack and sample count for CPU flamegraphs.
type ProfileStackSample struct {
	Frames  []string `json:"frames"` // root-to-leaf frame strings (raw or obfuscated)
	Samples int64    `json:"samples"`
}

// CPUProfilePayload captures bounded Native (ART/mach), Hermes JS, or Dart sampling CPU profiles.
type CPUProfilePayload struct {
	Runtime          string               `json:"runtime"` // "native" | "hermes" | "dart"
	ThreadName       string               `json:"thread_name,omitempty"`
	SampleIntervalMS int                  `json:"sample_interval_ms"`
	DurationMS       int64                `json:"duration_ms"`
	TotalSamples     int64                `json:"total_samples"`
	Stacks           []ProfileStackSample `json:"stacks"`
}

// HeapDominator summarizes retained bytes for one class/type without uploading raw object values/PII.
type HeapDominator struct {
	ClassName     string   `json:"class_name"`
	InstanceCount int64    `json:"instance_count"`
	RetainedKiB   float64  `json:"retained_kib"`
	RetainerPath  []string `json:"retainer_path,omitempty"`
}

// HeapSnapshotPayload captures privacy-safe trimmed heap/OOM dominator diagnostics.
type HeapSnapshotPayload struct {
	TriggerReason     string          `json:"trigger_reason"` // "oom_warning" | "high_watermark" | "manual"
	MemoryKind        string          `json:"memory_kind"`    // android_pss_kib | ios_phys_footprint_kib | hermes_heap_kib | dart_heap_kib
	TotalAllocatedKiB float64         `json:"total_allocated_kib"`
	TotalRetainedKiB  float64         `json:"total_retained_kib"`
	MemoryLimitKiB    float64         `json:"memory_limit_kib,omitempty"`
	Dominators        []HeapDominator `json:"dominators"`
}

// ScreenLoadPayload tracks Time to Initial Display (TTID) and optional Time to Full Display (TTFD)
// for one screen. TTID is required on success; TTFD is never imputed.
type ScreenLoadPayload struct {
	ScreenName string   `json:"screen_name"`
	TTIDMS     *float64 `json:"ttid_ms,omitempty"`
	TTFDMS     *float64 `json:"ttfd_ms,omitempty"`
	Result     string   `json:"result"` // "success" | "aborted" | "timeout"
}

// SpanCheckpoint marks a named point in time relative to a span's start.
type SpanCheckpoint struct {
	Name     string  `json:"name"`
	OffsetMS float64 `json:"offset_ms"`
}

// SpanPayload is one bounded generic parent/child span reusing W3C trace/span identifiers.
type SpanPayload struct {
	TraceID      string            `json:"trace_id"`
	SpanID       string            `json:"span_id"`
	ParentSpanID string            `json:"parent_span_id,omitempty"`
	Name         string            `json:"name"`
	StartTimeMS  int64             `json:"start_time_ms"`
	DurationMS   float64           `json:"duration_ms"`
	Status       string            `json:"status"` // "ok" | "error" | "cancelled"
	Attributes   map[string]string `json:"attributes,omitempty"`
	Checkpoints  []SpanCheckpoint  `json:"checkpoints,omitempty"`
}

// DiagnosticArtifactPayload carries metadata for a masked crash screenshot or layout snapshot.
// Unmasked captures are always rejected (Zero-PII default). Binary upload lands separately.
type DiagnosticArtifactPayload struct {
	ArtifactType   string `json:"artifact_type"` // "screenshot" | "layout_snapshot"
	TriggerEventID string `json:"trigger_event_id"`
	TriggerKind    string `json:"trigger_kind"` // "crash" | "anr" | "abnormal_exit"
	ContentType    string `json:"content_type"`
	SizeBytes      int64  `json:"size_bytes"`
	SHA256         string `json:"sha256"`
	Masked         bool   `json:"masked"`
	WidthPx        int    `json:"width_px,omitempty"`
	HeightPx       int    `json:"height_px,omitempty"`
}

// Validate checks top-level envelope and resource identity constraints.
func (b *BatchEnvelope) Validate() error {
	if b.SchemaVersion != CurrentSchemaVersion {
		return fmt.Errorf("unsupported schema_version: %d", b.SchemaVersion)
	}
	if b.SentAtMS <= 0 {
		return errors.New("sent_at_ms must be positive")
	}
	if err := b.Resource.Validate(); err != nil {
		return fmt.Errorf("invalid resource: %w", err)
	}
	if len(b.Events) == 0 || len(b.Events) > MaxBatchEvents {
		return fmt.Errorf("events count must be in [1, %d], got %d", MaxBatchEvents, len(b.Events))
	}
	return nil
}

// Validate checks required build & platform identity fields.
func (r *Resource) Validate() error {
	if r.AppID == "" || len(r.AppID) > 128 {
		return errors.New("app_id is required (max 128 chars)")
	}
	if r.Platform != "android" && r.Platform != "ios" {
		return fmt.Errorf("platform must be android or ios, got %q", r.Platform)
	}
	if r.Env != "prod" && r.Env != "staging" && r.Env != "dev" {
		return fmt.Errorf("env must be prod, staging, or dev, got %q", r.Env)
	}
	if r.AppVersion == "" || len(r.AppVersion) > 64 {
		return errors.New("app_version is required")
	}
	if r.BuildNumber == "" || len(r.BuildNumber) > 64 {
		return errors.New("build_number is required")
	}
	if r.GitSHA != "" && !reHexHash.MatchString(r.GitSHA) {
		return fmt.Errorf("invalid git_sha: %q", r.GitSHA)
	}
	if r.Adapter != "" && r.Adapter != "native" && r.Adapter != "react-native" && r.Adapter != "flutter" {
		return fmt.Errorf("adapter must be native, react-native, or flutter, got %q", r.Adapter)
	}
	if r.SDKName == "" || r.SDKVersion == "" {
		return errors.New("sdk_name and sdk_version are required")
	}
	if !reInstall.MatchString(r.InstallHash) {
		return errors.New("install_hash must be 16-64 lowercase hex characters")
	}
	if r.UserHash != "" && !reInstall.MatchString(r.UserHash) {
		return errors.New("user_hash must be 16-64 lowercase hex characters (never raw PII)")
	}
	return nil
}

// ValidateEvent parses and strictly validates a single event's envelope and typed payload.
func ValidateEvent(e *Event) (any, error) {
	if len(e.EventID) < 8 || len(e.EventID) > 64 {
		return nil, errors.New("event_id must be 8-64 chars")
	}
	if e.OccurredAtMS <= 0 {
		return nil, errors.New("occurred_at_ms must be positive")
	}
	if e.ContractVersion < 1 {
		return nil, errors.New("contract_version must be >= 1")
	}
	if e.SampleRatePPM < 0 || e.SampleRatePPM > contract.MaxSamplingRatePPM {
		return nil, errors.New("sample_rate_ppm out of [0, 1000000]")
	}
	if e.SessionID != "" && !ValidSessionID(e.SessionID) {
		return nil, errors.New("session_id must be 8-64 chars of [A-Za-z0-9-]")
	}
	if len(e.Payload) == 0 {
		return nil, errors.New("payload is required")
	}

	switch e.Kind {
	case KindStartup:
		var p StartupPayload
		if err := json.Unmarshal(e.Payload, &p); err != nil {
			return nil, fmt.Errorf("decode startup: %w", err)
		}
		switch p.LaunchType {
		case "":
		case "cold":
			if !p.ColdStart {
				return nil, errors.New("startup launch_type=cold requires cold_start=true")
			}
		case "warm", "hot":
			if p.ColdStart {
				return nil, fmt.Errorf("startup launch_type=%s requires cold_start=false", p.LaunchType)
			}
		default:
			return nil, fmt.Errorf("invalid startup launch_type %q", p.LaunchType)
		}
		if p.StartAnchor == "" || p.EndAnchor == "" {
			return nil, errors.New("startup anchors are required")
		}
		if p.Result != "success" && p.Result != "aborted" && p.Result != "timeout" {
			return nil, fmt.Errorf("invalid startup result %q", p.Result)
		}
		if !isFiniteNonNeg(p.TotalDurationMS) || p.TotalDurationMS > 600_000 {
			return nil, errors.New("startup total_duration_ms out of [0, 600000]")
		}
		if !contract.ValidateStartupStages(p.TotalDurationMS, p.NativeInitMS, p.RuntimeInitMS, p.FirstFrameMS) {
			return nil, errors.New("startup stage durations violate conservation against total_duration_ms")
		}
		return p, nil

	case KindCrash, KindANR, KindAbnormalExit:
		var p StabilityPayload
		if err := json.Unmarshal(e.Payload, &p); err != nil {
			return nil, fmt.Errorf("decode %s: %w", e.Kind, err)
		}
		if len(p.Fingerprint) < 4 || len(p.Fingerprint) > 128 {
			return nil, errors.New("stability fingerprint must be 4-128 chars")
		}
		if p.Title == "" || len(p.Title) > 256 {
			return nil, errors.New("stability title is required")
		}
		if len(p.Frames) > 128 {
			return nil, errors.New("frames exceed maximum of 128")
		}
		for _, f := range p.Frames {
			if f.AddressKind != "" && f.AddressKind != "pc" && f.AddressKind != "return" {
				return nil, errors.New("unknown frame address_kind")
			}
		}
		if len(p.Breadcrumbs) > MaxBreadcrumbs {
			return nil, fmt.Errorf("breadcrumbs exceed maximum of %d", MaxBreadcrumbs)
		}
		if len(p.Breadcrumbs) > 0 {
			for _, b := range p.Breadcrumbs {
				if b.TimestampMS <= 0 {
					return nil, errors.New("breadcrumb timestamp_ms must be positive")
				}
				if len(b.Category) < 1 || len(b.Category) > MaxBreadcrumbCategoryLen {
					return nil, fmt.Errorf("breadcrumb category must be 1-%d chars", MaxBreadcrumbCategoryLen)
				}
				if len(b.Message) > MaxBreadcrumbMessageLen {
					return nil, fmt.Errorf("breadcrumb message exceeds maximum of %d chars", MaxBreadcrumbMessageLen)
				}
			}
			rawCrumbs, err := json.Marshal(p.Breadcrumbs)
			if err != nil {
				return nil, fmt.Errorf("encode breadcrumbs: %w", err)
			}
			if len(rawCrumbs) > MaxBreadcrumbsBytes {
				return nil, fmt.Errorf("breadcrumbs serialized size exceeds maximum of %d bytes", MaxBreadcrumbsBytes)
			}
		}
		return p, nil

	case KindFluencyWindow:
		var p FluencyWindowPayload
		if err := json.Unmarshal(e.Payload, &p); err != nil {
			return nil, fmt.Errorf("decode fluency_window: %w", err)
		}
		switch p.Algorithm {
		case "android_frame_metrics_deadline", "android_frame_metrics_heuristic", "ios_display_link", "flutter_frame_timings":
		default:
			return nil, fmt.Errorf("invalid fluency algorithm %q", p.Algorithm)
		}
		if p.WindowDurationMS <= 0 || p.WindowDurationMS > 300_000 {
			return nil, errors.New("fluency window_duration_ms out of (0, 300000]")
		}
		if p.FrameCount < 0 || p.JankFrameCount < 0 || p.JankFrameCount > p.FrameCount ||
			p.UIJankFrameCount < 0 || p.UIJankFrameCount > p.FrameCount ||
			p.RasterJankFrameCount < 0 || p.RasterJankFrameCount > p.FrameCount {
			return nil, errors.New("fluency frame/jank counts inconsistent")
		}
		if len(p.StallFrames) > 32 || len(p.StallStack) > 32 {
			return nil, errors.New("stall stack exceeds 32 frames")
		}
		for _, f := range p.StallFrames {
			if len(f.Module) > 128 || len(f.Symbol) == 0 || len(f.Symbol) > 256 || len(f.File) > 256 || f.Line < 0 ||
				len(f.BuildID) > 64 || (f.Address != "" && !stallAddress.MatchString(f.Address)) ||
				(f.AddressKind != "" && f.AddressKind != "pc" && f.AddressKind != "return") {
				return nil, errors.New("invalid structured stall frame")
			}
		}
		for _, frame := range p.StallStack {
			if len(frame) > 1024 {
				return nil, errors.New("stall frame exceeds 1024 bytes")
			}
		}
		if len(p.FrameDurationBuckets) > 0 {
			if len(p.FrameDurationBuckets) != contract.HistogramBucketCount {
				return nil, errors.New("frame_duration_buckets must have 19 entries")
			}
			for _, c := range p.FrameDurationBuckets {
				if c < 0 {
					return nil, errors.New("negative bucket count")
				}
			}
		}
		return p, nil

	case KindResourceWindow:
		var p ResourceWindowPayload
		if err := json.Unmarshal(e.Payload, &p); err != nil {
			return nil, fmt.Errorf("decode resource_window: %w", err)
		}
		if p.WindowDurationMS <= 0 || p.WindowDurationMS > 300_000 {
			return nil, errors.New("resource window_duration_ms out of bounds")
		}
		if !isFiniteNonNeg(p.CPUPct) || p.CPUPct > 1600 {
			return nil, errors.New("cpu_pct out of [0, 1600]")
		}
		switch p.MemoryKind {
		case "android_pss_kib", "android_rss_kib", "ios_phys_footprint_kib":
		default:
			return nil, fmt.Errorf("invalid memory_kind %q", p.MemoryKind)
		}
		if !isFiniteNonNeg(p.MemoryPeakKiB) || p.SampleCount < 1 {
			return nil, errors.New("invalid memory_peak_kib or sample_count")
		}
		return p, nil

	case KindJSLongTask:
		var p JSLongTaskPayload
		if err := json.Unmarshal(e.Payload, &p); err != nil {
			return nil, fmt.Errorf("decode js_longtask_window: %w", err)
		}
		if p.WindowDurationMS <= 0 || p.WindowDurationMS > 300_000 || p.LongTaskCount < 0 || !isFiniteNonNeg(p.TotalBlockingMS) || !isFiniteNonNeg(p.MaxTaskMS) {
			return nil, errors.New("invalid js_longtask_window metrics")
		}
		return p, nil

	case KindNetworkSummary:
		var p NetworkSummaryPayload
		if err := json.Unmarshal(e.Payload, &p); err != nil {
			return nil, fmt.Errorf("decode network_summary: %w", err)
		}
		if p.WindowDurationMS <= 0 || p.CallCount < 0 || p.CallCount > 100_000 || !isFiniteNonNeg(p.DurationSumMS) {
			return nil, errors.New("invalid network_summary bounds")
		}
		counts := p.FailureCounts
		for _, count := range []int64{counts.HTTP, counts.Business, counts.Parse, counts.Network, counts.Timeout} {
			if count < 0 || count > p.CallCount {
				return nil, errors.New("invalid logical failure count")
			}
		}
		if p.FailureCounts.Total() > p.CallCount {
			return nil, errors.New("failure_counts exceed call_count")
		}
		if len(p.DurationBuckets) != contract.HistogramBucketCount {
			return nil, errors.New("duration_buckets must have 19 entries")
		}
		var bucketSum int64
		for _, c := range p.DurationBuckets {
			if c < 0 || c > p.CallCount {
				return nil, errors.New("invalid duration bucket")
			}
			bucketSum += c
		}
		if bucketSum != p.CallCount {
			return nil, fmt.Errorf("duration_buckets sum %d != call_count %d", bucketSum, p.CallCount)
		}
		return p, nil

	case KindNetworkStage:
		var p NetworkTransportPayload
		if err := json.Unmarshal(e.Payload, &p); err != nil {
			return nil, fmt.Errorf("decode network_transport: %w", err)
		}
		if p.Result == "success" && p.StatusCode >= 400 {
			p.Result = "failed"
		}
		if p.Operation == "" || len(p.Operation) > 128 {
			return nil, errors.New("operation is required")
		}
		switch p.Method {
		case "GET", "POST", "PUT", "PATCH", "DELETE":
		default:
			return nil, fmt.Errorf("invalid HTTP method %q", p.Method)
		}
		switch p.Result {
		case "success", "failed", "timeout", "cancelled":
		default:
			return nil, fmt.Errorf("invalid network result %q", p.Result)
		}
		if !isFiniteNonNeg(p.TotalMS) || p.TotalMS > 600_000 {
			return nil, errors.New("total_ms out of [0, 600000]")
		}
		for _, stage := range []*float64{p.DNSMS, p.TCPMS, p.TLSMS, p.TTFBMS, p.BodyMS} {
			if stage != nil && !isFiniteNonNeg(*stage) {
				return nil, errors.New("transport stage ms must be finite non-negative")
			}
		}
		if p.TraceID != "" && (!reTraceID.MatchString(p.TraceID) || p.TraceID == zeroTraceID) {
			return nil, errors.New("trace_id must be 32 non-zero lowercase hex characters (W3C traceparent)")
		}
		if p.SpanID != "" && (!reSpanID.MatchString(p.SpanID) || p.SpanID == zeroSpanID) {
			return nil, errors.New("span_id must be 16 non-zero lowercase hex characters (W3C traceparent)")
		}
		return p, nil

	case KindPowerWindow:
		p, err := decodePower(e.Payload)
		if p.State == "system_report" && e.Scene != "metrickit" {
			return nil, errors.New("system report requires metrickit scope")
		}
		return p, err
	case KindCustomScene:
		var p CustomScenePayload
		if err := json.Unmarshal(e.Payload, &p); err != nil {
			return nil, fmt.Errorf("decode custom_scene: %w", err)
		}
		if p.JourneyName == "" || len(p.JourneyName) > 64 {
			return nil, errors.New("journey_name is required")
		}
		switch p.Status {
		case "started", "success", "failure", "cancelled", "timeout":
		default:
			return nil, fmt.Errorf("invalid custom_scene status %q", p.Status)
		}
		if p.DurationMS != nil && (!isFiniteNonNeg(*p.DurationMS) || *p.DurationMS > 600_000) {
			return nil, errors.New("custom_scene duration_ms out of bounds")
		}
		if len(p.Stages) > 16 {
			return nil, errors.New("custom_scene stages exceed maximum of 16")
		}
		for _, st := range p.Stages {
			if st.Name == "" || len(st.Name) > 48 {
				return nil, errors.New("custom_scene stage name must be 1..48 chars")
			}
			if !isFiniteNonNeg(st.DurationMS) || st.DurationMS > 600_000 {
				return nil, errors.New("custom_scene stage duration_ms out of bounds")
			}
		}
		if err := validateImpact(p); err != nil {
			return nil, err
		}
		if p.JourneyName == LegacyThermalJourney {
			return legacyPower(p), nil
		}
		return p, nil

	case KindCPUProfile:
		var p CPUProfilePayload
		if err := json.Unmarshal(e.Payload, &p); err != nil {
			return nil, fmt.Errorf("decode cpu_profile: %w", err)
		}
		if p.Runtime != "native" && p.Runtime != "hermes" && p.Runtime != "dart" {
			return nil, fmt.Errorf("invalid cpu_profile runtime %q", p.Runtime)
		}
		if p.SampleIntervalMS <= 0 || p.SampleIntervalMS > 1000 || p.DurationMS <= 0 || p.DurationMS > 300_000 {
			return nil, errors.New("cpu_profile timing bounds exceeded")
		}
		if len(p.Stacks) == 0 || len(p.Stacks) > 256 {
			return nil, errors.New("cpu_profile stacks count must be in [1, 256]")
		}
		var sum int64
		for _, s := range p.Stacks {
			if len(s.Frames) == 0 || len(s.Frames) > 64 || s.Samples <= 0 {
				return nil, errors.New("cpu_profile stack frames (1..64) and positive samples required")
			}
			sum += s.Samples
		}
		if p.TotalSamples <= 0 {
			p.TotalSamples = sum
		}
		return p, nil

	case KindHeapSnapshot:
		var p HeapSnapshotPayload
		if err := json.Unmarshal(e.Payload, &p); err != nil {
			return nil, fmt.Errorf("decode heap_snapshot: %w", err)
		}
		switch p.TriggerReason {
		case "oom_warning", "high_watermark", "manual":
		default:
			return nil, fmt.Errorf("invalid heap_snapshot trigger_reason %q", p.TriggerReason)
		}
		switch p.MemoryKind {
		case "android_pss_kib", "ios_phys_footprint_kib", "hermes_heap_kib", "dart_heap_kib":
		default:
			return nil, fmt.Errorf("invalid heap_snapshot memory_kind %q", p.MemoryKind)
		}
		if !isFiniteNonNeg(p.TotalAllocatedKiB) || !isFiniteNonNeg(p.TotalRetainedKiB) {
			return nil, errors.New("heap_snapshot totals must be finite non-negative")
		}
		if len(p.Dominators) == 0 || len(p.Dominators) > 128 {
			return nil, errors.New("heap_snapshot dominators must be in [1, 128]")
		}
		for _, d := range p.Dominators {
			if len(d.RetainerPath) > 16 {
				return nil, errors.New("retainer path exceeds 16 hops")
			}
			for _, name := range d.RetainerPath {
				if len(name) == 0 || len(name) > 256 || !reRetainer.MatchString(name) {
					return nil, errors.New("expected retainer symbol, without object values")
				}
			}
			if d.ClassName == "" || d.InstanceCount < 0 || !isFiniteNonNeg(d.RetainedKiB) {
				return nil, errors.New("invalid heap dominator entry")
			}
		}
		return p, nil

	case KindScreenLoad:
		var p ScreenLoadPayload
		if err := json.Unmarshal(e.Payload, &p); err != nil {
			return nil, fmt.Errorf("decode screen_load: %w", err)
		}
		if err := validateScreenLoad(p); err != nil {
			return nil, err
		}
		return p, nil

	case KindSpan:
		var p SpanPayload
		if err := json.Unmarshal(e.Payload, &p); err != nil {
			return nil, fmt.Errorf("decode span: %w", err)
		}
		if err := validateSpan(p); err != nil {
			return nil, err
		}
		return p, nil

	case KindDiagnosticArtifact:
		var p DiagnosticArtifactPayload
		if err := json.Unmarshal(e.Payload, &p); err != nil {
			return nil, fmt.Errorf("decode diagnostic_artifact: %w", err)
		}
		if err := validateDiagnosticArtifact(p); err != nil {
			return nil, err
		}
		return p, nil

	default:
		return nil, fmt.Errorf("unsupported event kind %q", e.Kind)
	}
}

func validDurationPtr(v *float64) bool {
	return v == nil || (isFiniteNonNeg(*v) && *v <= 600_000)
}

func validateScreenLoad(p ScreenLoadPayload) error {
	if p.ScreenName == "" || len(p.ScreenName) > 64 {
		return errors.New("screen_load screen_name must be 1-64 chars")
	}
	switch p.Result {
	case "success", "aborted", "timeout":
	default:
		return fmt.Errorf("invalid screen_load result %q", p.Result)
	}
	if !validDurationPtr(p.TTIDMS) || !validDurationPtr(p.TTFDMS) {
		return errors.New("screen_load ttid_ms/ttfd_ms out of [0, 600000]")
	}
	if p.Result == "success" && p.TTIDMS == nil {
		return errors.New("screen_load ttid_ms is required when result is success")
	}
	if p.TTFDMS != nil {
		if p.TTIDMS == nil {
			return errors.New("screen_load ttfd_ms requires ttid_ms")
		}
		if *p.TTFDMS < *p.TTIDMS {
			return errors.New("screen_load ttfd_ms must be >= ttid_ms")
		}
	}
	return nil
}

func validateSpan(p SpanPayload) error {
	if !reTraceID.MatchString(p.TraceID) || p.TraceID == zeroTraceID {
		return errors.New("span trace_id must be 32 non-zero lowercase hex characters")
	}
	if !reSpanID.MatchString(p.SpanID) || p.SpanID == zeroSpanID {
		return errors.New("span span_id must be 16 non-zero lowercase hex characters")
	}
	if p.ParentSpanID != "" {
		if !reSpanID.MatchString(p.ParentSpanID) || p.ParentSpanID == zeroSpanID {
			return errors.New("span parent_span_id must be 16 non-zero lowercase hex characters")
		}
		if p.ParentSpanID == p.SpanID {
			return errors.New("span parent_span_id must differ from span_id")
		}
	}
	if p.Name == "" || len(p.Name) > 64 {
		return errors.New("span name must be 1-64 chars")
	}
	if p.StartTimeMS <= 0 {
		return errors.New("span start_time_ms must be positive")
	}
	if !isFiniteNonNeg(p.DurationMS) || p.DurationMS > 600_000 {
		return errors.New("span duration_ms out of [0, 600000]")
	}
	switch p.Status {
	case "ok", "error", "cancelled":
	default:
		return fmt.Errorf("invalid span status %q", p.Status)
	}
	if len(p.Attributes) > MaxSpanAttributes {
		return fmt.Errorf("span attributes exceed maximum of %d", MaxSpanAttributes)
	}
	for k, v := range p.Attributes {
		if !reSpanAttr.MatchString(k) {
			return fmt.Errorf("span attribute key %q must match ^[a-z0-9_.]{1,32}$", k)
		}
		if len(v) > MaxSpanAttrValueLen {
			return fmt.Errorf("span attribute value exceeds maximum of %d chars", MaxSpanAttrValueLen)
		}
	}
	if len(p.Checkpoints) > MaxSpanCheckpoints {
		return fmt.Errorf("span checkpoints exceed maximum of %d", MaxSpanCheckpoints)
	}
	for _, c := range p.Checkpoints {
		if c.Name == "" || len(c.Name) > 48 {
			return errors.New("span checkpoint name must be 1-48 chars")
		}
		if !isFiniteNonNeg(c.OffsetMS) || c.OffsetMS > p.DurationMS {
			return errors.New("span checkpoint offset_ms must be within [0, duration_ms]")
		}
	}
	return nil
}

func validateDiagnosticArtifact(p DiagnosticArtifactPayload) error {
	switch p.ArtifactType {
	case "screenshot":
		switch p.ContentType {
		case "image/webp", "image/png", "image/jpeg":
		default:
			return fmt.Errorf("diagnostic_artifact screenshot content_type %q must be image/webp, image/png, or image/jpeg", p.ContentType)
		}
	case "layout_snapshot":
		if p.ContentType != "application/json" {
			return fmt.Errorf("diagnostic_artifact layout_snapshot content_type %q must be application/json", p.ContentType)
		}
	default:
		return fmt.Errorf("invalid diagnostic_artifact artifact_type %q", p.ArtifactType)
	}
	if len(p.TriggerEventID) < 8 || len(p.TriggerEventID) > 64 {
		return errors.New("diagnostic_artifact trigger_event_id must be 8-64 chars")
	}
	switch p.TriggerKind {
	case KindCrash, KindANR, KindAbnormalExit:
	default:
		return fmt.Errorf("invalid diagnostic_artifact trigger_kind %q", p.TriggerKind)
	}
	if p.SizeBytes < 1 || p.SizeBytes > MaxDiagnosticArtifactBytes {
		return fmt.Errorf("diagnostic_artifact size_bytes must be in [1, %d]", MaxDiagnosticArtifactBytes)
	}
	if !reSHA256.MatchString(p.SHA256) {
		return errors.New("diagnostic_artifact sha256 must be 64 lowercase hex characters")
	}
	if !p.Masked {
		return errors.New("diagnostic_artifact masked must be true (unmasked captures are rejected by Zero-PII policy)")
	}
	if p.WidthPx < 0 || p.WidthPx > MaxArtifactDimensionPx || p.HeightPx < 0 || p.HeightPx > MaxArtifactDimensionPx {
		return fmt.Errorf("diagnostic_artifact width_px/height_px must be in [0, %d]", MaxArtifactDimensionPx)
	}
	return nil
}

func isFiniteNonNeg(v float64) bool {
	return !math.IsNaN(v) && !math.IsInf(v, 0) && v >= 0
}
