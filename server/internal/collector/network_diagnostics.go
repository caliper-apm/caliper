package collector

import "github.com/caliper-apm/caliper/server/internal/storage"

type transportDiagnostic struct {
	storage.NetworkTransportSample
	FailureDomain string   `json:"failure_domain,omitempty"`
	LongestStage  string   `json:"longest_measured_stage,omitempty"`
	LongestMS     *float64 `json:"longest_measured_ms,omitempty"`
}

// A recorded duration is evidence of time spent, not proof that a stage caused
// the failure. Never infer DNS/TLS failures from a missing measurement.
func diagnoseTransport(s storage.NetworkTransportSample) transportDiagnostic {
	out := transportDiagnostic{NetworkTransportSample: s}
	switch {
	case s.Result == "timeout" || s.Result == "cancelled":
		out.FailureDomain = s.Result
	case s.StatusCode >= 500:
		out.FailureDomain = "HTTP 5xx"
	case s.StatusCode >= 400:
		out.FailureDomain = "HTTP 4xx"
	case s.Result == "failed":
		out.FailureDomain = "transport"
	}
	for _, v := range []struct {
		name string
		ms   *float64
	}{{"DNS", s.DNSMS}, {"TCP", s.TCPMS}, {"TLS", s.TLSMS}, {"TTFB", s.TTFBMS}, {"Body", s.BodyMS}} {
		if v.ms != nil && (out.LongestMS == nil || *v.ms > *out.LongestMS) {
			out.LongestStage, out.LongestMS = v.name, v.ms
		}
	}
	return out
}
