package storage

import (
	"errors"
	"maps"
	"strings"
	"time"

	"github.com/caliper-apm/caliper/server/internal/protocol"
)

// A sample is a single occurrence. Never combine one installation's stack
// with another installation's breadcrumbs or release symbols.
type issueSample struct {
	Kind, Title, ExcType, ExitReason                                  string
	Fatal                                                             bool
	SampleUserHash, SampleInstallHash, SampleSessionID, SampleEventID string
	SampleVersion, SampleBuild                                        string
	SampleMS                                                          int64
	Frames                                                            []protocol.StackFrame
	Breadcrumbs                                                       []protocol.Breadcrumb
}

type issueRollup struct {
	Scope                               rollupKey
	EventCount, FirstSeenMS, LastSeenMS int64
	Installs                            map[string]struct{}
	issueSample
}

type issueBucket struct {
	AppID, Platform, Env, Fingerprint string
	Rows                              []*issueRollup             `json:",omitempty"`
	index                             map[rollupKey]*issueRollup // rebuilt from Rows on snapshot load

	// Old snapshots contain only these aggregate fields. For new rows they
	// are populated on a private copy at read time, after applying the scope.
	EventCount, FirstSeenMS, LastSeenMS      int64
	Installs, Releases                       map[string]struct{}
	Devices, OSVersions, ReleaseCounts, Days map[string]int64
	issueSample
}

func (s issueSample) prefer(session string, ms int64, id string) bool {
	if (s.SampleSessionID != "") != (session != "") {
		return session != ""
	}
	return ms > s.SampleMS || (ms == s.SampleMS && id > s.SampleEventID)
}

func (b *issueBucket) add(k rollupKey, r protocol.Resource, e protocol.Event, p protocol.StabilityPayload) {
	row := b.index[k]
	if row == nil {
		row = &issueRollup{Scope: k, Installs: make(map[string]struct{}), FirstSeenMS: e.OccurredAtMS}
		b.index[k] = row
		b.Rows = append(b.Rows, row)
	}
	row.EventCount++
	row.Installs[r.InstallHash] = struct{}{}
	row.FirstSeenMS = min(row.FirstSeenMS, e.OccurredAtMS)
	row.LastSeenMS = max(row.LastSeenMS, e.OccurredAtMS)
	if row.prefer(e.SessionID, e.OccurredAtMS, e.EventID) {
		row.issueSample = issueSample{
			Kind: e.Kind, Title: p.Title, ExcType: p.ExceptionType, ExitReason: p.ExitReason, Fatal: p.Fatal,
			SampleVersion: r.AppVersion, SampleBuild: r.BuildNumber, SampleMS: e.OccurredAtMS,
			SampleUserHash: r.UserHash, SampleInstallHash: r.InstallHash, SampleSessionID: e.SessionID, SampleEventID: e.EventID,
			Frames: p.Frames, Breadcrumbs: p.Breadcrumbs,
		}
	}
}

// Pre-index snapshots cannot reconstruct intersections from separate marginal
// counts. Include them only if the whole historical bucket is in scope.
func (b *issueBucket) legacyMatches(f QueryFilter) (bool, error) {
	if b.EventCount == 0 {
		return false, nil
	}
	var matched int64
	for tag, n := range b.ReleaseCounts {
		if (f.AppVersion == "" || strings.HasPrefix(tag, f.AppVersion+"(")) &&
			(f.BuildNumber == "" || strings.HasSuffix(tag, "("+f.BuildNumber+")")) {
			matched += n
		}
	}
	if f.AppVersion == "" && f.BuildNumber == "" {
		matched = b.EventCount
	}
	if matched == 0 || f.DeviceModel != "" && b.Devices[f.DeviceModel] == 0 ||
		f.OSVersion != "" && b.OSVersions[f.OSVersion] == 0 ||
		f.StartDayUTC != "" && utcDay(b.LastSeenMS) < f.StartDayUTC ||
		f.EndDayUTC != "" && utcDay(b.FirstSeenMS) > f.EndDayUTC {
		return false, nil
	}
	if matched != b.EventCount || f.Adapter != "" || f.PolicyID != "" || f.Scene != "" ||
		f.DeviceModel != "" && b.Devices[f.DeviceModel] != b.EventCount ||
		f.OSVersion != "" && b.OSVersions[f.OSVersion] != b.EventCount ||
		f.StartDayUTC != "" && utcDay(b.FirstSeenMS) < f.StartDayUTC ||
		f.EndDayUTC != "" && utcDay(b.LastSeenMS) > f.EndDayUTC {
		return false, errors.New("legacy stability snapshot lacks joint dimensions for this filter; use the full scope or rebuild from source events")
	}
	return true, nil
}

func (b *issueBucket) filtered(f QueryFilter) (*issueBucket, error) {
	if (f.AppID != "" && f.AppID != b.AppID) || (f.Platform != "" && f.Platform != b.Platform) ||
		(f.Env != "" && f.Env != b.Env) {
		return nil, nil
	}
	legacy, err := b.legacyMatches(f)
	if err != nil {
		return nil, err
	}
	var out *issueBucket
	allocate := func() *issueBucket {
		return &issueBucket{Fingerprint: b.Fingerprint, Installs: map[string]struct{}{}, Releases: map[string]struct{}{},
			Devices: map[string]int64{}, OSVersions: map[string]int64{}, ReleaseCounts: map[string]int64{}, Days: map[string]int64{}}
	}
	if legacy {
		out = allocate()
		out.issueSample = b.issueSample
		out.SampleMS = b.LastSeenMS
		out.EventCount, out.FirstSeenMS, out.LastSeenMS = b.EventCount, b.FirstSeenMS, b.LastSeenMS
		maps.Copy(out.Installs, b.Installs)
		maps.Copy(out.Releases, b.Releases)
		maps.Copy(out.Devices, b.Devices)
		maps.Copy(out.OSVersions, b.OSVersions)
		maps.Copy(out.ReleaseCounts, b.ReleaseCounts)
		maps.Copy(out.Days, b.Days)
	}
	for _, row := range b.Rows {
		k := row.Scope
		if !matchesFilter(k, f) {
			continue
		}
		if out == nil {
			out = allocate()
			out.FirstSeenMS = row.FirstSeenMS
		}
		if out.prefer(row.SampleSessionID, row.SampleMS, row.SampleEventID) {
			out.issueSample = row.issueSample
		}
		out.EventCount += row.EventCount
		out.FirstSeenMS = min(out.FirstSeenMS, row.FirstSeenMS)
		out.LastSeenMS = max(out.LastSeenMS, row.LastSeenMS)
		maps.Copy(out.Installs, row.Installs)
		tag := k.AppVersion + "(" + k.BuildNumber + ")"
		out.Releases[tag] = struct{}{}
		out.ReleaseCounts[tag] += row.EventCount
		out.Days[k.DayUTC] += row.EventCount
		if k.DeviceModel != "" {
			out.Devices[k.DeviceModel] += row.EventCount
		}
		if k.OSVersion != "" {
			out.OSVersions[k.OSVersion] += row.EventCount
		}
	}
	return out, nil
}

func utcDay(ms int64) string { return time.UnixMilli(ms).UTC().Format(time.DateOnly) }
