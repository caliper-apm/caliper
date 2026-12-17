package symbolicator

import (
	"context"
	"fmt"
	"strings"
	"sync"

	"github.com/caliper-apm/caliper/server/internal/protocol"
	"github.com/caliper-apm/caliper/server/internal/storage"
)

type parsedBundle struct {
	kind      string
	r8        *R8Mapping
	sourceMap *SourceMapV3
	nativeTbl *NativeSymbolTable
}

// LookupScope identifies which build's uploaded symbols should be consulted.
type LookupScope struct {
	AppID       string
	Platform    string
	AppVersion  string
	BuildNumber string
	SymbolID    string
}

// ResolveResult reports resolved stack frames alongside explicit symbolication coverage status.
type ResolveResult struct {
	Status          string                `json:"symbol_status"` // symbolicated | partial | missing_symbols | unresolved
	ResolvedCount   int                   `json:"resolved_count"`
	TotalFrames     int                   `json:"total_frames"`
	MatchedSymbolID []string              `json:"matched_symbol_ids,omitempty"`
	Frames          []protocol.StackFrame `json:"frames"`
}

// Service caches parsed build-bound symbol bundles and resolves R8, SourceMap v3, and Native frames.
type Service struct {
	meta  storage.MetaStore
	mu    sync.RWMutex
	cache map[string]*parsedBundle // key: symbol_id + ":" + sha256
}

// NewService creates a symbolication service backed by MetaStore.
func NewService(meta storage.MetaStore) *Service {
	return &Service{
		meta:  meta,
		cache: make(map[string]*parsedBundle),
	}
}

// ResolveFrames resolves stack frames against all matching uploaded symbols for scope.
func (s *Service) ResolveFrames(ctx context.Context, scope LookupScope, frames []protocol.StackFrame) ResolveResult {
	outFrames := make([]protocol.StackFrame, len(frames))
	copy(outFrames, frames)
	res := ResolveResult{
		Status:      "missing_symbols",
		TotalFrames: len(outFrames),
		Frames:      outFrames,
	}
	if len(outFrames) == 0 || s == nil || s.meta == nil {
		return res
	}

	bundles, matchedIDs := s.loadBundles(ctx, scope)
	if len(bundles) == 0 {
		return res
	}
	res.MatchedSymbolID = matchedIDs

	resolved := 0
	expanded := make([]protocol.StackFrame, 0, len(outFrames))
	for i := range outFrames {
		f := outFrames[i]
		frameResolved := false
		var extraFrames []protocol.StackFrame
		for _, b := range bundles {
			if f.AddressKind != "" && (b.kind == "r8_mapping" || b.kind == "hermes_sourcemap") {
				continue
			}
			switch b.kind {
			case "r8_mapping":
				if sym, file, ln, ok := b.r8.ResolveFrame(f.Symbol, f.Line); ok {
					f.Symbol = sym
					if file != "" {
						f.File = file
					}
					if ln > 0 {
						f.Line = ln
					}
					frameResolved = true
				}
			case "hermes_sourcemap":
				genLine, genCol, hasLoc := ParseJSFrameLocation(f.Symbol)
				if !hasLoc && f.Line > 0 {
					genLine, genCol, hasLoc = f.Line, 0, true
				}
				if hasLoc {
					if file, origLine, _, sym, ok := b.sourceMap.Lookup(genLine, genCol); ok {
						f.File = file
						f.Line = origLine
						if sym != "" {
							f.Symbol = sym
						}
						frameResolved = true
					}
				}
			case "dsym", "breakpad", "native_elf", "flutter_dwarf":
				if b.nativeTbl == nil {
					continue
				}
				if b.kind == "flutter_dwarf" {
					if !flutterBundleMatches(f.Module, f.BuildID, b.nativeTbl) {
						continue
					}
				} else {
					if b.kind == "dsym" && f.BuildID != "" && normalizeBuildID(b.nativeTbl.BuildUUID) == "" {
						continue
					}
					if !buildIDCompatible(f.BuildID, b.nativeTbl.BuildUUID) || !nativeModuleMatches(f.Module, b.nativeTbl.ModuleName) {
						continue
					}
				}
				addr := f.Address
				if addr == "" {
					trimmedSym := strings.TrimSpace(f.Symbol)
					if strings.HasPrefix(trimmedSym, "0x") || strings.Contains(trimmedSym, "+0x") {
						addr = trimmedSym
					}
				}
				if addr != "" {
					isReturnAddr := f.AddressKind == "return" || (f.AddressKind == "" && b.kind == "flutter_dwarf" && i > 0)
					if chain, ok := b.nativeTbl.ResolveAddressChainAdjusted(addr, isReturnAddr); ok && len(chain) > 0 {
						first := chain[0]
						if first.Symbol != "" {
							f.Symbol = first.Symbol
						}
						if first.File != "" {
							f.File = first.File
						}
						if first.Line > 0 {
							f.Line = first.Line
						}
						f.Inlined = first.Inlined
						for _, next := range chain[1:] {
							ef := f
							ef.Symbol = next.Symbol
							ef.File = next.File
							ef.Line = next.Line
							ef.Inlined = next.Inlined
							extraFrames = append(extraFrames, ef)
						}
						frameResolved = true
					}
				}
			}
			if frameResolved {
				break
			}
		}
		if frameResolved {
			resolved++
		}
		expanded = append(expanded, f)
		if len(extraFrames) > 0 {
			expanded = append(expanded, extraFrames...)
		}
	}

	res.Frames = expanded
	res.ResolvedCount = resolved
	switch {
	case resolved == len(outFrames):
		res.Status = "symbolicated"
	case resolved > 0:
		res.Status = "partial"
	default:
		res.Status = "unresolved"
	}
	return res
}

// ResolveLines resolves raw stack line strings (such as same-window fluency stall stacks).
func (s *Service) ResolveLines(ctx context.Context, scope LookupScope, lines []string) ([]string, int) {
	if len(lines) == 0 || s == nil || s.meta == nil {
		return lines, 0
	}
	bundles, _ := s.loadBundles(ctx, scope)
	if len(bundles) == 0 {
		return lines, 0
	}

	out := make([]string, len(lines))
	resolved := 0
	for i, raw := range lines {
		line := raw
		matched := false
		for _, b := range bundles {
			switch b.kind {
			case "r8_mapping":
				if next, ok := b.r8.ResolveLine(raw); ok {
					line = next
					matched = true
				}
			case "hermes_sourcemap":
				if gl, gc, ok := ParseJSFrameLocation(raw); ok {
					if file, ol, _, sym, found := b.sourceMap.Lookup(gl, gc); found {
						if sym != "" {
							line = fmt.Sprintf("%s (%s:%d)", sym, file, ol)
						} else {
							line = fmt.Sprintf("%s:%d", file, ol)
						}
						matched = true
					}
				}
			case "dsym", "breakpad", "native_elf", "flutter_dwarf":
				if b.nativeTbl == nil {
					continue
				}
				trimmed := extractLineAddress(raw)
				if entry, ok := b.nativeTbl.ResolveAddress(trimmed); ok {
					if entry.File != "" && entry.Line > 0 {
						line = fmt.Sprintf("%s (%s:%d)", entry.Symbol, entry.File, entry.Line)
					} else {
						line = entry.Symbol
					}
					matched = true
				}
			}
			if matched {
				break
			}
		}
		if matched {
			resolved++
		}
		out[i] = line
	}
	return out, resolved
}

func (s *Service) loadBundles(ctx context.Context, scope LookupScope) ([]*parsedBundle, []string) {
	var records []storage.SymbolRecord
	if scope.SymbolID != "" {
		rec, content, ok, err := s.meta.GetSymbolContent(ctx, scope.SymbolID)
		if err == nil && ok {
			if b := s.getOrParse(rec, content); b != nil {
				return []*parsedBundle{b}, []string{rec.SymbolID}
			}
		}
		return nil, nil
	}

	list, err := s.meta.ListSymbols(ctx, scope.AppID, scope.Platform, scope.AppVersion, scope.BuildNumber)
	if err != nil || len(list) == 0 {
		return nil, nil
	}
	records = list

	bundles := make([]*parsedBundle, 0, len(records))
	ids := make([]string, 0, len(records))
	for _, rec := range records {
		_, content, ok, err := s.meta.GetSymbolContent(ctx, rec.SymbolID)
		if err != nil || !ok {
			continue
		}
		if b := s.getOrParse(rec, content); b != nil {
			bundles = append(bundles, b)
			ids = append(ids, rec.SymbolID)
		}
	}
	return bundles, ids
}

func (s *Service) getOrParse(rec storage.SymbolRecord, content []byte) *parsedBundle {
	cacheKey := rec.SymbolID + ":" + rec.SHA256
	s.mu.RLock()
	cached := s.cache[cacheKey]
	s.mu.RUnlock()
	if cached != nil {
		return cached
	}

	b := &parsedBundle{kind: rec.Kind}
	switch rec.Kind {
	case "r8_mapping":
		b.r8 = ParseR8Mapping(content)
	case "hermes_sourcemap":
		sm, err := ParseSourceMapV3(content)
		if err != nil {
			return nil
		}
		b.sourceMap = sm
	case "dsym", "breakpad", "native_elf", "flutter_dwarf":
		b.nativeTbl = ParseNativeSymbols(content)
	default:
		return nil
	}

	s.mu.Lock()
	s.cache[cacheKey] = b
	s.mu.Unlock()
	return b
}

func normalizeBuildID(raw string) string {
	s := strings.ToLower(strings.TrimSpace(raw))
	s = strings.TrimPrefix(s, "0x")
	s = strings.ReplaceAll(s, "-", "")
	return s
}

func buildIDCompatible(frameBuildID, bundleBuildUUID string) bool {
	fb := normalizeBuildID(frameBuildID)
	bb := normalizeBuildID(bundleBuildUUID)
	if fb == "" || bb == "" {
		return true
	}
	return fb == bb
}

// flutterBundleMatches prevents cross-ABI collisions (e.g. arm64 vs armeabi-v7a vs x64)
// and prevents Flutter split-debug-info bundles from resolving unrelated native C/C++/Swift frames.
func flutterBundleMatches(frameModule, frameBuildID string, tbl *NativeSymbolTable) bool {
	if tbl == nil {
		return false
	}
	fb := normalizeBuildID(frameBuildID)
	bb := normalizeBuildID(tbl.BuildUUID)
	if fb != "" && bb != "" {
		return fb == bb
	}
	fm := strings.TrimSpace(frameModule)
	if fm == "" {
		return true
	}
	lower := strings.ToLower(fm)
	if lower == "dart" || lower == "flutter" || lower == "libapp.so" || lower == "app" || lower == "app.framework" || strings.HasSuffix(lower, ".symbols") {
		return true
	}
	return tbl.ModuleName != "" && strings.EqualFold(fm, tbl.ModuleName)
}

func extractLineAddress(raw string) string {
	trimmed := strings.TrimSpace(raw)
	if idx := strings.Index(trimmed, " virt "); idx >= 0 {
		rest := strings.TrimSpace(trimmed[idx+6:])
		if sp := strings.IndexByte(rest, ' '); sp > 0 {
			return "0x" + strings.TrimPrefix(rest[:sp], "0x")
		}
		if rest != "" {
			return "0x" + strings.TrimPrefix(rest, "0x")
		}
	}
	return trimmed
}

// nativeModuleMatches prevents app dSYM / ELF symbol bundles from mis-symbolicating
// OS system library frames (e.g. libdispatch.dylib, libart.so, [vdso]) that happen to
// share the same relative hex offset.
func nativeModuleMatches(frameModule, bundleModule string) bool {
	fm := strings.TrimSpace(frameModule)
	if fm == "" {
		return true
	}
	lower := strings.ToLower(fm)
	if strings.HasSuffix(lower, ".dylib") ||
		strings.HasPrefix(lower, "[") ||
		lower == "libc.so" || lower == "libm.so" || lower == "libdl.so" ||
		lower == "libart.so" || lower == "libsigchain.so" || lower == "libandroid_runtime.so" ||
		lower == "corefoundation" || lower == "uikitcore" || lower == "foundation" || lower == "dyld" {
		if bundleModule != "" && strings.EqualFold(fm, bundleModule) {
			return true
		}
		return false
	}
	if bundleModule != "" && !strings.EqualFold(fm, bundleModule) {
		return false
	}
	return true
}
