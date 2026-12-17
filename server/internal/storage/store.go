package storage

import (
	"context"

	"github.com/caliper-apm/caliper/server/internal/contract"
	"github.com/caliper-apm/caliper/server/internal/protocol"
)

// ReleaseRecord tracks auto-discovered and CI-registered app builds.
type ReleaseRecord struct {
	AppID              string `json:"app_id"`
	Platform           string `json:"platform"`
	Env                string `json:"env"`
	AppVersion         string `json:"app_version"`
	BuildNumber        string `json:"build_number"`
	GitSHA             string `json:"git_sha,omitempty"`
	SymbolID           string `json:"symbol_id,omitempty"`
	Adapter            string `json:"adapter,omitempty"`
	BinarySizeBytes    int64  `json:"binary_size_bytes,omitempty"`
	BinaryArtifactKind string `json:"binary_artifact_kind,omitempty"` // apk | aab | ipa | xcarchive | bundle
	Registered         bool   `json:"registered"`
	FirstSeenMS        int64  `json:"first_seen_ms"`
	LastSeenMS         int64  `json:"last_seen_ms"`
	EventCount         int64  `json:"event_count"`
}

// IsValidBinaryArtifactKind checks whether kind is empty or a canonical release artifact format.
func IsValidBinaryArtifactKind(kind string) bool {
	switch kind {
	case "", "apk", "aab", "ipa", "xcarchive", "bundle":
		return true
	default:
		return false
	}
}

// SamplingPolicy configures deterministic client-side collection boundaries.
type SamplingPolicy struct {
	PolicyID          string   `json:"policy_id"`
	AppID             string   `json:"app_id"`
	Platform          string   `json:"platform"`
	Env               string   `json:"env"`
	RatePPM           uint32   `json:"rate_ppm"`
	LeaseTTLMS        int64    `json:"lease_ttl_ms"`
	MaxEvents24h      int      `json:"max_events_24h"`
	EnabledCollectors []string `json:"enabled_collectors"`
	UpdatedAtMS       int64    `json:"updated_at_ms"`
}

// IngestResult summarizes idempotent batch ingestion outcomes.
type IngestResult struct {
	Accepted   int `json:"accepted"`
	Duplicates int `json:"duplicates"`
	Rejected   int `json:"rejected"`
}

// QueryFilter scopes analytical reads by app, platform, release, date range, and scene.
type QueryFilter struct {
	JourneyName   string // optional action selector for rolling alerts
	GateBreakdown bool   // request distinct model and fatal issue counts for a release gate
	AppID         string
	Platform      string // "android" | "ios"
	Env           string // default "prod"
	AppVersion    string // optional
	BuildNumber   string // optional
	Adapter       string // optional: "native" | "react-native" | "flutter"
	Scene         string // optional
	DeviceModel   string // optional
	OSVersion     string // optional
	PolicyID      string // optional
	Algorithm     string // optional fluency algorithm filter
	StartDayUTC   string // YYYY-MM-DD inclusive
	EndDayUTC     string // YYYY-MM-DD inclusive
}

// LaunchTypeAggregate holds mergeable Zero-Lie duration histograms and DDSketches
// for strictly isolated non-cold launch types ("warm" or "hot").
type LaunchTypeAggregate struct {
	SuccessCount int64
	AbortedCount int64
	TimeoutCount int64
	TotalHist    contract.Histogram
	TotalSketch  *contract.DDSketch
}

// StartupAggregate holds mergeable cold-start histograms, DDSketches, and stage coverage counts,
// alongside strictly isolated optional Warm and Hot launch aggregates.
type StartupAggregate struct {
	TotalHist        contract.Histogram
	NativeInitHist   contract.Histogram
	RuntimeHist      contract.Histogram
	FirstFrameHist   contract.Histogram
	TotalSketch      *contract.DDSketch
	NativeInitSketch *contract.DDSketch
	RuntimeSketch    *contract.DDSketch
	FirstFrameSketch *contract.DDSketch
	SuccessCount     int64
	AbortedCount     int64
	TimeoutCount     int64
	StagedCount      int64
	ContractVer      int
	PolicyIDs        map[string]struct{}
	Warm             *LaunchTypeAggregate
	Hot              *LaunchTypeAggregate
}

// StallSample carries the original symbol scope even across multi-release queries.
type StallSample struct {
	AppID, Platform, AppVersion, BuildNumber string
	Lines                                    []string
	Frames                                   []protocol.StackFrame
}

// FluencyAggregate holds frame & zero-frame window rollups isolated by algorithm and scene.
type FluencyAggregate struct {
	Scene             string
	Algorithm         string
	TotalWindows      int64
	ValidWindows      int64
	ZeroFrameWindows  int64
	TotalFrames       int64
	JankFrames        int64
	SevereJankFrames  int64
	UIJankFrames      int64
	RasterJankFrames  int64
	FrameDurationHist contract.Histogram
	StallWindowCount  int64
	StallSamples      []StallSample
	PolicyIDs         map[string]struct{}
}

// ResourceAggregate holds CPU, memory footprint, and JS LongTask window rollups per scene.
type ResourceAggregate struct {
	Scene               string
	MemoryKind          string
	ResourceWindows     int64
	CPUPctSum           float64
	MemoryPeakHistMiB   contract.Histogram
	MemoryPeakSketchMiB *contract.DDSketch
	JSLongTaskWindows   int64
	JSLongTaskCount     int64
	JSBlockingSumMS     float64
	JSMaxTaskMS         float64
	PolicyIDs           map[string]struct{}
}

// NetworkAggregate holds logical API denominator rollups and transport stage histograms.
type NetworkAggregate struct {
	SummaryWindows   int64
	TotalCalls       int64
	FailureCounts    protocol.NetworkFailureCounts
	DurationHist     contract.Histogram
	DurationSumMS    float64
	StatusCodes      map[string]int64
	TransportSamples map[string]*TransportOpAggregate
	PolicyIDs        map[string]struct{}
}

// NetworkTransportSample preserves one bounded individual network waterfall observation
// for slow/error request drill-down and single-user session correlation.
type NetworkTransportSample struct {
	EventID          string   `json:"event_id"`
	OccurredAtMS     int64    `json:"occurred_at_ms"`
	AppID            string   `json:"app_id"`
	Platform         string   `json:"platform"`
	Env              string   `json:"env"`
	AppVersion       string   `json:"app_version"`
	BuildNumber      string   `json:"build_number"`
	Adapter          string   `json:"adapter,omitempty"`
	Scene            string   `json:"scene,omitempty"`
	DeviceModel      string   `json:"device_model,omitempty"`
	OSVersion        string   `json:"os_version,omitempty"`
	InstallHash      string   `json:"install_hash,omitempty"`
	UserHash         string   `json:"user_hash,omitempty"`
	Operation        string   `json:"operation"`
	Method           string   `json:"method"`
	StatusCode       int      `json:"status_code,omitempty"`
	Result           string   `json:"result"`
	DNSMS            *float64 `json:"dns_ms,omitempty"`
	TCPMS            *float64 `json:"tcp_ms,omitempty"`
	TLSMS            *float64 `json:"tls_ms,omitempty"`
	TTFBMS           *float64 `json:"ttfb_ms,omitempty"`
	BodyMS           *float64 `json:"body_ms,omitempty"`
	TotalMS          float64  `json:"total_ms"`
	ConnectionReused bool     `json:"connection_reused,omitempty"`
	Protocol         string   `json:"protocol,omitempty"`
	NetworkType      string   `json:"network_type,omitempty"`
	TraceID          string   `json:"trace_id,omitempty"`
	SpanID           string   `json:"span_id,omitempty"`
}

// CustomSceneAggregate holds mergeable Zero-Lie histograms and DDSketches for custom business journey traces.
type CustomSceneAggregate struct {
	SuccessHist        contract.Histogram
	MissingSuccessHist bool
	JourneyName        string
	TotalCount         int64
	SuccessCount       int64
	FailureCount       int64
	TimeoutCount       int64
	CancelledCount     int64
	DurationHist       contract.Histogram
	DurationSketch     *contract.DDSketch
	StageHists         map[string]contract.Histogram
	StageSketches      map[string]*contract.DDSketch
	StageOrder         []string
	ErrorCodes         map[string]int64
	PolicyIDs          map[string]struct{}
}

// TransportOpAggregate summarizes per-operation Native DNS/TCP/TLS/TTFB/Body observations.
type TransportOpAggregate struct {
	Operation   string
	Method      string
	TotalCount  int64
	SuccessCnt  int64
	FailedCnt   int64
	TimeoutCnt  int64
	ReusedCnt   int64
	DNSHist     contract.Histogram
	TCPHist     contract.Histogram
	TLSHist     contract.Histogram
	TTFBHist    contract.Histogram
	BodyHist    contract.Histogram
	TotalHist   contract.Histogram
	DNSSketch   *contract.DDSketch
	TCPSketch   *contract.DDSketch
	TLSSketch   *contract.DDSketch
	TTFBSketch  *contract.DDSketch
	BodySketch  *contract.DDSketch
	TotalSketch *contract.DDSketch
}

// IssueState stores mutable enterprise triage workflow metadata per stability fingerprint.
type IssueState struct {
	Fingerprint       string `json:"fingerprint"`
	Status            string `json:"status"` // open | in_progress | resolved | ignored
	Assignee          string `json:"assignee,omitempty"`
	Note              string `json:"note,omitempty"`
	ResolvedInVersion string `json:"resolved_in_version,omitempty"`
	UpdatedAtMS       int64  `json:"updated_at_ms"`
}

// IssueSummary aggregates crash, ANR, and abnormal_exit events by fingerprint.
type IssueSummary struct {
	// Internal symbol lookup must follow the sampled occurrence, not the first release tag.
	SampleVersion     string                `json:"-"`
	SampleBuild       string                `json:"-"`
	Fingerprint       string                `json:"fingerprint"`
	Kind              string                `json:"kind"`
	Title             string                `json:"title"`
	Fatal             bool                  `json:"fatal"`
	ExceptionType     string                `json:"exception_type,omitempty"`
	ExitReason        string                `json:"exit_reason,omitempty"`
	EventCount        int64                 `json:"event_count"`
	AffectedInstalls  int64                 `json:"affected_installs"`
	FirstSeenMS       int64                 `json:"first_seen_ms"`
	LastSeenMS        int64                 `json:"last_seen_ms"`
	Releases          []string              `json:"releases"`
	DeviceBreakdown   map[string]int64      `json:"device_breakdown,omitempty"`
	OSBreakdown       map[string]int64      `json:"os_breakdown,omitempty"`
	ReleaseBreakdown  map[string]int64      `json:"release_breakdown,omitempty"`
	SampleUserHash    string                `json:"sample_user_hash,omitempty"`
	SampleInstallHash string                `json:"sample_install_hash,omitempty"`
	SampleSessionID   string                `json:"sample_session_id,omitempty"`
	SampleEventID     string                `json:"sample_event_id,omitempty"`
	Status            string                `json:"status,omitempty"`
	Assignee          string                `json:"assignee,omitempty"`
	Note              string                `json:"note,omitempty"`
	ResolvedInVersion string                `json:"resolved_in_version,omitempty"`
	StateUpdatedAtMS  int64                 `json:"state_updated_at_ms,omitempty"`
	SampleFrames      []protocol.StackFrame `json:"sample_frames,omitempty"`
	SampleCrumbs      []protocol.Breadcrumb `json:"sample_breadcrumbs,omitempty"`
}

// ScreenLoadAggregate holds Zero-Lie TTID/TTFD distributions per screen.
// TTID samples come only from successful loads; TTFD is recorded only when reported (never imputed).
type ScreenLoadAggregate struct {
	ScreenName   string
	TotalCount   int64
	SuccessCount int64
	AbortedCount int64
	TimeoutCount int64
	TTIDHist     contract.Histogram
	TTIDSketch   *contract.DDSketch
	TTFDCount    int64
	TTFDHist     contract.Histogram
	TTFDSketch   *contract.DDSketch
	PolicyIDs    map[string]struct{}
}

// SpanRecord stores one bounded generic parent/child span observation.
type SpanRecord struct {
	EventID      string                    `json:"event_id"`
	AppID        string                    `json:"app_id"`
	Platform     string                    `json:"platform"`
	Env          string                    `json:"env"`
	AppVersion   string                    `json:"app_version"`
	BuildNumber  string                    `json:"build_number"`
	Adapter      string                    `json:"adapter,omitempty"`
	Scene        string                    `json:"scene,omitempty"`
	SessionID    string                    `json:"session_id,omitempty"`
	TraceID      string                    `json:"trace_id"`
	SpanID       string                    `json:"span_id"`
	ParentSpanID string                    `json:"parent_span_id,omitempty"`
	Name         string                    `json:"name"`
	Status       string                    `json:"status"`
	StartTimeMS  int64                     `json:"start_time_ms"`
	DurationMS   float64                   `json:"duration_ms"`
	Attributes   map[string]string         `json:"attributes,omitempty"`
	Checkpoints  []protocol.SpanCheckpoint `json:"checkpoints,omitempty"`
}

// DiagnosticArtifactRecord stores metadata for one masked crash screenshot or layout snapshot.
type DiagnosticArtifactRecord struct {
	EventID        string `json:"event_id"`
	OccurredAtMS   int64  `json:"occurred_at_ms"`
	AppID          string `json:"app_id"`
	Platform       string `json:"platform"`
	Env            string `json:"env"`
	AppVersion     string `json:"app_version"`
	BuildNumber    string `json:"build_number"`
	SessionID      string `json:"session_id,omitempty"`
	InstallHash    string `json:"install_hash,omitempty"`
	ArtifactType   string `json:"artifact_type"`
	TriggerEventID string `json:"trigger_event_id"`
	TriggerKind    string `json:"trigger_kind"`
	ContentType    string `json:"content_type"`
	SizeBytes      int64  `json:"size_bytes"`
	SHA256         string `json:"sha256"`
	Masked         bool   `json:"masked"`
	WidthPx        int    `json:"width_px,omitempty"`
	HeightPx       int    `json:"height_px,omitempty"`
	UploadStatus   string `json:"upload_status"` // "metadata_only" | "uploaded"
}

// SpanMetricAggregate holds Zero-Lie duration distributions and status counts per generic span name.
type SpanMetricAggregate struct {
	Name           string
	TotalCount     int64
	RootCount      int64
	OkCount        int64
	ErrorCount     int64
	CancelledCount int64
	DurationHist   contract.Histogram
	DurationSketch *contract.DDSketch
}

// TraceSummary summarizes one recent generic span trace for interactive waterfall discovery.
type TraceSummary struct {
	TraceID         string  `json:"trace_id"`
	RootName        string  `json:"root_name"`
	AppID           string  `json:"app_id"`
	Platform        string  `json:"platform"`
	Env             string  `json:"env"`
	AppVersion      string  `json:"app_version"`
	Adapter         string  `json:"adapter,omitempty"`
	Scene           string  `json:"scene,omitempty"`
	SessionID       string  `json:"session_id,omitempty"`
	StartTimeMS     int64   `json:"start_time_ms"`
	TotalDurationMS float64 `json:"total_duration_ms"`
	SpanCount       int     `json:"span_count"`
	ErrorCount      int     `json:"error_count"`
}

// Stats exposes runtime store metrics for /healthz.
type Stats struct {
	Engine       string `json:"engine"`
	TotalEvents  int64  `json:"total_events"`
	ReleaseCount int    `json:"release_count"`
	IssueCount   int    `json:"issue_count"`
}

// SessionTimelineEvent is a bounded chronological summary record for audited UID/install/session troubleshooting.
type SessionTimelineEvent struct {
	EventID      string                `json:"event_id"`
	OccurredAtMS int64                 `json:"occurred_at_ms"`
	AppID        string                `json:"app_id"`
	Platform     string                `json:"platform"`
	Env          string                `json:"env"`
	AppVersion   string                `json:"app_version"`
	BuildNumber  string                `json:"build_number"`
	Adapter      string                `json:"adapter,omitempty"`
	InstallHash  string                `json:"install_hash"`
	UserHash     string                `json:"user_hash,omitempty"`
	SessionID    string                `json:"session_id,omitempty"`
	Kind         string                `json:"kind"`
	Scene        string                `json:"scene,omitempty"`
	Summary      string                `json:"summary"`
	Breadcrumbs  []protocol.Breadcrumb `json:"breadcrumbs,omitempty"`
}

// SessionLookupFilter scopes an audited user/install/session timeline lookup.
type SessionLookupFilter struct {
	AppID       string
	Platform    string
	SessionID   string
	InstallHash string
	UserHash    string
	Limit       int
}

// AuditLogEntry records an immutable security audit event (e.g. audited UID/session lookup).
type AuditLogEntry struct {
	AuditID     string `json:"audit_id"`
	TimestampMS int64  `json:"timestamp_ms"`
	Actor       string `json:"actor"`
	Role        string `json:"role"`
	Action      string `json:"action"`      // session_lookup | policy_update | alert_upsert
	TargetType  string `json:"target_type"` // session_id | install_hash | user_hash | rule | policy
	TargetHash  string `json:"target_hash"`
	Reason      string `json:"reason"`
	RemoteIP    string `json:"remote_ip,omitempty"`
	ResultCount int    `json:"result_count"`
}

// CPUProfileRecord stores one ingested Native or Hermes folded-stack CPU profile.
type CPUProfileRecord struct {
	ProfileID        string                        `json:"profile_id"`
	OccurredAtMS     int64                         `json:"occurred_at_ms"`
	AppID            string                        `json:"app_id"`
	Platform         string                        `json:"platform"`
	Env              string                        `json:"env"`
	AppVersion       string                        `json:"app_version"`
	BuildNumber      string                        `json:"build_number"`
	Scene            string                        `json:"scene"`
	Runtime          string                        `json:"runtime"` // native | hermes
	ThreadName       string                        `json:"thread_name,omitempty"`
	SampleIntervalMS int                           `json:"sample_interval_ms"`
	DurationMS       int64                         `json:"duration_ms"`
	TotalSamples     int64                         `json:"total_samples"`
	Stacks           []protocol.ProfileStackSample `json:"stacks"`
}

// HeapSnapshotRecord stores one ingested Zero-PII trimmed heap/OOM dominator snapshot.
type HeapSnapshotRecord struct {
	SnapshotID        string                   `json:"snapshot_id"`
	OccurredAtMS      int64                    `json:"occurred_at_ms"`
	AppID             string                   `json:"app_id"`
	Platform          string                   `json:"platform"`
	Env               string                   `json:"env"`
	AppVersion        string                   `json:"app_version"`
	BuildNumber       string                   `json:"build_number"`
	Scene             string                   `json:"scene"`
	TriggerReason     string                   `json:"trigger_reason"`
	MemoryKind        string                   `json:"memory_kind"`
	TotalAllocatedKiB float64                  `json:"total_allocated_kib"`
	TotalRetainedKiB  float64                  `json:"total_retained_kib"`
	MemoryLimitKiB    float64                  `json:"memory_limit_kib,omitempty"`
	Dominators        []protocol.HeapDominator `json:"dominators"`
}

// RemoteLogTask coordinates an audited, bounded remote diagnostic log pull from a target device/user.
type RemoteLogTask struct {
	TaskID        string `json:"task_id"`
	AppID         string `json:"app_id"`
	Platform      string `json:"platform"`
	TargetType    string `json:"target_type"` // install_hash | user_hash
	TargetHash    string `json:"target_hash"`
	Reason        string `json:"reason"`
	RequestedBy   string `json:"requested_by"`
	Status        string `json:"status"` // pending | completed | expired
	MaxBytes      int64  `json:"max_bytes"`
	CreatedAtMS   int64  `json:"created_at_ms"`
	ExpiresAtMS   int64  `json:"expires_at_ms"`
	CompletedAtMS int64  `json:"completed_at_ms,omitempty"`
	UploadedBytes int64  `json:"uploaded_bytes,omitempty"`
	SHA256        string `json:"sha256,omitempty"`
	StoragePath   string `json:"storage_path,omitempty"`
}

// DailyTrendPoint captures one UTC calendar day's Zero-Lie aggregated observability signals.
// Missing or under-sampled metrics remain nil (never zero-filled).
type DailyTrendPoint struct {
	DayUTC          string   `json:"day_utc"`
	DominantVersion string   `json:"dominant_version,omitempty"`
	StartupP50MS    *float64 `json:"startup_p50_ms"`
	StartupP90MS    *float64 `json:"startup_p90_ms"`
	StartupP95MS    *float64 `json:"startup_p95_ms"`
	StartupP99MS    *float64 `json:"startup_p99_ms"`
	StartupSamples  int64    `json:"startup_samples"`
	JankRatePct     *float64 `json:"jank_rate_pct"`
	FluencyWindows  int64    `json:"fluency_windows"`
	APISuccessPct   *float64 `json:"api_success_rate_pct"`
	APIP90MS        *float64 `json:"api_p90_ms"`
	APICalls        int64    `json:"api_calls"`
	AvgCPUPct       *float64 `json:"avg_cpu_pct"`
	MemoryP90MiB    *float64 `json:"memory_p90_mib"`
	MemoryP95MiB    *float64 `json:"memory_p95_mib"`
	MemoryP99MiB    *float64 `json:"memory_p99_mib"`
	ResourceWindows int64    `json:"resource_windows"`
	CrashEvents     int64    `json:"crash_events"`
	ANREvents       int64    `json:"anr_events"`
	AbnormalExits   int64    `json:"abnormal_exit_events"`
}

// AnalyticsStore is the pluggable OLAP ingestion and query interface.
type AnalyticsStore interface {
	QueryActions(ctx context.Context, f QueryFilter, after, until int64) ([]ActionRow, error)
	QueryNetworkWindow(ctx context.Context, f QueryFilter, after, until int64) (WindowCounts, error)
	QueryCohorts(ctx context.Context, f QueryFilter) (Cohorts, error)
	IngestBatch(ctx context.Context, batch *protocol.BatchEnvelope) (IngestResult, error)
	QueryStartup(ctx context.Context, f QueryFilter) (StartupAggregate, error)
	QueryFluency(ctx context.Context, f QueryFilter) ([]FluencyAggregate, error)
	QueryPower(ctx context.Context, f QueryFilter) ([]PowerBucket, error)
	QueryResources(ctx context.Context, f QueryFilter) ([]ResourceAggregate, error)
	QueryNetwork(ctx context.Context, f QueryFilter) (NetworkAggregate, error)
	QueryNetworkSamples(ctx context.Context, f QueryFilter, operation string, onlyIssues bool, limit int) ([]NetworkTransportSample, error)
	QueryCustomScenes(ctx context.Context, f QueryFilter) ([]CustomSceneAggregate, error)
	QueryIssues(ctx context.Context, f QueryFilter, limit int) ([]IssueSummary, error)
	GetIssue(ctx context.Context, fingerprint string, f QueryFilter) (*IssueSummary, bool, error)
	QueryDailyTrends(ctx context.Context, f QueryFilter) ([]DailyTrendPoint, error)
	QuerySessionTimeline(ctx context.Context, f SessionLookupFilter) ([]SessionTimelineEvent, error)
	QueryCPUProfiles(ctx context.Context, f QueryFilter, runtime string, limit int) ([]CPUProfileRecord, error)
	GetCPUProfile(ctx context.Context, profileID string) (*CPUProfileRecord, bool, error)
	QueryHeapSnapshots(ctx context.Context, f QueryFilter, limit int) ([]HeapSnapshotRecord, error)
	QueryScreenLoads(ctx context.Context, f QueryFilter) ([]ScreenLoadAggregate, error)
	QuerySpanMetrics(ctx context.Context, f QueryFilter, limit int) ([]SpanMetricAggregate, error)
	QueryRecentTraces(ctx context.Context, f QueryFilter, limit int) ([]TraceSummary, error)
	QueryTraceSpans(ctx context.Context, f QueryFilter, traceID string, limit int) ([]SpanRecord, error)
	QueryDiagnosticArtifacts(ctx context.Context, f QueryFilter, triggerEventID string, limit int) ([]DiagnosticArtifactRecord, error)
	GetDiagnosticArtifact(ctx context.Context, eventID string) (*DiagnosticArtifactRecord, bool, error)
	MarkDiagnosticArtifactUploaded(ctx context.Context, eventID string) error
	Stats(ctx context.Context) Stats
	Close() error
}

// SymbolRecord tracks build-bound symbol archives (R8, dSYM, Hermes SourceMap, Breakpad).
type SymbolRecord struct {
	SymbolID     string `json:"symbol_id"`
	AppID        string `json:"app_id"`
	Platform     string `json:"platform"`
	Env          string `json:"env"`
	AppVersion   string `json:"app_version"`
	BuildNumber  string `json:"build_number"`
	GitSHA       string `json:"git_sha,omitempty"`
	Kind         string `json:"kind"` // r8_mapping | dsym | hermes_sourcemap | breakpad
	SHA256       string `json:"sha256"`
	SizeBytes    int64  `json:"size_bytes"`
	StoragePath  string `json:"storage_path,omitempty"`
	UploadedAtMS int64  `json:"uploaded_at_ms"`
}

// AlertRule defines a threshold-based alert rule with explicit Zero-Lie minimum sample gate.
type AlertRule struct {
	WindowMinutes int64   `json:"window_minutes,omitempty"`
	MinFailures   int64   `json:"min_failures,omitempty"`
	DelaySeconds  int64   `json:"delay_seconds,omitempty"`
	JourneyName   string  `json:"journey_name,omitempty"`
	RuleID        string  `json:"rule_id"`
	Name          string  `json:"name"`
	AppID         string  `json:"app_id"`
	Platform      string  `json:"platform"` // android | ios
	Env           string  `json:"env"`      // prod | staging | dev
	AppVersion    string  `json:"app_version,omitempty"`
	Scene         string  `json:"scene,omitempty"`
	MetricID      string  `json:"metric_id"`
	Operator      string  `json:"operator"` // gt | lt
	Threshold     float64 `json:"threshold"`
	MinSamples    int64   `json:"min_samples"`
	WebhookURL    string  `json:"webhook_url"`
	WebhookFormat string  `json:"webhook_format"` // generic | feishu | slack | discord
	CooldownSec   int64   `json:"cooldown_sec"`
	Enabled       bool    `json:"enabled"`
	UpdatedAtMS   int64   `json:"updated_at_ms"`
}

// AlertIncident tracks the live firing/resolved lifecycle and real webhook delivery receipts.
type AlertIncident struct {
	IncidentID         string   `json:"incident_id"`
	RuleID             string   `json:"rule_id"`
	RuleName           string   `json:"rule_name"`
	AppID              string   `json:"app_id"`
	Platform           string   `json:"platform"`
	MetricID           string   `json:"metric_id"`
	Status             string   `json:"status"` // firing | resolved
	ObservedValue      *float64 `json:"observed_value"`
	Threshold          float64  `json:"threshold"`
	SampleSize         int64    `json:"sample_size"`
	TriggeredAtMS      int64    `json:"triggered_at_ms"`
	LastEvaluatedMS    int64    `json:"last_evaluated_ms"`
	ResolvedAtMS       int64    `json:"resolved_at_ms,omitempty"`
	LastNotifiedMS     int64    `json:"last_notified_ms,omitempty"`
	DeliveryStatus     string   `json:"delivery_status,omitempty"` // delivered | failed | skipped_cooldown | none
	DeliveryHTTPStatus int      `json:"delivery_http_status,omitempty"`
	DeliveryError      string   `json:"delivery_error,omitempty"`
}

// MetaStore manages releases, symbols, sampling policies, and alert rules.
type MetaStore interface {
	RegisterRelease(ctx context.Context, r ReleaseRecord) error
	ListReleases(ctx context.Context, appID, platform, env string) ([]ReleaseRecord, error)
	SaveSymbol(ctx context.Context, s SymbolRecord, content []byte) (SymbolRecord, error)
	ListSymbols(ctx context.Context, appID, platform, appVersion, buildNumber string) ([]SymbolRecord, error)
	GetSymbolContent(ctx context.Context, symbolID string) (SymbolRecord, []byte, bool, error)
	GetPolicy(ctx context.Context, appID, platform, env string) (SamplingPolicy, error)
	UpsertPolicy(ctx context.Context, p SamplingPolicy) error
	UpsertAlertRule(ctx context.Context, rule AlertRule) (AlertRule, error)
	DeleteAlertRule(ctx context.Context, ruleID string) error
	ListAlertRules(ctx context.Context, appID, platform string) ([]AlertRule, error)
	SaveAlertIncident(ctx context.Context, inc AlertIncident) error
	ListAlertIncidents(ctx context.Context, ruleID string) ([]AlertIncident, error)
	UpsertIssueState(ctx context.Context, state IssueState) (IssueState, error)
	GetIssueState(ctx context.Context, fingerprint string) (IssueState, bool, error)
	ListIssueStates(ctx context.Context) ([]IssueState, error)
	AppendAuditLog(ctx context.Context, entry AuditLogEntry) error
	ListAuditLogs(ctx context.Context, limit int) ([]AuditLogEntry, error)
	CreateRemoteLogTask(ctx context.Context, task RemoteLogTask) (RemoteLogTask, error)
	ListRemoteLogTasks(ctx context.Context, appID, platform string) ([]RemoteLogTask, error)
	PollPendingLogTasks(ctx context.Context, appID, platform, installHash, userHash string, nowMS int64) ([]RemoteLogTask, error)
	CompleteRemoteLogTask(ctx context.Context, taskID string, content []byte, sha256Hex string, nowMS int64) (RemoteLogTask, error)
	GetRemoteLogContent(ctx context.Context, taskID string) (RemoteLogTask, []byte, bool, error)
	SaveDiagnosticArtifactBlob(ctx context.Context, eventID, contentType string, content []byte) (string, error)
	GetDiagnosticArtifactBlob(ctx context.Context, eventID string) ([]byte, bool, error)
}
