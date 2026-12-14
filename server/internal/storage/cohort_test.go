package storage

import (
	"context"
	"fmt"
	"testing"

	"github.com/caliper-apm/caliper/server/internal/protocol"
)

func TestCohortCardinalitySurvivesCompaction(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	s, err := OpenEmbedded(dir)
	if err != nil {
		t.Fatal(err)
	}
	const ts = 1763540000000
	for i, scene := range []string{"one", "two", "one", "two"} {
		ev := protocol.Event{EventID: fmt.Sprintf("cohort-event-%d", i), Kind: protocol.KindFluencyWindow, Scene: scene, PolicyID: "policy", ContractVersion: 1, SampleRatePPM: 1000000, OccurredAtMS: ts + int64(i)*86400000,
			Payload: []byte(`{"algorithm":"android_frame_metrics_deadline","frame_count":8,"window_duration_ms":1200,"jank_frame_count":1}`)}
		if i == 3 {
			ev.Payload = []byte(`{"algorithm":"android_frame_metrics_deadline","frame_count":0,"window_duration_ms":1200,"jank_frame_count":0}`)
		}
		batch := protocol.BatchEnvelope{SchemaVersion: 1, SentAtMS: ev.OccurredAtMS,
			Resource: protocol.Resource{AppID: "dev.caliper.test", Platform: "android", AppVersion: "1", BuildNumber: "10", Env: "prod", SDKName: "test", SDKVersion: "1", InstallHash: fmt.Sprintf("%016x", i/2+1)}, Events: []protocol.Event{ev}}
		res, err := s.IngestBatch(ctx, &batch)
		if err != nil || res.Accepted != 1 {
			t.Fatalf("%+v %v", res, err)
		}
	}
	check := func(s *EmbeddedStore) {
		c, err := s.QueryCohorts(ctx, QueryFilter{AppID: "dev.caliper.test", Platform: "android", AppVersion: "1"})
		if err != nil || c.Total.Installs != 2 || c.Total.Observations["fluency"] != 3 ||
			c.Scenes["two"].Distinct["fluency"] != 1 || c.Scenes["two"].Installs != 2 || c.Total.Mixed || c.Total.Policy != "policy" {
			t.Fatalf("cohorts %+v, err %v", c, err)
		}
	}
	check(s)
	if err = s.Compact(); err != nil {
		t.Fatal(err)
	}
	if err = s.Close(); err != nil {
		t.Fatal(err)
	}
	s, err = OpenEmbedded(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	check(s)
}
