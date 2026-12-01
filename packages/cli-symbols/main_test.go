package main

import (
	"compress/gzip"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync"
	"testing"
)

func TestExecuteUploadFlutterDwarfDirectoryBatch(t *testing.T) {
	dir := t.TempDir()
	arm64Bytes := []byte("\x7fELF-mock-arm64-dart-dwarf-payload")
	armBytes := []byte("\x7fELF-mock-arm-dart-dwarf-payload")
	if err := os.WriteFile(filepath.Join(dir, "app.android-arm64.symbols"), arm64Bytes, 0o600); err != nil {
		t.Fatalf("write arm64 symbols: %v", err)
	}
	if err := os.WriteFile(filepath.Join(dir, "app.android-arm.symbols"), armBytes, 0o600); err != nil {
		t.Fatalf("write arm symbols: %v", err)
	}
	// Non-symbol files in the same directory must be ignored cleanly.
	if err := os.WriteFile(filepath.Join(dir, "README.txt"), []byte("ignore me"), 0o600); err != nil {
		t.Fatalf("write readme: %v", err)
	}

	var mu sync.Mutex
	var registeredAdapter string
	var uploadedKinds []string
	var uploadedSHA []string

	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/v1/releases/register":
			var body map[string]any
			if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
				http.Error(w, err.Error(), http.StatusBadRequest)
				return
			}
			mu.Lock()
			registeredAdapter, _ = body["adapter"].(string)
			mu.Unlock()
			w.WriteHeader(http.StatusOK)
			_, _ = w.Write([]byte(`{"status":"registered"}`))
		case "/v1/symbols/upload":
			gz, err := gzip.NewReader(r.Body)
			if err != nil {
				http.Error(w, err.Error(), http.StatusBadRequest)
				return
			}
			raw, err := io.ReadAll(gz)
			_ = gz.Close()
			if err != nil {
				http.Error(w, err.Error(), http.StatusBadRequest)
				return
			}
			sum := sha256.Sum256(raw)
			gotDigest := hex.EncodeToString(sum[:])
			if gotDigest != r.URL.Query().Get("sha256") {
				http.Error(w, "sha256 mismatch", http.StatusBadRequest)
				return
			}
			mu.Lock()
			uploadedKinds = append(uploadedKinds, r.URL.Query().Get("kind"))
			uploadedSHA = append(uploadedSHA, gotDigest)
			mu.Unlock()
			w.WriteHeader(http.StatusCreated)
			_, _ = w.Write([]byte(`{"status":"saved"}`))
		default:
			http.NotFound(w, r)
		}
	}))
	defer ts.Close()

	res, err := executeUpload(uploadConfig{
		ServerURL: ts.URL,
		AppID:     "dev.caliper.flutter",
		Platform:  "android",
		Env:       "prod",
		Version:   "2.0.0",
		Build:     "200",
		Kind:      "flutter_dwarf",
		FilePath:  dir,
	}, ts.Client())
	if err != nil {
		t.Fatalf("executeUpload failed: %v", err)
	}
	if len(res) != 2 {
		t.Fatalf("expected 2 uploaded ABI symbol files, got %d", len(res))
	}
	if registeredAdapter != "flutter" {
		t.Fatalf("expected auto-defaulted release adapter=flutter, got %q", registeredAdapter)
	}
	if len(uploadedKinds) != 2 || uploadedKinds[0] != "flutter_dwarf" || uploadedKinds[1] != "flutter_dwarf" {
		t.Fatalf("unexpected uploaded kinds: %v", uploadedKinds)
	}
	if len(uploadedSHA) != 2 || uploadedSHA[0] == uploadedSHA[1] {
		t.Fatalf("expected 2 distinct ABI digests, got %v", uploadedSHA)
	}
}
