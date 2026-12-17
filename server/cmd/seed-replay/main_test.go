package main

import (
	"math/rand"
	"strings"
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

func TestReplayStallFramesFollowHostAndRenderer(t *testing.T) {
	for _, tc := range []struct{ platform, ext, decoder string }{
		{"ios", ".swift:", "ImageDecoder.swift:84"},
		{"android", ".kt:", "FeedImageDecoder.kt:92"},
	} {
		for _, scene := range []string{"home_feed", "media_gallery", "streaming_reader", "flutter_catalog", "flutter_checkout"} {
			ext := tc.ext
			if strings.HasPrefix(scene, "flutter_") {
				ext = ".dart:"
			}
			frames := replayStallStack(tc.platform, scene)
			if len(frames) == 0 || (scene == "home_feed" && !strings.Contains(frames[0], tc.decoder)) {
				t.Fatalf("%s %s: unexpected stack %v", tc.platform, scene, frames)
			}
			for _, frame := range frames {
				if !strings.Contains(frame, ext) {
					t.Errorf("%s %s: wrong renderer in %s", tc.platform, scene, frame)
				}
			}
		}
		if stack := replayStallStack(tc.platform, "unknown"); len(stack) != 0 {
			t.Errorf("unrecognized scene inherited frames %v", stack)
		}
	}
}
