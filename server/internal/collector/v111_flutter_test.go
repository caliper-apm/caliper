package collector

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/caliper-apm/caliper/server/internal/storage"
)

func TestV111FlutterAdapterEndToEndIngestSymbolicationAndAlgorithmIsolation(t *testing.T) {
	store, err := storage.OpenEmbedded("")
	if err != nil {
		t.Fatalf("open embedded: %v", err)
	}
	defer store.Close()

	h := NewHandler(store, store, Config{})
	ts := httptest.NewServer(h)
	defer ts.Close()

	// 1. Ingest a full Flutter telemetry batch covering all 5 mobile pillars + Dart CPU/Heap payloads.
	var events []map[string]any
	baseTS := int64(1763600000000)
	for i := 0; i < 12; i++ {
		events = append(events, map[string]any{
			"event_id":         fmt.Sprintf("flt-startup-%02d", i),
			"kind":             "startup",
			"occurred_at_ms":   baseTS + int64(i*1000),
			"contract_version": 1,
			"scene":            "startup",
			"payload": map[string]any{
				"total_duration_ms": 620.0 + float64(i*10),
				"native_init_ms":    120.0,
				"runtime_init_ms":   280.0,
				"first_frame_ms":    220.0 + float64(i*10),
				"cold_start":        true,
				"start_anchor":      "process_start",
				"end_anchor":        "first_content_frame",
				"result":            "success",
			},
		})
		events = append(events, map[string]any{
			"event_id":         fmt.Sprintf("flt-fluency-%02d", i),
			"kind":             "fluency_window",
			"occurred_at_ms":   baseTS + int64(i*1000) + 100,
			"contract_version": 1,
			"scene":            "flutter_feed",
			"payload": map[string]any{
				"algorithm":               "flutter_frame_timings",
				"window_duration_ms":      30000,
				"frame_count":             600,
				"jank_frame_count":        12,
				"severe_jank_frame_count": 2,
				"ui_jank_frame_count":     9,
				"raster_jank_frame_count": 4,
				"refresh_rate_hz":         120,
				"frame_duration_buckets":  []int64{588, 10, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
			},
		})
	}
	// Add a Zero-Frame Flutter window to verify Zero-Lie exclusion from valid fluency denominator.
	events = append(events, map[string]any{
		"event_id":         "flt-fluency-zero",
		"kind":             "fluency_window",
		"occurred_at_ms":   baseTS + 50000,
		"contract_version": 1,
		"scene":            "flutter_feed",
		"payload": map[string]any{
			"algorithm":          "flutter_frame_timings",
			"window_duration_ms": 30000,
			"frame_count":        0,
			"jank_frame_count":   0,
		},
	})
	// Add dart:io network_summary + network_transport (null DNS/TCP/TLS + W3C traceparent).
	events = append(events,
		map[string]any{
			"event_id":         "flt-netsum-01",
			"kind":             "network_summary",
			"occurred_at_ms":   baseTS + 60000,
			"contract_version": 1,
			"scene":            "flutter_feed",
			"payload": map[string]any{
				"window_duration_ms": 30000,
				"call_count":         20,
				"failure_counts":     map[string]any{"http": 1, "timeout": 1},
				"duration_buckets":   []int64{0, 0, 0, 5, 10, 5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
				"duration_sum_ms":    4100.0,
			},
		},
		map[string]any{
			"event_id":         "flt-nettx-01",
			"kind":             "network_transport",
			"occurred_at_ms":   baseTS + 60100,
			"contract_version": 1,
			"scene":            "flutter_feed",
			"payload": map[string]any{
				"operation":   "/v1/feed/items",
				"method":      "GET",
				"status_code": 200,
				"result":      "success",
				"ttfb_ms":     84.5,
				"body_ms":     19.2,
				"total_ms":    103.7,
				"trace_id":    "4bf92f3577b34da6a3ce929d0e0e4736",
				"span_id":     "00f067aa0ba902b7",
			},
		},
		map[string]any{
			"event_id":         "flt-crash-01",
			"kind":             "crash",
			"occurred_at_ms":   baseTS + 70000,
			"contract_version": 1,
			"scene":            "flutter_checkout",
			"payload": map[string]any{
				"fingerprint":    "flutter-StateError-0xfc4f8",
				"title":          "Bad state: Cart empty during checkout",
				"fatal":          true,
				"exception_type": "StateError",
				"thread_name":    "1.ui",
				"frames": []map[string]any{
					{
						"module":   "libapp.so",
						"symbol":   "0xfc4f8",
						"address":  "0xfc4f8",
						"build_id": "8a9b0c1d2e3f4a5b6c7d8e9f0a1b2c3d",
						"in_app":   true,
					},
				},
			},
		},
		map[string]any{
			"event_id":         "flt-cpu-01",
			"kind":             "cpu_profile",
			"occurred_at_ms":   baseTS + 80000,
			"contract_version": 1,
			"scene":            "flutter_feed",
			"payload": map[string]any{
				"runtime":            "dart",
				"thread_name":        "1.ui",
				"sample_interval_ms": 10,
				"duration_ms":        5000,
				"total_samples":      50,
				"stacks": []map[string]any{
					{"frames": []string{"0xfc4f8"}, "samples": 50},
				},
			},
		},
		map[string]any{
			"event_id":         "flt-heap-01",
			"kind":             "heap_snapshot",
			"occurred_at_ms":   baseTS + 81000,
			"contract_version": 1,
			"scene":            "flutter_feed",
			"payload": map[string]any{
				"trigger_reason":      "high_watermark",
				"memory_kind":         "dart_heap_kib",
				"total_allocated_kib": 48000.0,
				"total_retained_kib":  32000.0,
				"dominators": []map[string]any{
					{"class_name": "_ImageCacheEntry", "instance_count": 120, "retained_kib": 18400.0},
				},
			},
		},
	)

	batch := map[string]any{
		"schema_version": 1,
		"sent_at_ms":     baseTS + 90000,
		"resource": map[string]any{
			"app_id":       "dev.caliper.flutter",
			"platform":     "android",
			"env":          "prod",
			"app_version":  "2.0.0",
			"build_number": "200",
			"adapter":      "flutter",
			"sdk_name":     "caliper-flutter",
			"sdk_version":  "1.11.0",
			"install_hash": "abcdef0123456789abcdef0123456789",
			"device_model": "Pixel 9",
			"os_version":   "15",
		},
		"events": events,
	}
	rawBatch, _ := json.Marshal(batch)
	resp, err := http.Post(ts.URL+"/v1/ingest", "application/json", bytes.NewReader(rawBatch))
	if err != nil {
		t.Fatalf("POST /v1/ingest: %v", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusAccepted {
		t.Fatalf("expected 202 Accepted, got %d", resp.StatusCode)
	}
	var ingRes struct {
		Accepted int `json:"accepted"`
		Rejected int `json:"rejected"`
	}
	_ = json.NewDecoder(resp.Body).Decode(&ingRes)
	if ingRes.Rejected != 0 || ingRes.Accepted != len(events) {
		t.Fatalf("expected accepted=%d rejected=0, got %+v", len(events), ingRes)
	}

	// 2. Upload a flutter_dwarf symbol artifact and verify automatic symbolication on issue detail.
	symJSON := []byte(`[{"address":"0xfc4f0","size":64,"symbol":"CheckoutController.submitOrder","file":"package:shop/checkout.dart","line":142}]`)
	sum := sha256.Sum256(symJSON)
	symURL := fmt.Sprintf("%s/v1/symbols/upload?app_id=dev.caliper.flutter&platform=android&env=prod&app_version=2.0.0&build_number=200&kind=flutter_dwarf&sha256=%s",
		ts.URL, hex.EncodeToString(sum[:]))
	symResp, err := http.Post(symURL, "application/octet-stream", bytes.NewReader(symJSON))
	if err != nil {
		t.Fatalf("upload flutter_dwarf: %v", err)
	}
	symResp.Body.Close()
	if symResp.StatusCode != http.StatusCreated {
		t.Fatalf("expected 201 Created for flutter_dwarf symbol upload, got %d", symResp.StatusCode)
	}

	// 3. Query overview scoped strictly to adapter=flutter.
	ovResp, err := http.Get(ts.URL + "/v1/analytics/overview?app_id=dev.caliper.flutter&platform=android&env=prod&adapter=flutter")
	if err != nil {
		t.Fatalf("GET overview: %v", err)
	}
	defer ovResp.Body.Close()
	var ov struct {
		Startup struct {
			SuccessCount int64 `json:"success_count"`
		} `json:"startup"`
		Fluency []struct {
			Scene             string   `json:"scene"`
			Algorithm         string   `json:"algorithm"`
			ValidWindows      int64    `json:"valid_windows"`
			ZeroFrameWindows  int64    `json:"zero_frame_windows"`
			JankRatePct       *float64 `json:"jank_rate_pct"`
			UIJankRatePct     *float64 `json:"ui_jank_rate_pct"`
			RasterJankRatePct *float64 `json:"raster_jank_rate_pct"`
		} `json:"fluency"`
		Network struct {
			TotalCalls int64 `json:"total_calls"`
		} `json:"network"`
	}
	if err := json.NewDecoder(ovResp.Body).Decode(&ov); err != nil {
		t.Fatalf("decode overview: %v", err)
	}
	if ov.Startup.SuccessCount != 12 {
		t.Fatalf("expected 12 flutter startups, got %d", ov.Startup.SuccessCount)
	}
	if len(ov.Fluency) != 1 || ov.Fluency[0].Algorithm != "flutter_frame_timings" || ov.Fluency[0].ValidWindows != 12 || ov.Fluency[0].ZeroFrameWindows != 1 {
		t.Fatalf("unexpected flutter fluency report: %+v", ov.Fluency)
	}
	if ov.Fluency[0].UIJankRatePct == nil || *ov.Fluency[0].UIJankRatePct != 1.5 || ov.Fluency[0].RasterJankRatePct == nil || *ov.Fluency[0].RasterJankRatePct < 0.66 || *ov.Fluency[0].RasterJankRatePct > 0.67 {
		t.Fatalf("expected UI=1.50%% and Raster=0.67%% breakdown, got ui=%v raster=%v", ov.Fluency[0].UIJankRatePct, ov.Fluency[0].RasterJankRatePct)
	}
	if ov.Network.TotalCalls != 20 {
		t.Fatalf("expected 20 dart:io API calls, got %d", ov.Network.TotalCalls)
	}

	// 4. Verify adapter breakdown surfaces the "flutter" slice cleanly.
	bdResp, err := http.Get(ts.URL + "/v1/analytics/breakdown?app_id=dev.caliper.flutter&platform=android&env=prod&dimension=adapter")
	if err != nil {
		t.Fatalf("GET breakdown: %v", err)
	}
	defer bdResp.Body.Close()
	var bd struct {
		Slices []struct {
			Key            string `json:"key"`
			StartupSamples int64  `json:"startup_samples"`
		} `json:"slices"`
	}
	if err := json.NewDecoder(bdResp.Body).Decode(&bd); err != nil {
		t.Fatalf("decode breakdown: %v", err)
	}
	foundFlutter := false
	for _, s := range bd.Slices {
		if s.Key == "flutter" && s.StartupSamples == 12 {
			foundFlutter = true
		}
	}
	if !foundFlutter {
		t.Fatalf("expected flutter slice with 12 startups in adapter breakdown, got %+v", bd.Slices)
	}

	// 5. Inspect crash issue detail -> must be auto-symbolicated via flutter_dwarf!
	issResp, err := http.Get(ts.URL + "/v1/stability/issues/flutter-StateError-0xfc4f8?app_id=dev.caliper.flutter&platform=android&env=prod")
	if err != nil {
		t.Fatalf("GET issue detail: %v", err)
	}
	defer issResp.Body.Close()
	var iss struct {
		SymbolStatus string `json:"symbol_status"`
		Frames       []struct {
			Symbol string `json:"symbol"`
			File   string `json:"file"`
			Line   int    `json:"line"`
		} `json:"sample_frames"`
	}
	if err := json.NewDecoder(issResp.Body).Decode(&iss); err != nil {
		t.Fatalf("decode issue detail: %v", err)
	}
	if iss.SymbolStatus != "symbolicated" || len(iss.Frames) == 0 || iss.Frames[0].Symbol != "CheckoutController.submitOrder" || iss.Frames[0].Line != 142 {
		t.Fatalf("expected flutter_dwarf auto-symbolication, got %+v", iss)
	}
}
