package main

import (
	"math/rand"
	"testing"

	"github.com/caliper-apm/caliper/server/internal/protocol"
)

func TestFlutterReplayStageBudgetsAndFrameSignals(t *testing.T) {
	rng := rand.New(rand.NewSource(20261218))
	for _, platform := range []string{"android", "ios"} {
		profile := profilesFor(platform)[1]
		tier := devicePoolFor(platform)[1]
		for seq := 1; seq <= 2000; seq++ {
			b := flutterBatch(rng, seq, platform, profile, tier, 1, 1763540000000)
			b.SentAtMS = 1763540000000
			if err := b.Validate(); err != nil {
				t.Fatal(err)
			}
			for i := range b.Events {
				event := &b.Events[i]
				payload, err := protocol.ValidateEvent(event)
				if err != nil {
					t.Fatalf("%s: %v", event.EventID, err)
				}
				if frame, ok := payload.(protocol.FluencyWindowPayload); ok && frame.FrameCount > 0 {
					if frame.Algorithm != "flutter_frame_timings" ||
						(frame.UIJankFrameCount > frame.RasterJankFrameCount) != (event.Scene == "flutter_catalog") {
						t.Fatalf("unexpected %s frame signal: %+v", event.Scene, frame)
					}
				}
			}
		}
	}
}
