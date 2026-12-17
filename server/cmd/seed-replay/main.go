package main

import (
	"bytes"
	"compress/gzip"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"io"
	"log"
	"math"
	"math/rand"
	"net/http"
	"time"

	"github.com/caliper-apm/caliper/server/internal/analytics"
	"github.com/caliper-apm/caliper/server/internal/contract"
	"github.com/caliper-apm/caliper/server/internal/protocol"
	"github.com/caliper-apm/caliper/server/internal/storage"
)

type releaseProfile struct {
	version            string
	build              string
	gitSHA             string
	binarySizeBytes    int64   // realistic release artifact size (Zero-Lie same-kind comparison)
	binaryArtifactKind string  // apk | ipa
	startupMedMS       float64 // log-normal median cold start duration
	jankRate           float64 // baseline frame jank ratio
	cpuBasePct         float64 // mean process CPU %
	memBaseMiB         float64 // median peak resident memory MiB
	apiFailRate        float64 // logical API failure ratio
	apiMedMS           float64 // log-normal median API duration
	crashRate          float64 // per-slot probability of crash/ANR/abnormal_exit
}

type deviceTier struct {
	model        string
	osVersion    string
	weight       float64 // daily traffic share (sums to 1.0)
	startupScale float64
	jankScale    float64
	memScale     float64
	crashScale   float64
	demoUser     string
}

func devicePoolFor(platform string) []deviceTier {
	if platform == "ios" {
		return []deviceTier{
			{model: "iPhone 16 Pro", osVersion: "iOS 18.1", weight: 0.30, startupScale: 0.82, jankScale: 0.72, memScale: 0.90, crashScale: 0.65, demoUser: "1111222233334444"},
			{model: "iPhone 15 Pro", osVersion: "iOS 18.0", weight: 0.46, startupScale: 1.00, jankScale: 1.00, memScale: 1.00, crashScale: 1.00, demoUser: "0000111122223333"},
			{model: "iPhone 13", osVersion: "iOS 17.5", weight: 0.24, startupScale: 1.26, jankScale: 1.38, memScale: 1.14, crashScale: 1.45, demoUser: "2222333344445555"},
		}
	}
	return []deviceTier{
		{model: "Pixel 8", osVersion: "Android 14", weight: 0.28, startupScale: 0.80, jankScale: 0.74, memScale: 0.89, crashScale: 0.68, demoUser: "1111222233334444"},
		{model: "Galaxy A54", osVersion: "Android 13", weight: 0.48, startupScale: 1.00, jankScale: 1.00, memScale: 1.00, crashScale: 1.00, demoUser: "0000111122223333"},
		{model: "Redmi Note 13", osVersion: "Android 12", weight: 0.24, startupScale: 1.32, jankScale: 1.42, memScale: 1.16, crashScale: 1.50, demoUser: "2222333344445555"},
	}
}

func profilesFor(platform string) []releaseProfile {
	if platform == "ios" {
		return []releaseProfile{
			{version: "1.0.0", build: "100", gitSHA: "1000001abcdef", binarySizeBytes: 31_457_280, binaryArtifactKind: "ipa", startupMedMS: 470, jankRate: 0.0110, cpuBasePct: 13.5, memBaseMiB: 185, apiFailRate: 0.0055, apiMedMS: 175, crashRate: 0.0048},
			{version: "1.1.0", build: "110", gitSHA: "1100002abcdef", binarySizeBytes: 35_022_438, binaryArtifactKind: "ipa", startupMedMS: 640, jankRate: 0.0265, cpuBasePct: 19.8, memBaseMiB: 242, apiFailRate: 0.0195, apiMedMS: 285, crashRate: 0.0145},
			{version: "1.2.0", build: "120", gitSHA: "1200003abcdef", binarySizeBytes: 31_876_710, binaryArtifactKind: "ipa", startupMedMS: 445, jankRate: 0.0102, cpuBasePct: 12.8, memBaseMiB: 178, apiFailRate: 0.0048, apiMedMS: 162, crashRate: 0.0040},
		}
	}
	return []releaseProfile{
		{version: "1.0.0", build: "100", gitSHA: "1000001abcdef", binarySizeBytes: 25_998_131, binaryArtifactKind: "apk", startupMedMS: 630, jankRate: 0.0165, cpuBasePct: 16.5, memBaseMiB: 212, apiFailRate: 0.0065, apiMedMS: 195, crashRate: 0.0058},
		{version: "1.1.0", build: "110", gitSHA: "1100002abcdef", binarySizeBytes: 28_940_697, binaryArtifactKind: "apk", startupMedMS: 835, jankRate: 0.0355, cpuBasePct: 23.5, memBaseMiB: 268, apiFailRate: 0.0215, apiMedMS: 310, crashRate: 0.0175},
		{version: "1.2.0", build: "120", gitSHA: "1200003abcdef", binarySizeBytes: 26_319_257, binaryArtifactKind: "apk", startupMedMS: 595, jankRate: 0.0150, cpuBasePct: 15.5, memBaseMiB: 204, apiFailRate: 0.0055, apiMedMS: 180, crashRate: 0.0046},
	}
}

// Realistic 14-day canary rollout shares [v1.0.0, v1.1.0, v1.2.0] per day:
// Days 0..3:  v1.0.0 healthy steady baseline
// Days 4..8:  v1.1.0 canary ramp-up (16% -> 44% -> 72% -> 84% -> 80%) revealing statistically significant regression
// Days 9..13: v1.2.0 hotfix rollout (32% -> 62% -> 80% -> 88% -> 93%) driving smooth recovery
var canaryMix14d = [14][3]float64{
	{1.00, 0.00, 0.00}, // D0
	{1.00, 0.00, 0.00}, // D1
	{1.00, 0.00, 0.00}, // D2
	{1.00, 0.00, 0.00}, // D3
	{0.84, 0.16, 0.00}, // D4: v1.1.0 16% canary
	{0.56, 0.44, 0.00}, // D5: v1.1.0 44% rollout
	{0.28, 0.72, 0.00}, // D6: v1.1.0 becomes dominant (marker)
	{0.16, 0.84, 0.00}, // D7: v1.1.0 peak exposure
	{0.14, 0.80, 0.06}, // D8: v1.2.0 6% hotfix canary
	{0.10, 0.58, 0.32}, // D9: v1.2.0 32% ramp
	{0.06, 0.32, 0.62}, // D10: v1.2.0 becomes dominant (marker)
	{0.04, 0.16, 0.80}, // D11: v1.2.0 80%
	{0.03, 0.09, 0.88}, // D12: v1.2.0 88%
	{0.02, 0.05, 0.93}, // D13: v1.2.0 93% steady state
}

// Use the same simulated Friday-to-Thursday traffic cycle for every run.
// Calendar dates slide with the clock, but replaying on another weekday must
// not change which releases or installations encountered a fault.
func dailyNaturalFactor(dayIdx int) float64 {
	wave := 1.0 + 0.022*math.Sin(float64(dayIdx)*1.15)
	if dayIdx%7 == 1 || dayIdx%7 == 2 {
		wave *= 1.028 // slight weekend peak traffic / mobile network overhead
	}
	return wave
}

// logNormal samples a right-skewed positive value typical of mobile latency & memory distributions.
func logNormal(rng *rand.Rand, median, sigma, minVal, maxVal float64) float64 {
	v := median * math.Exp(rng.NormFloat64()*sigma)
	if v < minVal {
		return minVal
	}
	if v > maxVal {
		return maxVal
	}
	return v
}

func randomHex(rng *rand.Rand, byteLen int) string {
	const hexChars = "0123456789abcdef"
	b := make([]byte, byteLen*2)
	allZero := true
	for i := 0; i < byteLen; i++ {
		v := byte(rng.Intn(256))
		if v != 0 {
			allZero = false
		}
		b[i*2] = hexChars[v>>4]
		b[i*2+1] = hexChars[v&0x0F]
	}
	if allZero {
		b[len(b)-1] = '1'
	}
	return string(b)
}

func main() {
	target := flag.String("target", "http://127.0.0.1:8080", "Caliper server base URL")
	totalEvents := flag.Int("events", 30000, "Total telemetry events to replay via POST /v1/ingest")
	apiKey := flag.String("api-key", "", "Optional X-Caliper-Key")
	verify := flag.Bool("verify", true, "Verify cross-version comparison query latency and verdicts after replay")
	includeFlutter := flag.Bool("include-flutter", false, "Add independent Flutter installations with UI/Raster timings over the same 14 days")
	flag.Parse()

	rng := rand.New(rand.NewSource(20261124))
	pageRNG := rand.New(rand.NewSource(20261217))
	flutterRNG := rand.New(rand.NewSource(20261218))
	flutterSeq := 0
	client := &http.Client{Timeout: 30 * time.Second}

	// Dynamically anchor the 14-day window to end on today UTC (zero artificial date gap).
	nowUTC := time.Now().UTC()
	todayUTC := time.Date(nowUTC.Year(), nowUTC.Month(), nowUTC.Day(), 0, 0, 0, 0, time.UTC)
	epochStart := todayUTC.AddDate(0, 0, -(len(canaryMix14d) - 1))

	start := time.Now()
	sentEvents := 0
	batchesSent, nativeBatches := 0, 0
	seq := 0

	perPlatformDay := *totalEvents / (2 * len(canaryMix14d))
	if perPlatformDay < 120 {
		perPlatformDay = 120
	}

	// Register release identities with realistic artifact binary sizes before replay.
	for _, platform := range []string{"android", "ios"} {
		for _, prof := range profilesFor(platform) {
			relPayload, _ := json.Marshal(map[string]any{
				"app_id":               "dev.caliper.demo",
				"platform":             platform,
				"env":                  "prod",
				"app_version":          prof.version,
				"build_number":         prof.build,
				"git_sha":              prof.gitSHA,
				"symbol_id":            fmt.Sprintf("sym-%s-%s-%s", platform, prof.version, prof.build),
				"binary_size_bytes":    prof.binarySizeBytes,
				"binary_artifact_kind": prof.binaryArtifactKind,
			})
			req, _ := http.NewRequest(http.MethodPost, *target+"/v1/releases/register", bytes.NewReader(relPayload))
			req.Header.Set("Content-Type", "application/json")
			if *apiKey != "" {
				req.Header.Set("X-Caliper-Key", *apiKey)
			}
			if resp, err := client.Do(req); err == nil {
				_, _ = io.Copy(io.Discard, resp.Body)
				_ = resp.Body.Close()
			}
		}
	}

	// Replay chronologically day-by-day across both platforms so recent network samples &
	// timelines naturally contain interleaved Android and iOS traffic just like production.
	for dayIdx := 0; dayIdx < len(canaryMix14d); dayIdx++ {
		dayDate := epochStart.AddDate(0, 0, dayIdx)
		dayFactor := dailyNaturalFactor(dayIdx)
		mix := canaryMix14d[dayIdx]

		for _, platform := range []string{"android", "ios"} {
			pool := devicePoolFor(platform)
			profiles := profilesFor(platform)

			for profIdx, prof := range profiles {
				share := mix[profIdx]
				if share <= 0 {
					continue
				}
				profEvents := int(math.Round(float64(perPlatformDay) * share))
				if profEvents < 6 {
					continue
				}

				for _, tier := range pool {
					tierEvents := int(math.Round(float64(profEvents) * tier.weight))
					if tierEvents < 3 {
						continue
					}

					// Independent event IDs and random stream keep the native/RN replay
					// reproducible with or without the additional Flutter sample.
					if *includeFlutter {
						for n := int(math.Round(float64(tierEvents) / 24)); n > 0; n-- {
							flutterSeq++
							dayMS := min(int64(86_400_000), nowUTC.Sub(dayDate).Milliseconds())
							ts := dayDate.UnixMilli() + flutterRNG.Int63n(max(dayMS, 1))
							batch := flutterBatch(flutterRNG, flutterSeq, platform, prof, tier, dayFactor, ts)
							batch.SentAtMS = nowUTC.UnixMilli()
							if err := postGzip(client, *target+"/v1/ingest", *apiKey, batch); err != nil {
								log.Fatalf("Flutter ingest failed on batch %d: %v", flutterSeq, err)
							}
							sentEvents += len(batch.Events)
							batchesSent++
						}
					}
					adapterSpecs := []struct {
						name  string
						count int
					}{
						{"native", int(math.Round(float64(tierEvents) * 0.72))},
						{"react-native", tierEvents - int(math.Round(float64(tierEvents)*0.72))},
					}
					for _, adapterSpec := range adapterSpecs {
						if adapterSpec.count <= 0 {
							continue
						}
						var batchEvents []protocol.Event
						flush := func() {
							if len(batchEvents) == 0 {
								return
							}
							// An envelope represents one simulated installation. Include its own
							// screen timing, rather than counting many views on a single device.
							first := batchEvents[0]
							batchEvents = append(batchEvents, firstPage(pageRNG, prof, first, "home_feed"))
							batchEvents = append(batchEvents, actionExample(first, prof.version, tier)...)
							batchEvents = append(batchEvents, powerExample(first, platform, adapterSpec.name, prof.version, nativeBatches))
							if platform == "ios" && adapterSpec.name == "native" && nativeBatches%6 == 0 {
								batchEvents = append(batchEvents, metricKitExample(first, prof.version, nativeBatches))
							}
							installHash := fmt.Sprintf("%016x", rng.Uint64())
							userHash := ""
							if nativeBatches%4 == 0 {
								userHash = tier.demoUser
							}
							env := protocol.BatchEnvelope{
								SchemaVersion: 1,
								SentAtMS:      nowUTC.UnixMilli(),
								Resource: protocol.Resource{
									AppID:       "dev.caliper.demo",
									Platform:    platform,
									Env:         "prod",
									AppVersion:  prof.version,
									BuildNumber: prof.build,
									GitSHA:      prof.gitSHA,
									SymbolID:    fmt.Sprintf("sym-%s-%s-%s", platform, prof.version, prof.build),
									Adapter:     adapterSpec.name,
									SDKName:     "caliper-" + platform,
									SDKVersion:  "1.11.0",
									InstallHash: installHash,
									UserHash:    userHash,
									DeviceModel: tier.model,
									OSVersion:   tier.osVersion,
								},
								Events: batchEvents,
							}
							if err := postGzip(client, *target+"/v1/ingest", *apiKey, env); err != nil {
								log.Fatalf("ingest failed on batch %d: %v", batchesSent, err)
							}
							sentEvents += len(batchEvents)
							batchesSent++
							nativeBatches++
							batchEvents = batchEvents[:0]
						}

						for i := 0; i < adapterSpec.count; i++ {
							seq++
							// Spread smoothly across 24 hours.
							minuteOfDay := rng.Intn(24 * 60)
							ts := dayDate.Add(time.Duration(minuteOfDay)*time.Minute + time.Duration(rng.Intn(60))*time.Second).UnixMilli()
							if ts > nowUTC.UnixMilli() {
								// Compress today's future timestamps without changing the event mix.
								elapsed := nowUTC.Sub(todayUTC).Milliseconds()
								ts = todayUTC.UnixMilli() + (ts-todayUTC.UnixMilli())*elapsed/86_400_000
							}
							ev := buildSyntheticEvent(rng, seq, platform, adapterSpec.name, prof, tier, dayFactor, ts)
							batchEvents = append(batchEvents, ev)
							// Three cycles of the six telemetry kinds per installation.
							if len(batchEvents) >= 18 {
								flush()
							}
						}
						flush()

					}
				}
			}
		}
	}

	// Emit Native/Hermes CPU profiles & trimmed Heap snapshots once per release for Deep Diagnostics.
	for _, platform := range []string{"android", "ios"} {
		pool := devicePoolFor(platform)
		profiles := profilesFor(platform)
		for idx, prof := range profiles {
			diagDay := epochStart.AddDate(0, 0, 3+idx*4)
			diagTS := diagDay.Add(12 * time.Hour).UnixMilli()
			env := protocol.BatchEnvelope{
				SchemaVersion: 1,
				SentAtMS:      nowUTC.UnixMilli(),
				Resource: protocol.Resource{
					AppID:       "dev.caliper.demo",
					Platform:    platform,
					Env:         "prod",
					AppVersion:  prof.version,
					BuildNumber: prof.build,
					GitSHA:      prof.gitSHA,
					SymbolID:    fmt.Sprintf("sym-%s-%s-%s", platform, prof.version, prof.build),
					Adapter:     "native",
					SDKName:     "caliper-" + platform,
					SDKVersion:  "1.9.0",
					InstallHash: fmt.Sprintf("%016x", rng.Uint64()),
					DeviceModel: pool[1].model,
					OSVersion:   pool[1].osVersion,
				},
				Events: buildDiagnosticEvents(platform, prof, diagTS),
			}
			if err := postGzip(client, *target+"/v1/ingest", *apiKey, env); err != nil {
				log.Fatalf("diagnostic ingest failed: %v", err)
			}
			sentEvents += len(env.Events)
			batchesSent++
		}
	}

	// Emit coherent session stories (M1a/M1b/M3/M4) per platform for release 1.1.0 so every
	// seeded stability issue has a real audited session_id timeline with startup, screen_load,
	// spans, network, fluency/resource windows, breadcrumbs, and uploaded masked artifacts.
	for _, platform := range []string{"android", "ios"} {
		pool := devicePoolFor(platform)
		profiles := profilesFor(platform)
		regProf := profiles[1] // 1.1.0 regression build
		storyBaseTS := nowUTC.Add(-25 * time.Minute).UnixMilli()
		storyBatches, uploads := buildRichFaultSessionBatches(platform, regProf, pool[1], storyBaseTS)
		for _, batch := range storyBatches {
			batch.SentAtMS = nowUTC.UnixMilli()
			if err := postGzip(client, *target+"/v1/ingest", *apiKey, batch); err != nil {
				log.Fatalf("session story ingest failed: %v", err)
			}
			sentEvents += len(batch.Events)
			batchesSent++
		}
		for _, up := range uploads {
			if err := uploadArtifactBlob(client, *target, *apiKey, up.eventID, up.contentType, up.body); err != nil {
				log.Fatalf("artifact blob upload failed (%s): %v", up.eventID, err)
			}
		}

		// Emit realistic screen_load (TTID/TTFD) & multi-span trace batches (M5) across releases.
		for pIdx, prof := range profiles {
			m5TS := epochStart.AddDate(0, 0, len(canaryMix14d)-3+pIdx).Add(9 * time.Hour).UnixMilli()
			if m5TS > nowUTC.UnixMilli() {
				m5TS = nowUTC.Add(-45 * time.Minute).UnixMilli()
			}
			m5Batch := buildScreenLoadAndSpanBatch(rng, platform, prof, pool[0], m5TS)
			m5Batch.SentAtMS = nowUTC.UnixMilli()
			if err := postGzip(client, *target+"/v1/ingest", *apiKey, m5Batch); err != nil {
				log.Fatalf("m5 screen_load/span ingest failed: %v", err)
			}
			sentEvents += len(m5Batch.Events)
			batchesSent++
		}
	}

	elapsed := time.Since(start)
	log.Printf("Replayed %d realistic canary events (%s..%s) in %d gzipped batches in %v (%.0f events/sec)",
		sentEvents, epochStart.Format("2006-01-02"), todayUTC.Format("2006-01-02"),
		batchesSent, elapsed.Round(time.Millisecond), float64(sentEvents)/elapsed.Seconds())

	if !*verify {
		return
	}

	for _, pair := range [][3]string{
		{"android", "1.0.0", "1.1.0"},
		{"android", "1.1.0", "1.2.0"},
		{"ios", "1.0.0", "1.1.0"},
	} {
		reqBody, _ := json.Marshal(analytics.CompareRequest{
			AppID:            "dev.caliper.demo",
			Platform:         pair[0],
			Env:              "prod",
			BaselineVersion:  pair[1],
			CandidateVersion: pair[2],
		})
		qStart := time.Now()
		cmpReq, err := http.NewRequest(http.MethodPost, *target+"/v1/analytics/compare", bytes.NewReader(reqBody))
		if err != nil {
			log.Fatalf("build compare request: %v", err)
		}
		cmpReq.Header.Set("Content-Type", "application/json")
		if *apiKey != "" {
			cmpReq.Header.Set("X-Caliper-Key", *apiKey)
		}
		resp, err := client.Do(cmpReq)
		if err != nil {
			log.Fatalf("compare query failed: %v", err)
		}
		raw, _ := io.ReadAll(resp.Body)
		resp.Body.Close()
		qDur := time.Since(qStart)
		if resp.StatusCode != http.StatusOK {
			log.Fatalf("compare HTTP %d: %s", resp.StatusCode, string(raw))
		}
		var rep analytics.CompareReport
		if err := json.Unmarshal(raw, &rep); err != nil {
			log.Fatalf("decode compare report: %v", err)
		}
		log.Printf("Compare %s %s -> %s: verdict=%s regressed=%d gated=%d query_latency=%v",
			pair[0], pair[1], pair[2], rep.Verdict, rep.RegressedCount, rep.GatedCount, qDur.Round(time.Microsecond))
	}
}

// Flutter reports Dart frames on either host. Other windows sample the
// platform main thread, including native frames on React Native screens.
func replayStallStack(platform, scene string) []string {
	switch scene {
	case "flutter_checkout":
		return []string{"CheckoutSummary.paint (package:atlas_flutter/checkout/summary.dart:48)", "RenderObject.paint (package:flutter/src/rendering/object.dart:3350)"}
	case "flutter_catalog":
		return []string{"CatalogGridBuilder.buildTile (package:atlas_flutter/catalog/grid.dart:96)", "Element.rebuild (package:flutter/src/widgets/framework.dart:5192)"}
	}
	if platform == "ios" {
		switch scene {
		case "home_feed":
			// Match the decoder and scroll callback in the demo dSYM.
			return []string{"ImageDecoder.decodeFrame(_:) (ImageDecoder.swift:84)", "HomeFeedController.scrollViewDidScroll(_:) (HomeFeedController.swift:112)"}
		case "media_gallery":
			return []string{"GalleryDecoder.decodeWebP(_:) (GalleryDecoder.swift:114)", "GalleryController.collectionView(_:cellForItemAt:) (GalleryController.swift:73)"}
		case "streaming_reader":
			return []string{"MarkdownLayoutEngine.measureParagraph(_:) (MarkdownLayoutEngine.swift:205)", "ReaderTextView.draw(_:) (ReaderTextView.swift:88)"}
		}
	}
	if platform == "android" {
		switch scene {
		case "home_feed":
			return []string{"com.caliper.demo.feed.FeedImageDecoder.decodeSync(FeedImageDecoder.kt:92)", "com.caliper.demo.feed.FeedAdapter.onBindViewHolder(FeedAdapter.kt:148)"}
		case "media_gallery":
			return []string{"com.caliper.demo.gallery.GalleryDecoder.decodeWebP(GalleryDecoder.kt:114)", "com.caliper.demo.gallery.GalleryGridAdapter.bindTile(GalleryGridAdapter.kt:73)"}
		case "streaming_reader":
			return []string{"com.caliper.demo.reader.MarkdownLayoutEngine.measureParagraph(MarkdownLayoutEngine.kt:205)", "com.caliper.demo.reader.ReaderTextView.onDraw(ReaderTextView.kt:88)"}
		}
	}
	return nil
}

func buildSyntheticEvent(rng *rand.Rand, seq int, platform string, adapter string, p releaseProfile, tier deviceTier, dayFactor float64, ts int64) protocol.Event {
	id := fmt.Sprintf("replay-%s-%s-%07d", platform, p.version, seq)
	slot := seq / 6
	type sceneSpec struct {
		name     string
		jankMult float64
		memMult  float64
		cpuMult  float64
	}
	scenes := []sceneSpec{
		{name: "home_feed", jankMult: 1.00, memMult: 1.00, cpuMult: 1.00},
		{name: "streaming_reader", jankMult: 0.68, memMult: 0.84, cpuMult: 0.82},
		{name: "media_gallery", jankMult: 1.38, memMult: 1.18, cpuMult: 1.22},
	}
	if adapter == "flutter" {
		scenes = []sceneSpec{
			{name: "flutter_catalog", jankMult: 1.05, memMult: 1.04, cpuMult: 1.02},
			{name: "flutter_checkout", jankMult: 0.82, memMult: 0.92, cpuMult: 0.90},
		}
	}
	sc := scenes[slot%len(scenes)]
	scene := sc.name

	switch seq % 6 {
	case 0: // startup (log-normal right-skewed realistic mobile cold start)
		median := p.startupMedMS * tier.startupScale * dayFactor
		total := logNormal(rng, median, 0.30, 180, 4800)
		native := total * (0.28 + rng.Float64()*0.06)
		var runtimeInit *float64
		if adapter == "flutter" {
			// Reserve room for up to 34% native init and 30% first frame.
			rt := total * (0.31 + rng.Float64()*0.05)
			runtimeInit = &rt
		}
		firstFrame := total * (0.24 + rng.Float64()*0.06)
		anchor := "application_on_create"
		if platform == "ios" {
			anchor = "process_main"
		}
		payload, _ := json.Marshal(protocol.StartupPayload{
			TotalDurationMS: total,
			NativeInitMS:    &native,
			RuntimeInitMS:   runtimeInit,
			FirstFrameMS:    &firstFrame,
			ColdStart:       true,
			LaunchType:      "cold",
			StartAnchor:     anchor,
			EndAnchor:       "first_content_frame",
			Result:          "success",
		})
		return protocol.Event{EventID: id, Kind: protocol.KindStartup, OccurredAtMS: ts, ContractVersion: 1, PolicyID: "default_v1", Payload: payload}

	case 1: // fluency_window
		algo := "android_frame_metrics_deadline"
		if platform == "ios" {
			algo = "ios_display_link"
		}
		if adapter == "flutter" {
			algo = "flutter_frame_timings"
		}
		frames := int64(950 + rng.Intn(550))
		effRate := p.jankRate * tier.jankScale * sc.jankMult * dayFactor * (0.85 + rng.Float64()*0.30)
		jank := int64(math.Round(float64(frames) * effRate))
		if jank > frames {
			jank = frames
		}
		severe := jank / 4
		var uiJank, rasterJank int64
		if adapter == "flutter" && jank > 0 {
			uiJank = int64(math.Round(float64(jank) * 0.78))
			rasterJank = int64(math.Round(float64(jank) * 0.34))
			if scene == "flutter_checkout" {
				uiJank, rasterJank = rasterJank, uiJank
			}
			if uiJank > frames {
				uiJank = frames
			}
			if rasterJank > frames {
				rasterJank = frames
			}
		}
		if slot%35 == 0 {
			frames, jank, severe, uiJank, rasterJank = 0, 0, 0, 0, 0 // verify zero-frame windows remain isolated & never inflate smoothness
		}
		var buckets [contract.HistogramBucketCount]int64
		if frames > 0 {
			smooth := frames - jank
			buckets[0] = int64(float64(smooth) * 0.88)
			buckets[1] = smooth - buckets[0]
			buckets[2] = jank - severe
			buckets[3] = severe
		}
		var stall []string
		if p.jankRate*sc.jankMult > 0.020 && frames > 0 && rng.Float64() < 0.22 {
			stall = replayStallStack(platform, scene)
		}
		payload, _ := json.Marshal(protocol.FluencyWindowPayload{
			Algorithm:            algo,
			WindowDurationMS:     30000,
			FrameCount:           frames,
			JankFrameCount:       jank,
			SevereJankFrameCount: severe,
			UIJankFrameCount:     uiJank,
			RasterJankFrameCount: rasterJank,
			RefreshRateHz:        60,
			FrameDurationBuckets: buckets[:],
			StallStack:           stall,
		})
		return protocol.Event{EventID: id, Kind: protocol.KindFluencyWindow, OccurredAtMS: ts, ContractVersion: 1, Scene: scene, PolicyID: "default_v1", Payload: payload}

	case 2: // resource_window
		memKind := "android_pss_kib"
		if platform == "ios" {
			memKind = "ios_phys_footprint_kib"
		}
		cpu := logNormal(rng, p.cpuBasePct*tier.memScale*sc.cpuMult*dayFactor, 0.16, 4.0, 88.0)
		memMiB := logNormal(rng, p.memBaseMiB*tier.memScale*sc.memMult*dayFactor, 0.14, 72.0, 960.0)
		memKiB := memMiB * 1024.0
		payload, _ := json.Marshal(protocol.ResourceWindowPayload{
			WindowDurationMS: 30000,
			CPUPct:           cpu,
			MemoryKind:       memKind,
			MemoryPeakKiB:    memKiB,
			MemoryAvgKiB:     memKiB * 0.88,
			SampleCount:      6,
		})
		return protocol.Event{EventID: id, Kind: protocol.KindResourceWindow, OccurredAtMS: ts, ContractVersion: 1, Scene: scene, PolicyID: "default_v1", Payload: payload}

	case 3: // network_summary
		calls := int64(25 + rng.Intn(25))
		// Binomial-like failure count so daily success rate moves smoothly with realistic variance.
		var fails int64
		effFailRate := p.apiFailRate * dayFactor
		for c := int64(0); c < calls; c++ {
			if rng.Float64() < effFailRate {
				fails++
			}
		}
		var buckets [contract.HistogramBucketCount]int64
		var sumMS float64
		for c := int64(0); c < calls; c++ {
			d := logNormal(rng, p.apiMedMS*dayFactor, 0.34, 28, 8000)
			buckets[contract.DurationBucketIndex(d)]++
			sumMS += d
		}
		var fc protocol.NetworkFailureCounts
		for fIdx := int64(0); fIdx < fails; fIdx++ {
			r := rng.Float64()
			switch {
			case r < 0.44:
				fc.HTTP++
			case r < 0.68:
				fc.Timeout++
			case r < 0.84:
				fc.Network++
			case r < 0.93:
				fc.Business++
			default:
				fc.Parse++
			}
		}
		payload, _ := json.Marshal(protocol.NetworkSummaryPayload{
			WindowDurationMS: 30000,
			CallCount:        calls,
			FailureCounts:    fc,
			DurationBuckets:  buckets[:],
			DurationSumMS:    sumMS,
		})
		return protocol.Event{EventID: id, Kind: protocol.KindNetworkSummary, OccurredAtMS: ts, ContractVersion: 1, Scene: scene, PolicyID: "default_v1", Payload: payload}

	case 4: // network_transport (with authentic W3C trace_id & span_id for OTLP end-to-end correlation)
		ops := []struct {
			op     string
			method string
			scale  float64
		}{
			{"/api/v1/feed", "GET", 1.0},
			{"/api/v1/gallery", "GET", 1.25},
			{"/api/v1/stream/article", "POST", 1.45},
			{"/api/v1/user/profile", "GET", 0.62},
		}
		chosen := ops[(seq/6)%len(ops)]
		reused := rng.Float64() < 0.68
		dns := 0.0
		tcp := 0.0
		tls := 0.0
		if !reused {
			dns = logNormal(rng, 14.0, 0.30, 3, 180)
			tcp = logNormal(rng, 22.0, 0.28, 6, 260)
			tls = logNormal(rng, 38.0, 0.28, 10, 420)
			if p.version == "1.1.0" {
				tls += 45.0 * chosen.scale // mild connection-pool churn regression
			}
		}
		ttfb := logNormal(rng, p.apiMedMS*0.58*chosen.scale*dayFactor, 0.32, 18, 4500)
		body := logNormal(rng, p.apiMedMS*0.24*chosen.scale*dayFactor, 0.30, 6, 1800)
		total := dns + tcp + tls + ttfb + body
		res := "success"
		status := 200
		if rng.Float64() < 0.08 {
			status = 304
		}
		if rng.Float64() < p.apiFailRate*1.35*dayFactor {
			fr := rng.Float64()
			switch {
			case fr < 0.45:
				res = "failed"
				status = 502
			case fr < 0.66:
				res = "failed"
				status = 504
			case fr < 0.82:
				res = "failed"
				status = 429
			case fr < 0.90:
				res = "failed"
				status = 401
			default:
				res = "timeout"
				status = 0
				total += 1600
			}
		}
		proto := "h2"
		if rng.Float64() < 0.30 {
			proto = "h3"
		}
		netTypes := []string{"wifi", "5g", "4g"}
		netType := netTypes[rng.Intn(len(netTypes))]
		payload, _ := json.Marshal(protocol.NetworkTransportPayload{
			Operation:        chosen.op,
			Method:           chosen.method,
			StatusCode:       status,
			Result:           res,
			DNSMS:            &dns,
			TCPMS:            &tcp,
			TLSMS:            &tls,
			TTFBMS:           &ttfb,
			BodyMS:           &body,
			TotalMS:          total,
			ConnectionReused: reused,
			Protocol:         proto,
			NetworkType:      netType,
			TraceID:          randomHex(rng, 16),
			SpanID:           randomHex(rng, 8),
		})
		return protocol.Event{EventID: id, Kind: protocol.KindNetworkStage, OccurredAtMS: ts, ContractVersion: 1, Scene: scene, PolicyID: "default_v1", Payload: payload}

	default: // js_longtask, custom_scene, or crash/ANR/abnormal_exit
		if rng.Float64() < p.crashRate*3.0*tier.crashScale*dayFactor {
			switch (seq / 6) % 3 {
			case 0: // Crash with build-bound obfuscated frames on 1.1.0 for live symbolication!
				frames := []protocol.StackFrame{
					{Module: "AtlasDemo", Symbol: "a.b.c.a", File: "SourceFile", Line: 92, InApp: true},
					{Module: "AtlasDemo", Symbol: "com.caliper.demo.feed.FeedAdapter.onBindViewHolder", File: "FeedAdapter.kt", Line: 148, InApp: true},
				}
				fingerprint := "fp-decoder-crash-" + platform
				exception := "OutOfMemoryError"
				title := "OutOfMemoryError in FeedImageDecoder.decodeSync"
				if platform == "ios" {
					frames = []protocol.StackFrame{
						{Module: "AtlasDemo", Symbol: "0x10004220", Address: "0x10004220", InApp: true},
						{Module: "AtlasDemo", Symbol: "0x10008010", Address: "0x10008010", InApp: true},
					}
					title = "EXC_BAD_ACCESS in ImageDecoder.decodeFrame"
					exception = "EXC_BAD_ACCESS"
				}
				// A pre-existing cache failure spans releases. Only the regressed
				// build has the new decoder failure and its matching R8/dSYM files.
				if p.version != "1.1.0" || (seq/18)%4 == 1 {
					fingerprint = "fp-cache-crash-" + platform
					title = exception + " in ImageCache.evict"
					frames = []protocol.StackFrame{{Module: "AtlasDemo", Symbol: "ImageCache.evict", InApp: true}}
				}
				payload, _ := json.Marshal(protocol.StabilityPayload{
					Fingerprint:   fingerprint,
					Title:         title,
					Fatal:         true,
					ExceptionType: exception,
					ThreadName:    "main",
					Frames:        frames,
					Breadcrumbs: []protocol.Breadcrumb{
						{TimestampMS: ts - 3500, Category: "navigation", Message: "enter home_feed"},
						{TimestampMS: ts - 1200, Category: "network", Message: "GET /api/v1/gallery 200 (480ms)"},
						{TimestampMS: ts - 250, Category: "memory", Message: "low memory trim level=RUNNING_CRITICAL"},
					},
				})
				return protocol.Event{EventID: id, Kind: protocol.KindCrash, OccurredAtMS: ts, ContractVersion: 1, Scene: scene, PolicyID: "default_v1", Payload: payload}
			case 1: // ANR / Watchdog
				payload, _ := json.Marshal(protocol.StabilityPayload{
					Fingerprint:   "fp-main-thread-anr-" + platform,
					Title:         "Main Thread Blocked > 5000ms (StreamingReader JSON parse)",
					Fatal:         false,
					ExceptionType: "ANR",
					ThreadName:    "main",
					Frames: []protocol.StackFrame{
						{Module: "HermesBundle", Symbol: "index.bundle:1:12", InApp: true},
						{Module: "ReactNative", Symbol: "JSIExecutor.callFunctionReturnFlushedQueue", File: "JSIExecutor.cpp", Line: 214, InApp: false},
					},
					Breadcrumbs: []protocol.Breadcrumb{
						{TimestampMS: ts - 6000, Category: "navigation", Message: "open streaming_reader"},
						{TimestampMS: ts - 5100, Category: "js_longtask", Message: "renderTokenChunk blocked 1480ms"},
					},
				})
				return protocol.Event{EventID: id, Kind: protocol.KindANR, OccurredAtMS: ts, ContractVersion: 1, Scene: "streaming_reader", PolicyID: "default_v1", Payload: payload}
			default: // Abnormal Exit (OOM / LMK)
				payload, _ := json.Marshal(protocol.StabilityPayload{
					Fingerprint:       "fp-abnormal-lmk-" + platform,
					Title:             "Abnormal Background/Foreground OOM Termination (LMK)",
					Fatal:             true,
					ExitReason:        "REASON_LOW_MEMORY",
					ProcessImportance: "IMPORTANCE_FOREGROUND",
					Breadcrumbs: []protocol.Breadcrumb{
						{TimestampMS: ts - 15000, Category: "resource", Message: "memory peak crossed 288 MiB"},
					},
				})
				return protocol.Event{EventID: id, Kind: protocol.KindAbnormalExit, OccurredAtMS: ts, ContractVersion: 1, Scene: "media_gallery", PolicyID: "default_v1", Payload: payload}
			}
		}
		if (seq/6)%2 == 0 {
			type journeySpec struct {
				name   string
				scale  float64
				stages []string
			}
			journeys := []journeySpec{
				{"article_open_to_readable", 1.0, []string{"cache_lookup", "api_fetch", "markdown_parse", "layout_render"}},
				{"feed_refresh_pipeline", 0.85, []string{"network_fetch", "json_decode", "image_prefetch", "list_diff"}},
				{"media_decode_pipeline", 1.20, []string{"disk_read", "codec_decode", "gpu_upload"}},
			}
			j := journeys[(seq/12)%len(journeys)]
			totalDur := logNormal(rng, p.apiMedMS*1.40*j.scale*tier.startupScale*dayFactor, 0.28, 60, 4500)
			jStatus := "success"
			errCode := ""
			if rng.Float64() < p.apiFailRate*1.1*dayFactor {
				if rng.Float64() < 0.65 {
					jStatus = "failure"
					errCode = "ERR_DECODE_OR_UPSTREAM"
				} else {
					jStatus = "timeout"
					errCode = "ERR_STAGE_TIMEOUT"
					totalDur += 900
				}
			}
			weights := []float64{0.15, 0.42, 0.25, 0.18}
			stages := make([]protocol.SceneStage, 0, len(j.stages))
			for idx, stName := range j.stages {
				w := weights[idx%len(weights)]
				stages = append(stages, protocol.SceneStage{
					Name:       stName,
					DurationMS: totalDur * w,
				})
			}
			payload, _ := json.Marshal(protocol.CustomScenePayload{
				JourneyName: j.name,
				Status:      jStatus,
				DurationMS:  &totalDur,
				ErrorCode:   errCode,
				Stages:      stages,
			})
			return protocol.Event{EventID: id, Kind: protocol.KindCustomScene, OccurredAtMS: ts, ContractVersion: 1, Scene: scene, PolicyID: "default_v1", Payload: payload}
		}
		cnt := int64(1 + rng.Intn(3))
		blk := float64(cnt) * logNormal(rng, 58.0+p.jankRate*750.0, 0.22, 45.0, 900.0)
		payload, _ := json.Marshal(protocol.JSLongTaskPayload{
			WindowDurationMS: 30000,
			LongTaskCount:    cnt,
			TotalBlockingMS:  blk,
			MaxTaskMS:        blk * 0.6,
		})
		return protocol.Event{EventID: id, Kind: protocol.KindJSLongTask, OccurredAtMS: ts, ContractVersion: 1, Scene: "streaming_reader", PolicyID: "default_v1", Payload: payload}
	}
}

// Each Flutter install contributes one startup, one coherent scene window
// (frames, resources and logical requests), and a measured page load.
func flutterBatch(rng *rand.Rand, seq int, platform string, p releaseProfile, tier deviceTier, factor float64, ts int64) protocol.BatchEnvelope {
	events := make([]protocol.Event, 0, 5)
	for kind := 0; kind < 4; kind++ {
		e := buildSyntheticEvent(rng, seq*6+kind, platform, "flutter", p, tier, factor, ts)
		e.EventID = "flutter-" + e.EventID
		events = append(events, e)
	}
	events = append(events, firstPage(rng, p, events[0], events[1].Scene))
	return protocol.BatchEnvelope{SchemaVersion: 1, Resource: protocol.Resource{
		AppID: "dev.caliper.demo", Platform: platform, Env: "prod", AppVersion: p.version, BuildNumber: p.build,
		GitSHA: p.gitSHA, Adapter: "flutter", SDKName: "caliper-flutter", SDKVersion: "1.11.0",
		InstallHash: fmt.Sprintf("%016x", rng.Uint64()), DeviceModel: tier.model, OSVersion: tier.osVersion,
	}, Events: events}
}

func firstPage(rng *rand.Rand, p releaseProfile, first protocol.Event, scene string) protocol.Event {
	ttid := logNormal(rng, p.startupMedMS*0.45, 0.22, 80, 1500)
	ttfd := ttid + logNormal(rng, p.apiMedMS*1.8, 0.25, 60, 3000)
	screen := protocol.ScreenLoadPayload{ScreenName: scene, TTIDMS: &ttid, TTFDMS: &ttfd, Result: "success"}
	payload, _ := json.Marshal(screen)
	return protocol.Event{EventID: "page-" + first.EventID, Kind: protocol.KindScreenLoad, OccurredAtMS: first.OccurredAtMS, ContractVersion: 1, Scene: screen.ScreenName, Payload: payload}
}

func postGzip(client *http.Client, url, apiKey string, body protocol.BatchEnvelope) error {
	// Replay emits all synthetic events, including diagnostic records.
	for i := range body.Events {
		body.Events[i].PolicyID = "demo-full"
		body.Events[i].SampleRatePPM = 1_000_000
	}
	raw, err := json.Marshal(body)
	if err != nil {
		return err
	}
	var buf bytes.Buffer
	gz := gzip.NewWriter(&buf)
	if _, err := gz.Write(raw); err != nil {
		return err
	}
	if err := gz.Close(); err != nil {
		return err
	}
	req, err := http.NewRequest(http.MethodPost, url, &buf)
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Content-Encoding", "gzip")
	if apiKey != "" {
		req.Header.Set("X-Caliper-Key", apiKey)
	}
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusAccepted {
		msg, _ := io.ReadAll(resp.Body)
		return fmt.Errorf("HTTP %d: %s", resp.StatusCode, string(msg))
	}
	var result storage.IngestResult
	if err := json.NewDecoder(resp.Body).Decode(&result); err != nil {
		return fmt.Errorf("invalid ingestion receipt: %w", err)
	}
	if result.Rejected != 0 || result.Accepted+result.Duplicates != len(body.Events) {
		return fmt.Errorf("expected %d events, receipt %+v", len(body.Events), result)
	}
	return nil
}

func buildDiagnosticEvents(platform string, prof releaseProfile, tsMS int64) []protocol.Event {
	regressed := prof.version == "1.1.0"
	memKind := "android_pss_kib"
	hotFrame := "a.b.c.a(SourceFile:92)" // Retraces via atlas-android-1.1.0-110.r8.txt -> FeedImageDecoder.decodeSync
	cacheClass := "BitmapImageCache"
	if platform == "ios" {
		memKind = "ios_phys_footprint_kib"
		hotFrame = "0x10004220" // Resolves via atlas-ios-1.1.0-110.dsym.json -> ImageDecoder.decodeFrame(_:)
		cacheClass = "UIImageDiskCache"
	}

	hotSamples := int64(22)
	if regressed {
		hotSamples = 58
	}
	nativePayload, _ := json.Marshal(protocol.CPUProfilePayload{
		Runtime:          "native",
		ThreadName:       "main",
		SampleIntervalMS: 10,
		DurationMS:       5000,
		TotalSamples:     100,
		Stacks: []protocol.ProfileStackSample{
			{Frames: []string{"MainRunLoop", "HomeFeedController.renderVisibleCells", hotFrame}, Samples: hotSamples},
			{Frames: []string{"MainRunLoop", "HomeFeedController.renderVisibleCells", "LayoutEngine.measure"}, Samples: 100 - hotSamples - 12},
			{Frames: []string{"MainRunLoop", "NetworkClient.dispatch"}, Samples: 12},
		},
	})

	hermesHot := int64(22)
	if regressed {
		hermesHot = 54
	}
	hermesPayload, _ := json.Marshal(protocol.CPUProfilePayload{
		Runtime:          "hermes",
		ThreadName:       "mqt_js",
		SampleIntervalMS: 10,
		DurationMS:       5000,
		TotalSamples:     100,
		Stacks: []protocol.ProfileStackSample{
			{Frames: []string{"(root)", "index.bundle:1:12", "MarkdownParser.parseSync"}, Samples: hermesHot},
			{Frames: []string{"(root)", "ReactReconciler.commitMutationEffects"}, Samples: 100 - hermesHot},
		},
	})

	cacheKiB := 44.0 * 1024
	totalRetKiB := 188.0 * 1024
	cacheInst := int64(145)
	trigger := "manual"
	if regressed {
		cacheKiB = 112.0 * 1024
		totalRetKiB = 264.0 * 1024
		cacheInst = 420
		trigger = "high_watermark"
	}
	heapPayload, _ := json.Marshal(protocol.HeapSnapshotPayload{
		TriggerReason:     trigger,
		MemoryKind:        memKind,
		TotalAllocatedKiB: totalRetKiB * 1.15,
		TotalRetainedKiB:  totalRetKiB,
		MemoryLimitKiB:    512 * 1024,
		Dominators: []protocol.HeapDominator{
			{ClassName: cacheClass, InstanceCount: cacheInst, RetainedKiB: cacheKiB, RetainerPath: []string{"AtlasApplication", "FeedImagePipeline", cacheClass}},
			{ClassName: "StreamingTokenBuffer", InstanceCount: 240, RetainedKiB: 28 * 1024, RetainerPath: []string{"StreamingReaderController", "StreamingTokenBuffer"}},
			{ClassName: "SQLitePageCache", InstanceCount: 64, RetainedKiB: 16 * 1024, RetainerPath: []string{"LocalArticleStore", "SQLitePageCache"}},
		},
	})

	return []protocol.Event{
		{
			EventID:         fmt.Sprintf("prof-nat-%s-%s", platform, prof.version),
			Kind:            protocol.KindCPUProfile,
			OccurredAtMS:    tsMS,
			ContractVersion: 1,
			Scene:           "home_feed",
			Payload:         nativePayload,
		},
		{
			EventID:         fmt.Sprintf("prof-js-%s-%s", platform, prof.version),
			Kind:            protocol.KindCPUProfile,
			OccurredAtMS:    tsMS + 1000,
			ContractVersion: 1,
			Scene:           "streaming_reader",
			Payload:         hermesPayload,
		},
		{
			EventID:         fmt.Sprintf("heap-snap-%s-%s", platform, prof.version),
			Kind:            protocol.KindHeapSnapshot,
			OccurredAtMS:    tsMS + 2000,
			ContractVersion: 1,
			Scene:           "home_feed",
			Payload:         heapPayload,
		},
	}
}

func floatPtr(v float64) *float64 { return &v }

type artifactUploadSpec struct {
	eventID     string
	contentType string
	body        []byte
}

func sha256HexBytes(b []byte) string {
	sum := sha256.Sum256(b)
	return hex.EncodeToString(sum[:])
}

func uploadArtifactBlob(client *http.Client, target, apiKey, eventID, contentType string, raw []byte) error {
	req, err := http.NewRequest(http.MethodPost, target+"/v1/diagnostics/artifacts/"+eventID+"/upload", bytes.NewReader(raw))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", contentType)
	if apiKey != "" {
		req.Header.Set("X-Caliper-Key", apiKey)
	}
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		msg, _ := io.ReadAll(io.LimitReader(resp.Body, 2048))
		return fmt.Errorf("HTTP %d: %s", resp.StatusCode, string(msg))
	}
	return nil
}

// buildMaskedWireframePNG synthesizes a compact, Zero-PII redacted mobile screen wireframe PNG
// with solid masked content blocks so Console M4 previews render real objectstore-backed images.
func buildMaskedWireframePNG(w, h int) []byte {
	img := image.NewRGBA(image.Rect(0, 0, w, h))
	bg := color.RGBA{18, 23, 33, 255}
	topBar := color.RGBA{30, 39, 56, 255}
	card := color.RGBA{36, 46, 66, 255}
	maskedImg := color.RGBA{58, 72, 102, 255}
	maskedText := color.RGBA{84, 98, 124, 255}
	accent := color.RGBA{22, 93, 255, 255}
	redBanner := color.RGBA{245, 63, 63, 255}

	fillRect := func(x0, y0, x1, y1 int, c color.RGBA) {
		for y := y0; y < y1 && y < h; y++ {
			for x := x0; x < x1 && x < w; x++ {
				if x >= 0 && y >= 0 {
					img.SetRGBA(x, y, c)
				}
			}
		}
	}
	fillRect(0, 0, w, h, bg)
	fillRect(0, 0, w, 34, topBar)
	fillRect(14, 11, 78, 22, maskedText)
	fillRect(w-56, 10, w-14, 24, accent)
	// Redacted feed cards
	for row := 0; row < 3; row++ {
		top := 48 + row*112
		fillRect(14, top, w-14, top+98, card)
		fillRect(24, top+10, 104, top+88, maskedImg)    // masked image box
		fillRect(116, top+16, w-28, top+28, maskedText) // masked title line
		fillRect(116, top+38, w-52, top+48, maskedText) // masked subtitle line
		fillRect(116, top+60, w-74, top+70, maskedText) // masked metadata line
	}
	// Highlighted fault card outline at bottom
	fillRect(14, h-46, w-14, h-16, redBanner)
	fillRect(26, h-35, w-60, h-26, color.RGBA{255, 236, 232, 255})

	var buf bytes.Buffer
	_ = png.Encode(&buf, img)
	return buf.Bytes()
}

func buildMaskedLayoutSnapshotJSON(platform, screen string) []byte {
	rootClass := "android.widget.FrameLayout"
	listClass := "androidx.recyclerview.widget.RecyclerView"
	imgClass := "android.widget.ImageView"
	txtClass := "android.widget.TextView"
	if platform == "ios" {
		rootClass = "UIWindow"
		listClass = "UICollectionView"
		imgClass = "UIImageView"
		txtClass = "UILabel"
	}
	doc := map[string]any{
		"schema":   "caliper.layout_snapshot.v1",
		"masked":   true,
		"pii_mode": "zero_text_zero_image",
		"screen":   screen,
		"viewport": map[string]int{"width": 1080, "height": 2400},
		"root": map[string]any{
			"class": rootClass, "id": "root_container", "bounds": []int{0, 0, 1080, 2400},
			"children": []map[string]any{
				{"class": txtClass, "id": "top_nav_title", "bounds": []int{48, 88, 420, 148}, "masked": true},
				{
					"class": listClass, "id": screen + "_list", "bounds": []int{0, 180, 1080, 2260},
					"children": []map[string]any{
						{"class": imgClass, "id": "hero_media_tile_0", "bounds": []int{32, 200, 1048, 840}, "masked": true},
						{"class": txtClass, "id": "card_caption_0", "bounds": []int{32, 864, 880, 920}, "masked": true},
						{"class": imgClass, "id": "hero_media_tile_1", "bounds": []int{32, 960, 1048, 1600}, "masked": true},
					},
				},
			},
		},
	}
	raw, _ := json.Marshal(doc)
	return raw
}

func buildRichFaultSessionBatches(platform string, prof releaseProfile, tier deviceTier, baseTS int64) ([]protocol.BatchEnvelope, []artifactUploadSpec) {
	platCode := "a"
	anchor := "application_on_create"
	fluencyAlgo := "android_frame_metrics_deadline"
	memKind := "android_pss_kib"
	crashFrames := []protocol.StackFrame{
		{Module: "AtlasDemo", Symbol: "a.b.c.a", File: "SourceFile", Line: 92, InApp: true},
		{Module: "AtlasDemo", Symbol: "com.caliper.demo.feed.FeedAdapter.onBindViewHolder", File: "FeedAdapter.kt", Line: 148, InApp: true},
	}
	crashTitle := "OutOfMemoryError in FeedImageDecoder.decodeSync"
	crashExc := "OutOfMemoryError"
	if platform == "ios" {
		platCode = "b"
		anchor = "process_main"
		fluencyAlgo = "ios_display_link"
		memKind = "ios_phys_footprint_kib"
		crashFrames = []protocol.StackFrame{
			{Module: "AtlasDemo", Symbol: "0x10004220", Address: "0x10004220", InApp: true},
			{Module: "AtlasDemo", Symbol: "0x10008010", Address: "0x10008010", InApp: true},
		}
		crashTitle = "EXC_BAD_ACCESS in ImageDecoder.decodeFrame"
		crashExc = "EXC_BAD_ACCESS"
	}

	makeRes := func(installHex, userHex, adapter string) protocol.Resource {
		return protocol.Resource{
			AppID:       "dev.caliper.demo",
			Platform:    platform,
			Env:         "prod",
			AppVersion:  prof.version,
			BuildNumber: prof.build,
			GitSHA:      prof.gitSHA,
			SymbolID:    fmt.Sprintf("sym-%s-%s-%s", platform, prof.version, prof.build),
			Adapter:     adapter,
			SDKName:     "caliper-" + platform,
			SDKVersion:  "1.12.0",
			InstallHash: installHex,
			UserHash:    userHex,
			DeviceModel: tier.model,
			OSVersion:   tier.osVersion,
		}
	}

	// Story 1: Fatal Crash session (cold start -> screen_load -> spans -> slow gallery API -> memory surge -> crash + masked screenshot & layout snapshot)
	s1 := fmt.Sprintf("1111111%s-1111-4111-8111-000000000001", platCode)
	t1 := baseTS
	trace1 := fmt.Sprintf("4bf92f3577b34da6a3ce929d0e0e47%s1", platCode)
	rootSpan1 := fmt.Sprintf("00f067aa0ba902%s1", platCode)
	childSpan1 := fmt.Sprintf("00f067aa0ba902%s2", platCode)
	crashEvtID := fmt.Sprintf("story-crash-%s-0001", platform)

	s1Startup, _ := json.Marshal(protocol.StartupPayload{
		TotalDurationMS: 860, NativeInitMS: floatPtr(250), FirstFrameMS: floatPtr(215),
		ColdStart: true, LaunchType: "cold", StartAnchor: anchor, EndAnchor: "first_content_frame", Result: "success",
	})
	s1Screen, _ := json.Marshal(protocol.ScreenLoadPayload{
		ScreenName: "home_feed", TTIDMS: floatPtr(310), TTFDMS: floatPtr(890), Result: "success",
	})
	s1RootSpan, _ := json.Marshal(protocol.SpanPayload{
		TraceID: trace1, SpanID: rootSpan1, Name: "home_feed.hydrate",
		StartTimeMS: t1 + 1200, DurationMS: 740, Status: "ok",
		Attributes:  map[string]string{"cache.hit": "false", "feed.page": "1"},
		Checkpoints: []protocol.SpanCheckpoint{{Name: "first_card", OffsetMS: 290}, {Name: "images_queued", OffsetMS: 610}},
	})
	s1ChildSpan, _ := json.Marshal(protocol.SpanPayload{
		TraceID: trace1, SpanID: childSpan1, ParentSpanID: rootSpan1, Name: "image_decoder.prefetch",
		StartTimeMS: t1 + 1500, DurationMS: 420, Status: "error",
		Attributes: map[string]string{"bitmap.count": "18"},
	})
	s1Net, _ := json.Marshal(protocol.NetworkTransportPayload{
		Operation: "/api/v1/gallery", Method: "GET", StatusCode: 200, Result: "success",
		DNSMS: floatPtr(18), TCPMS: floatPtr(34), TLSMS: floatPtr(48), TTFBMS: floatPtr(312), BodyMS: floatPtr(246),
		TotalMS: 658, Protocol: "h2", NetworkType: "wifi", TraceID: trace1, SpanID: childSpan1,
	})
	s1Res, _ := json.Marshal(protocol.ResourceWindowPayload{
		WindowDurationMS: 10000, CPUPct: 42.6, MemoryKind: memKind, MemoryPeakKiB: 318 * 1024, MemoryAvgKiB: 286 * 1024, SampleCount: 5,
	})
	s1Crash, _ := json.Marshal(protocol.StabilityPayload{
		Fingerprint:   "fp-decoder-crash-" + platform,
		Title:         crashTitle,
		Fatal:         true,
		ExceptionType: crashExc,
		ThreadName:    "main",
		Frames:        crashFrames,
		Breadcrumbs: []protocol.Breadcrumb{
			{TimestampMS: t1 + 900, Category: "lifecycle", Message: "cold launch finished (860ms)"},
			{TimestampMS: t1 + 1250, Category: "navigation", Message: "enter home_feed"},
			{TimestampMS: t1 + 2100, Category: "network", Message: "GET /api/v1/gallery 200 (658ms)"},
			{TimestampMS: t1 + 5200, Category: "ui", Message: "fling scroll media_gallery (18 high-res items)"},
			{TimestampMS: t1 + 7800, Category: "memory", Message: "trim level=RUNNING_CRITICAL peak=318MiB"},
		},
	})
	shotPNG := buildMaskedWireframePNG(240, 440)
	layout1JSON := buildMaskedLayoutSnapshotJSON(platform, "media_gallery")
	layout2JSON := buildMaskedLayoutSnapshotJSON(platform, "streaming_reader")
	shot1EvtID := fmt.Sprintf("story-s1-shot-%s", platform)
	lay1EvtID := fmt.Sprintf("story-s1-lay-%s", platform)
	lay2EvtID := fmt.Sprintf("story-s2-lay-%s", platform)

	s1Shot, _ := json.Marshal(protocol.DiagnosticArtifactPayload{
		ArtifactType: "screenshot", TriggerEventID: crashEvtID, TriggerKind: protocol.KindCrash,
		ContentType: "image/png", SizeBytes: int64(len(shotPNG)), SHA256: sha256HexBytes(shotPNG),
		Masked: true, WidthPx: 240, HeightPx: 440,
	})
	s1Layout, _ := json.Marshal(protocol.DiagnosticArtifactPayload{
		ArtifactType: "layout_snapshot", TriggerEventID: crashEvtID, TriggerKind: protocol.KindCrash,
		ContentType: "application/json", SizeBytes: int64(len(layout1JSON)), SHA256: sha256HexBytes(layout1JSON),
		Masked: true,
	})

	// Story 2: ANR / Watchdog session (warm launch -> screen_load -> fluency jank -> JS longtask -> ANR + masked layout snapshot)
	s2 := fmt.Sprintf("2222222%s-2222-4222-8222-000000000002", platCode)
	t2 := baseTS + 60_000
	anrEvtID := fmt.Sprintf("story-anr-%s-0002", platform)
	s2Startup, _ := json.Marshal(protocol.StartupPayload{
		TotalDurationMS: 220, ColdStart: false, LaunchType: "warm",
		StartAnchor: "activity_restart", EndAnchor: "first_content_frame", Result: "success",
	})
	s2Screen, _ := json.Marshal(protocol.ScreenLoadPayload{
		ScreenName: "streaming_reader", TTIDMS: floatPtr(410), TTFDMS: floatPtr(1450), Result: "success",
	})
	readerStack := []string{"StreamingReader.parseTokenChunk(StreamingReader.kt:146)", "ReaderController.updateText(ReaderController.kt:72)"}
	if platform == "ios" {
		readerStack = []string{"StreamingReader.parseTokenChunk(_:) (StreamingReader.swift:146)", "ReaderController.updateText(_:) (ReaderController.swift:72)"}
	}
	s2Fluency, _ := json.Marshal(protocol.FluencyWindowPayload{
		Algorithm: fluencyAlgo, WindowDurationMS: 10000, FrameCount: 420, JankFrameCount: 46, SevereJankFrameCount: 12,
		RefreshRateHz: 60, StallStack: readerStack,
	})
	s2LongTask, _ := json.Marshal(protocol.JSLongTaskPayload{
		WindowDurationMS: 10000, LongTaskCount: 7, TotalBlockingMS: 3240, MaxTaskMS: 1480,
	})
	s2ANR, _ := json.Marshal(protocol.StabilityPayload{
		Fingerprint:   "fp-main-thread-anr-" + platform,
		Title:         "Main Thread Blocked > 5000ms (StreamingReader JSON parse)",
		Fatal:         false,
		ExceptionType: "ANR",
		ThreadName:    "main",
		Frames: []protocol.StackFrame{
			{Module: "HermesBundle", Symbol: "index.bundle:1:12", InApp: true},
			{Module: "ReactNative", Symbol: "JSIExecutor.callFunctionReturnFlushedQueue", File: "JSIExecutor.cpp", Line: 214, InApp: false},
		},
		Breadcrumbs: []protocol.Breadcrumb{
			{TimestampMS: t2 + 400, Category: "lifecycle", Message: "warm resume (220ms)"},
			{TimestampMS: t2 + 1600, Category: "navigation", Message: "open streaming_reader"},
			{TimestampMS: t2 + 5400, Category: "js_longtask", Message: "renderTokenChunk blocked 1480ms"},
			{TimestampMS: t2 + 9500, Category: "watchdog", Message: "main thread unresponsive > 5000ms"},
		},
	})
	s2Layout, _ := json.Marshal(protocol.DiagnosticArtifactPayload{
		ArtifactType: "layout_snapshot", TriggerEventID: anrEvtID, TriggerKind: protocol.KindANR,
		ContentType: "application/json", SizeBytes: int64(len(layout2JSON)), SHA256: sha256HexBytes(layout2JSON),
		Masked: true,
	})

	// Story 3: Abnormal Exit (OOM / LMK) session
	s3 := fmt.Sprintf("3333333%s-3333-4333-8333-000000000003", platCode)
	t3 := baseTS + 120_000
	s3Startup, _ := json.Marshal(protocol.StartupPayload{
		TotalDurationMS: 790, NativeInitMS: floatPtr(220), FirstFrameMS: floatPtr(195),
		ColdStart: true, LaunchType: "cold", StartAnchor: anchor, EndAnchor: "first_content_frame", Result: "success",
	})
	s3Screen, _ := json.Marshal(protocol.ScreenLoadPayload{
		ScreenName: "media_gallery", TTIDMS: floatPtr(380), Result: "success",
	})
	s3Res, _ := json.Marshal(protocol.ResourceWindowPayload{
		WindowDurationMS: 10000, CPUPct: 51.2, MemoryKind: memKind, MemoryPeakKiB: 362 * 1024, MemoryAvgKiB: 331 * 1024, SampleCount: 6,
	})
	s3Exit, _ := json.Marshal(protocol.StabilityPayload{
		Fingerprint:       "fp-abnormal-lmk-" + platform,
		Title:             "Abnormal Background/Foreground OOM Termination (LMK)",
		Fatal:             true,
		ExitReason:        "REASON_LOW_MEMORY",
		ProcessImportance: "IMPORTANCE_FOREGROUND",
		Breadcrumbs: []protocol.Breadcrumb{
			{TimestampMS: t3 + 1200, Category: "navigation", Message: "open media_gallery"},
			{TimestampMS: t3 + 6800, Category: "resource", Message: "memory peak crossed 362 MiB"},
			{TimestampMS: t3 + 9800, Category: "system", Message: "os_memory_pressure=critical"},
		},
	})

	return []protocol.BatchEnvelope{
			{
				SchemaVersion: 1,
				Resource:      makeRes("111122223333444"+platCode, tier.demoUser, "native"),
				Events: []protocol.Event{
					{EventID: fmt.Sprintf("story-s1-start-%s", platform), Kind: protocol.KindStartup, OccurredAtMS: t1, ContractVersion: 1, SessionID: s1, Scene: "home_feed", PolicyID: "default_v1", Payload: s1Startup},
					{EventID: fmt.Sprintf("story-s1-scr-%s", platform), Kind: protocol.KindScreenLoad, OccurredAtMS: t1 + 1100, ContractVersion: 1, SessionID: s1, Scene: "home_feed", PolicyID: "default_v1", Payload: s1Screen},
					{EventID: fmt.Sprintf("story-s1-sp1-%s", platform), Kind: protocol.KindSpan, OccurredAtMS: t1 + 1940, ContractVersion: 1, SessionID: s1, Scene: "home_feed", PolicyID: "default_v1", Payload: s1RootSpan},
					{EventID: fmt.Sprintf("story-s1-sp2-%s", platform), Kind: protocol.KindSpan, OccurredAtMS: t1 + 1920, ContractVersion: 1, SessionID: s1, Scene: "home_feed", PolicyID: "default_v1", Payload: s1ChildSpan},
					{EventID: fmt.Sprintf("story-s1-net-%s", platform), Kind: protocol.KindNetworkStage, OccurredAtMS: t1 + 2100, ContractVersion: 1, SessionID: s1, Scene: "home_feed", PolicyID: "default_v1", Payload: s1Net},
					{EventID: fmt.Sprintf("story-s1-res-%s", platform), Kind: protocol.KindResourceWindow, OccurredAtMS: t1 + 7800, ContractVersion: 1, SessionID: s1, Scene: "media_gallery", PolicyID: "default_v1", Payload: s1Res},
					{EventID: crashEvtID, Kind: protocol.KindCrash, OccurredAtMS: t1 + 8100, ContractVersion: 1, SessionID: s1, Scene: "media_gallery", PolicyID: "default_v1", Payload: s1Crash},
					{EventID: shot1EvtID, Kind: protocol.KindDiagnosticArtifact, OccurredAtMS: t1 + 8250, ContractVersion: 1, SessionID: s1, Scene: "media_gallery", PolicyID: "default_v1", Payload: s1Shot},
					{EventID: lay1EvtID, Kind: protocol.KindDiagnosticArtifact, OccurredAtMS: t1 + 8280, ContractVersion: 1, SessionID: s1, Scene: "media_gallery", PolicyID: "default_v1", Payload: s1Layout},
				},
			},
			{
				SchemaVersion: 1,
				Resource:      makeRes("222233334444555"+platCode, tier.demoUser, "react-native"),
				Events: []protocol.Event{
					{EventID: fmt.Sprintf("story-s2-start-%s", platform), Kind: protocol.KindStartup, OccurredAtMS: t2, ContractVersion: 1, SessionID: s2, Scene: "streaming_reader", PolicyID: "default_v1", Payload: s2Startup},
					{EventID: fmt.Sprintf("story-s2-scr-%s", platform), Kind: protocol.KindScreenLoad, OccurredAtMS: t2 + 1500, ContractVersion: 1, SessionID: s2, Scene: "streaming_reader", PolicyID: "default_v1", Payload: s2Screen},
					{EventID: fmt.Sprintf("story-s2-fl-%s", platform), Kind: protocol.KindFluencyWindow, OccurredAtMS: t2 + 5200, ContractVersion: 1, SessionID: s2, Scene: "streaming_reader", PolicyID: "default_v1", Payload: s2Fluency},
					{EventID: fmt.Sprintf("story-s2-js-%s", platform), Kind: protocol.KindJSLongTask, OccurredAtMS: t2 + 5600, ContractVersion: 1, SessionID: s2, Scene: "streaming_reader", PolicyID: "default_v1", Payload: s2LongTask},
					{EventID: anrEvtID, Kind: protocol.KindANR, OccurredAtMS: t2 + 9900, ContractVersion: 1, SessionID: s2, Scene: "streaming_reader", PolicyID: "default_v1", Payload: s2ANR},
					{EventID: lay2EvtID, Kind: protocol.KindDiagnosticArtifact, OccurredAtMS: t2 + 10050, ContractVersion: 1, SessionID: s2, Scene: "streaming_reader", PolicyID: "default_v1", Payload: s2Layout},
				},
			},
			{
				SchemaVersion: 1,
				Resource:      makeRes("333344445555666"+platCode, tier.demoUser, "native"),
				Events: []protocol.Event{
					{EventID: fmt.Sprintf("story-s3-start-%s", platform), Kind: protocol.KindStartup, OccurredAtMS: t3, ContractVersion: 1, SessionID: s3, Scene: "media_gallery", PolicyID: "default_v1", Payload: s3Startup},
					{EventID: fmt.Sprintf("story-s3-scr-%s", platform), Kind: protocol.KindScreenLoad, OccurredAtMS: t3 + 1200, ContractVersion: 1, SessionID: s3, Scene: "media_gallery", PolicyID: "default_v1", Payload: s3Screen},
					{EventID: fmt.Sprintf("story-s3-res-%s", platform), Kind: protocol.KindResourceWindow, OccurredAtMS: t3 + 6800, ContractVersion: 1, SessionID: s3, Scene: "media_gallery", PolicyID: "default_v1", Payload: s3Res},
					{EventID: fmt.Sprintf("story-exit-%s-0003", platform), Kind: protocol.KindAbnormalExit, OccurredAtMS: t3 + 10200, ContractVersion: 1, SessionID: s3, Scene: "media_gallery", PolicyID: "default_v1", Payload: s3Exit},
				},
			},
		}, []artifactUploadSpec{
			{eventID: shot1EvtID, contentType: "image/png", body: shotPNG},
			{eventID: lay1EvtID, contentType: "application/json", body: layout1JSON},
			{eventID: lay2EvtID, contentType: "application/json", body: layout2JSON},
		}
}

func buildScreenLoadAndSpanBatch(rng *rand.Rand, platform string, prof releaseProfile, tier deviceTier, baseTS int64) protocol.BatchEnvelope {
	scale := 1.0
	if prof.version == "1.1.0" {
		scale = 1.42
	} else if prof.version == "1.2.0" {
		scale = 0.92
	}
	screenSpecs := []struct {
		name     string
		ttidMed  float64
		ttfdMult float64
		ttfdRate float64
	}{
		{"home_feed", 265 * scale, 2.3, 0.85},
		{"streaming_reader", 340 * scale, 2.6, 0.72},
		{"media_gallery", 410 * scale, 2.8, 0.55},
	}
	events := make([]protocol.Event, 0, 120)
	for sIdx, sc := range screenSpecs {
		for i := 0; i < 24; i++ {
			ts := baseTS + int64((sIdx*30+i)*2500)
			if i == 23 {
				raw, _ := json.Marshal(protocol.ScreenLoadPayload{ScreenName: sc.name, Result: "aborted"})
				events = append(events, protocol.Event{
					EventID: fmt.Sprintf("sl-%s-%s-%d-%02d", platform, prof.version, sIdx, i),
					Kind:    protocol.KindScreenLoad, OccurredAtMS: ts, ContractVersion: 1,
					Scene: sc.name, PolicyID: "default_v1", Payload: raw,
				})
				continue
			}
			ttid := logNormal(rng, sc.ttidMed, 0.25, 90, 4500)
			var ttfd *float64
			if rng.Float64() < sc.ttfdRate {
				v := ttid + logNormal(rng, sc.ttidMed*(sc.ttfdMult-1.0), 0.28, 60, 6000)
				ttfd = &v
			}
			raw, _ := json.Marshal(protocol.ScreenLoadPayload{
				ScreenName: sc.name, TTIDMS: &ttid, TTFDMS: ttfd, Result: "success",
			})
			events = append(events, protocol.Event{
				EventID: fmt.Sprintf("sl-%s-%s-%d-%02d", platform, prof.version, sIdx, i),
				Kind:    protocol.KindScreenLoad, OccurredAtMS: ts, ContractVersion: 1,
				Scene: sc.name, PolicyID: "default_v1", Payload: raw,
			})
		}
	}

	// Emit 2 realistic multi-span waterfall traces per release.
	traceTemplates := []struct {
		scene string
		root  string
		child []struct {
			name   string
			offMS  int64
			durMS  float64
			status string
		}
	}{
		{
			scene: "home_feed", root: "home_feed.cold_hydrate",
			child: []struct {
				name   string
				offMS  int64
				durMS  float64
				status string
			}{
				{"auth.session_token", 12, 64 * scale, "ok"},
				{"api.fetch_feed_page", 80, 290 * scale, "ok"},
				{"image_decoder.warm_cache", 385, 195 * scale, func() string {
					if prof.version == "1.1.0" {
						return "error"
					}
					return "ok"
				}()},
			},
		},
		{
			scene: "streaming_reader", root: "reader.open_article",
			child: []struct {
				name   string
				offMS  int64
				durMS  float64
				status string
			}{
				{"sqlite.load_cached_blocks", 8, 52 * scale, "ok"},
				{"markdown.parse_ast", 64, 210 * scale, "ok"},
				{"layout.measure_paragraphs", 280, 145 * scale, "ok"},
			},
		},
	}
	// Emit isolated warm & hot launches (strictly separated from cold-start distributions)
	// so Startup analytics & Console 2.4 showcase real n>=10 Zero-Lie Cold / Warm / Hot metrics.
	for i := 0; i < 12; i++ {
		warmDur := (230.0 + float64(rng.Intn(130))) * scale
		wPayload, _ := json.Marshal(protocol.StartupPayload{
			TotalDurationMS: warmDur,
			ColdStart:       false,
			LaunchType:      "warm",
			StartAnchor:     "activity_restart",
			EndAnchor:       "first_content_frame",
			Result:          "success",
		})
		events = append(events, protocol.Event{
			EventID: fmt.Sprintf("warm-%s-%s-%02d", platform, prof.version, i),
			Kind:    protocol.KindStartup, OccurredAtMS: baseTS + int64(50_000+i*1_200),
			ContractVersion: 1, Scene: "startup", PolicyID: "default_v1", Payload: wPayload,
		})
	}
	for i := 0; i < 12; i++ {
		hotDur := (72.0 + float64(rng.Intn(55))) * scale
		hPayload, _ := json.Marshal(protocol.StartupPayload{
			TotalDurationMS: hotDur,
			ColdStart:       false,
			LaunchType:      "hot",
			StartAnchor:     "activity_resume",
			EndAnchor:       "first_content_frame",
			Result:          "success",
		})
		events = append(events, protocol.Event{
			EventID: fmt.Sprintf("hot-%s-%s-%02d", platform, prof.version, i),
			Kind:    protocol.KindStartup, OccurredAtMS: baseTS + int64(80_000+i*1_000),
			ContractVersion: 1, Scene: "startup", PolicyID: "default_v1", Payload: hPayload,
		})
	}

	// Emit 10 trace executions per template (with realistic jitter) so per-span-name
	// Zero-Lie P50/P90/P95/P99 analytics pass the n >= 10 display gate cleanly while staying <= 200 events/batch.
	for rep := 0; rep < 10; rep++ {
		jitter := 0.88 + float64(rep%6)*0.05
		for tIdx, tpl := range traceTemplates {
			traceID := randomHex(rng, 16)
			rootSpanID := randomHex(rng, 8)
			startMS := baseTS + int64(200_000+rep*25_000+tIdx*10_000)
			rootDur := 620 * scale * jitter
			rootStatus := "ok"
			if prof.version == "1.1.0" && tIdx == 0 && rep%3 == 0 {
				rootStatus = "error"
			}
			rootPayload, _ := json.Marshal(protocol.SpanPayload{
				TraceID: traceID, SpanID: rootSpanID, Name: tpl.root,
				StartTimeMS: startMS, DurationMS: rootDur, Status: rootStatus,
				Attributes: map[string]string{"release": prof.version, "cache.warm": "true"},
				Checkpoints: []protocol.SpanCheckpoint{
					{Name: "ttid_frame", OffsetMS: 240 * scale * jitter},
					{Name: "data_bound", OffsetMS: 490 * scale * jitter},
				},
			})
			events = append(events, protocol.Event{
				EventID: fmt.Sprintf("sp-%s-%s-r%02d-%d-root", platform, prof.version, rep, tIdx),
				Kind:    protocol.KindSpan, OccurredAtMS: startMS + int64(rootDur), ContractVersion: 1,
				Scene: tpl.scene, PolicyID: "default_v1", Payload: rootPayload,
			})
			for cIdx, ch := range tpl.child {
				childSpanID := randomHex(rng, 8)
				if childSpanID == rootSpanID {
					childSpanID = "abcdef0123456789"
				}
				chStatus := ch.status
				if chStatus == "error" && rep%3 != 0 {
					chStatus = "ok"
				}
				chDur := ch.durMS * jitter
				chPayload, _ := json.Marshal(protocol.SpanPayload{
					TraceID: traceID, SpanID: childSpanID, ParentSpanID: rootSpanID, Name: ch.name,
					StartTimeMS: startMS + ch.offMS, DurationMS: chDur, Status: chStatus,
					Attributes: map[string]string{"stage.index": fmt.Sprintf("%d", cIdx+1)},
				})
				events = append(events, protocol.Event{
					EventID: fmt.Sprintf("sp-%s-%s-r%02d-%d-c%d", platform, prof.version, rep, tIdx, cIdx),
					Kind:    protocol.KindSpan, OccurredAtMS: startMS + ch.offMS + int64(chDur), ContractVersion: 1,
					Scene: tpl.scene, PolicyID: "default_v1", Payload: chPayload,
				})
			}
		}
	}

	return protocol.BatchEnvelope{
		SchemaVersion: 1,
		Resource: protocol.Resource{
			AppID: "dev.caliper.demo", Platform: platform, Env: "prod",
			AppVersion: prof.version, BuildNumber: prof.build, GitSHA: prof.gitSHA,
			SymbolID: fmt.Sprintf("sym-%s-%s-%s", platform, prof.version, prof.build),
			Adapter:  "native", SDKName: "caliper-" + platform, SDKVersion: "1.12.0",
			InstallHash: fmt.Sprintf("%016x", rng.Uint64()),
			DeviceModel: tier.model, OSVersion: tier.osVersion,
		},
		Events: events,
	}
}
