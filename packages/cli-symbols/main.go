package main

import (
	"archive/zip"
	"bytes"
	"compress/gzip"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"io/fs"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

type uploadConfig struct {
	ServerURL          string
	AppID              string
	Platform           string
	Env                string
	Version            string
	Build              string
	GitSHA             string
	Kind               string
	Adapter            string
	FilePath           string
	BinaryFile         string
	BinarySizeBytes    int64
	BinaryArtifactKind string
	APIKey             string
}

type uploadedArtifact struct {
	SourcePath string
	SymbolID   string
	SHA256     string
	RawBytes   int
	GzipBytes  int
	Receipt    string
}

func main() {
	if len(os.Args) < 2 || os.Args[1] != "upload" {
		fmt.Fprintln(os.Stderr, "Usage: caliper-symbols upload --server URL --app-id ID --platform android|ios --version VER --build BUILD --kind r8_mapping|dsym|hermes_sourcemap|breakpad|native_elf|flutter_dwarf --file PATH [--adapter native|react-native|flutter] [--binary-file PATH] [--binary-size-bytes N --binary-artifact-kind apk|aab|ipa|xcarchive|bundle] [--git-sha SHA] [--env prod] [--api-key KEY]")
		os.Exit(2)
	}

	fsFlag := flag.NewFlagSet("upload", flag.ExitOnError)
	cfg := uploadConfig{}
	fsFlag.StringVar(&cfg.ServerURL, "server", "http://127.0.0.1:8080", "Caliper server base URL")
	fsFlag.StringVar(&cfg.AppID, "app-id", "", "Application identifier")
	fsFlag.StringVar(&cfg.Platform, "platform", "", "android or ios")
	fsFlag.StringVar(&cfg.Env, "env", "prod", "Environment (prod|staging|dev)")
	fsFlag.StringVar(&cfg.Version, "version", "", "App version")
	fsFlag.StringVar(&cfg.Build, "build", "", "Build number")
	fsFlag.StringVar(&cfg.GitSHA, "git-sha", "", "Git commit SHA")
	fsFlag.StringVar(&cfg.Kind, "kind", "", "Symbol kind: r8_mapping|dsym|hermes_sourcemap|breakpad|native_elf|flutter_dwarf")
	fsFlag.StringVar(&cfg.Adapter, "adapter", "", "Optional release adapter: native|react-native|flutter (auto-defaults to flutter for flutter_dwarf)")
	fsFlag.StringVar(&cfg.FilePath, "file", "", "Path to symbol file, .dSYM bundle directory, or Flutter --split-debug-info directory")
	fsFlag.StringVar(&cfg.BinaryFile, "binary-file", "", "Optional path to release artifact (.apk/.aab/.ipa) to record exact byte size")
	fsFlag.Int64Var(&cfg.BinarySizeBytes, "binary-size-bytes", 0, "Optional explicit release artifact size in bytes")
	fsFlag.StringVar(&cfg.BinaryArtifactKind, "binary-artifact-kind", "", "Optional release artifact kind: apk|aab|ipa|xcarchive|bundle")
	fsFlag.StringVar(&cfg.APIKey, "api-key", "", "Optional X-Caliper-Key")
	_ = fsFlag.Parse(os.Args[2:])

	if cfg.AppID == "" || (cfg.Platform != "android" && cfg.Platform != "ios") || cfg.Version == "" || cfg.Build == "" || cfg.Kind == "" || cfg.FilePath == "" {
		fmt.Fprintln(os.Stderr, "error: --app-id, --platform, --version, --build, --kind, and --file are required")
		os.Exit(2)
	}

	results, err := executeUpload(cfg, &http.Client{Timeout: 30 * time.Second})
	if err != nil {
		fmt.Fprintf(os.Stderr, "%v\n", err)
		os.Exit(1)
	}

	for _, r := range results {
		fmt.Printf("Uploaded symbol successfully (%s):\n  symbol_id: %s\n  sha256:    %s\n  raw_bytes: %d (gzip %d)\n  receipt:   %s\n",
			filepath.Base(r.SourcePath), r.SymbolID, r.SHA256, r.RawBytes, r.GzipBytes, r.Receipt)
	}
}

func executeUpload(cfg uploadConfig, client *http.Client) ([]uploadedArtifact, error) {
	if client == nil {
		client = &http.Client{Timeout: 30 * time.Second}
	}
	artifacts, err := collectSymbolArtifacts(cfg.Kind, cfg.FilePath)
	if err != nil {
		return nil, err
	}
	if len(artifacts) == 0 {
		return nil, fmt.Errorf("no symbol artifacts found at %s", cfg.FilePath)
	}

	base := strings.TrimRight(cfg.ServerURL, "/")
	resolvedBinSize := cfg.BinarySizeBytes
	resolvedBinKind := strings.ToLower(strings.TrimSpace(cfg.BinaryArtifactKind))
	if cfg.BinaryFile != "" {
		info, statErr := os.Stat(cfg.BinaryFile)
		if statErr != nil {
			return nil, fmt.Errorf("stat binary file: %w", statErr)
		}
		if !info.IsDir() && resolvedBinSize <= 0 {
			resolvedBinSize = info.Size()
		}
		if resolvedBinKind == "" {
			ext := strings.TrimPrefix(strings.ToLower(filepath.Ext(cfg.BinaryFile)), ".")
			switch ext {
			case "apk", "aab", "ipa", "xcarchive":
				resolvedBinKind = ext
			}
		}
	}

	firstSum := sha256.Sum256(artifacts[0].Data)
	firstDigest := hex.EncodeToString(firstSum[:])
	firstSymbolID := fmt.Sprintf("sym-%s-%s-%s-%s", cfg.Platform, cfg.Version, cfg.Build, firstDigest[:8])

	adapter := strings.TrimSpace(cfg.Adapter)
	if adapter == "" && cfg.Kind == "flutter_dwarf" {
		adapter = "flutter"
	}

	// 1. Register release metadata atomically with exact build identity (and optional binary size).
	relMap := map[string]any{
		"app_id":       cfg.AppID,
		"platform":     cfg.Platform,
		"env":          cfg.Env,
		"app_version":  cfg.Version,
		"build_number": cfg.Build,
		"git_sha":      cfg.GitSHA,
		"symbol_id":    firstSymbolID,
	}
	if adapter != "" {
		relMap["adapter"] = adapter
	}
	if resolvedBinSize > 0 {
		relMap["binary_size_bytes"] = resolvedBinSize
	}
	if resolvedBinKind != "" {
		relMap["binary_artifact_kind"] = resolvedBinKind
	}
	relPayload, _ := json.Marshal(relMap)
	reqRel, err := http.NewRequest(http.MethodPost, base+"/v1/releases/register", bytes.NewReader(relPayload))
	if err != nil {
		return nil, fmt.Errorf("build release request: %w", err)
	}
	reqRel.Header.Set("Content-Type", "application/json")
	if cfg.APIKey != "" {
		reqRel.Header.Set("X-Caliper-Key", cfg.APIKey)
	}
	respRel, err := client.Do(reqRel)
	if err != nil {
		return nil, fmt.Errorf("register release: %w", err)
	}
	relBody, _ := io.ReadAll(respRel.Body)
	respRel.Body.Close()
	if respRel.StatusCode < 200 || respRel.StatusCode >= 300 {
		return nil, fmt.Errorf("register release failed (HTTP %d): %s", respRel.StatusCode, string(relBody))
	}

	// 2. Upload each gzip-compressed symbol artifact with SHA-256 verification.
	results := make([]uploadedArtifact, 0, len(artifacts))
	for _, art := range artifacts {
		if len(art.Data) == 0 {
			return nil, fmt.Errorf("symbol file %s is empty", art.Path)
		}
		sum := sha256.Sum256(art.Data)
		digest := hex.EncodeToString(sum[:])
		symbolID := fmt.Sprintf("sym-%s-%s-%s-%s", cfg.Platform, cfg.Version, cfg.Build, digest[:8])

		var gzBuf bytes.Buffer
		gz := gzip.NewWriter(&gzBuf)
		if _, err := gz.Write(art.Data); err != nil {
			return nil, fmt.Errorf("gzip symbol %s: %w", art.Path, err)
		}
		if err := gz.Close(); err != nil {
			return nil, fmt.Errorf("close gzip %s: %w", art.Path, err)
		}
		gzipLen := gzBuf.Len()

		params := url.Values{
			"app_id":       {cfg.AppID},
			"platform":     {cfg.Platform},
			"env":          {cfg.Env},
			"app_version":  {cfg.Version},
			"build_number": {cfg.Build},
			"kind":         {cfg.Kind},
			"sha256":       {digest},
			"symbol_id":    {symbolID},
		}
		if cfg.GitSHA != "" {
			params.Set("git_sha", cfg.GitSHA)
		}
		reqSym, err := http.NewRequest(http.MethodPost, base+"/v1/symbols/upload?"+params.Encode(), &gzBuf)
		if err != nil {
			return nil, fmt.Errorf("build upload request: %w", err)
		}
		reqSym.Header.Set("Content-Type", "application/octet-stream")
		reqSym.Header.Set("Content-Encoding", "gzip")
		if cfg.APIKey != "" {
			reqSym.Header.Set("X-Caliper-Key", cfg.APIKey)
		}
		respSym, err := client.Do(reqSym)
		if err != nil {
			return nil, fmt.Errorf("upload symbol %s: %w", art.Path, err)
		}
		symBody, _ := io.ReadAll(respSym.Body)
		respSym.Body.Close()
		if respSym.StatusCode != http.StatusCreated {
			return nil, fmt.Errorf("upload symbol %s failed (HTTP %d): %s", art.Path, respSym.StatusCode, string(symBody))
		}
		results = append(results, uploadedArtifact{
			SourcePath: art.Path,
			SymbolID:   symbolID,
			SHA256:     digest,
			RawBytes:   len(art.Data),
			GzipBytes:  gzipLen,
			Receipt:    strings.TrimSpace(string(symBody)),
		})
	}
	return results, nil
}

type rawSymbolArtifact struct {
	Path string
	Data []byte
}

// collectSymbolArtifacts loads a single file, auto-zips a .dSYM bundle directory, or scans
// a Flutter --split-debug-info directory for all ABI *.symbols / *.dwarf binaries.
func collectSymbolArtifacts(kind, path string) ([]rawSymbolArtifact, error) {
	info, err := os.Stat(path)
	if err != nil {
		return nil, fmt.Errorf("read symbol file: %w", err)
	}
	if !info.IsDir() {
		data, err := os.ReadFile(path)
		if err != nil {
			return nil, fmt.Errorf("read symbol file: %w", err)
		}
		return []rawSymbolArtifact{{Path: path, Data: data}}, nil
	}
	if kind == "flutter_dwarf" {
		var files []string
		err := filepath.WalkDir(path, func(p string, d fs.DirEntry, walkErr error) error {
			if walkErr != nil || d.IsDir() {
				return walkErr
			}
			lower := strings.ToLower(d.Name())
			if strings.HasSuffix(lower, ".symbols") || strings.HasSuffix(lower, ".dwarf") {
				files = append(files, p)
			}
			return nil
		})
		if err != nil {
			return nil, fmt.Errorf("scan flutter symbols directory: %w", err)
		}
		sort.Strings(files)
		if len(files) == 0 {
			return nil, fmt.Errorf("no *.symbols or *.dwarf files found inside %s", path)
		}
		out := make([]rawSymbolArtifact, 0, len(files))
		for _, f := range files {
			data, err := os.ReadFile(f)
			if err != nil {
				return nil, fmt.Errorf("read %s: %w", f, err)
			}
			out = append(out, rawSymbolArtifact{Path: f, Data: data})
		}
		return out, nil
	}
	zipped, err := zipDirectoryArtifact(path)
	if err != nil {
		return nil, fmt.Errorf("zip directory artifact: %w", err)
	}
	return []rawSymbolArtifact{{Path: path, Data: zipped}}, nil
}

func zipDirectoryArtifact(path string) ([]byte, error) {
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	rootName := filepath.Base(filepath.Clean(path))
	err := filepath.WalkDir(path, func(p string, d fs.DirEntry, walkErr error) error {
		if walkErr != nil || d.IsDir() {
			return walkErr
		}
		rel, err := filepath.Rel(path, p)
		if err != nil {
			return err
		}
		data, err := os.ReadFile(p)
		if err != nil {
			return err
		}
		w, err := zw.Create(filepath.ToSlash(filepath.Join(rootName, rel)))
		if err != nil {
			return err
		}
		_, err = w.Write(data)
		return err
	})
	if err != nil {
		return nil, err
	}
	if err := zw.Close(); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}
