package collector

import (
	"github.com/caliper-apm/caliper/server/internal/storage"
	"testing"
)

func TestTransportEvidenceDoesNotInventFailureStage(t *testing.T) {
	missing := diagnoseTransport(storage.NetworkTransportSample{Result: "timeout"})
	if missing.FailureDomain != "timeout" || missing.LongestMS != nil || missing.LongestStage != "" {
		t.Fatalf("%+v", missing)
	}
	dns, ttfb := 2.0, 134.5
	http := diagnoseTransport(storage.NetworkTransportSample{StatusCode: 404, Result: "failed", DNSMS: &dns, TTFBMS: &ttfb})
	if http.FailureDomain != "HTTP 4xx" || http.LongestStage != "TTFB" || *http.LongestMS != ttfb {
		t.Fatalf("%+v", http)
	}
}
