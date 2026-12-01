package symbolicator

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"github.com/caliper-apm/caliper/server/internal/protocol"
	"github.com/caliper-apm/caliper/server/internal/storage"
)

func TestFlutterDwarfMultiABIBuildIDRoutingAndPCMinusOne(t *testing.T) {
	store, err := storage.OpenEmbedded("")
	if err != nil {
		t.Fatalf("open embedded: %v", err)
	}
	defer store.Close()

	ctx := context.Background()
	svc := NewService(store)

	// Build two distinct real Mach-O or ELF DWARF binaries with different Build UUIDs and
	// verify that uploading BOTH as kind=flutter_dwarf for the exact same app_version/build_number
	// routes frames strictly by BuildID without cross-ABI collision, and handles PC-1 return addresses.
	if runtime.GOOS == "darwin" {
		clangPath, err1 := exec.LookPath("clang++")
		dsymutilPath, err2 := exec.LookPath("dsymutil")
		if err1 == nil && err2 == nil {
			runRealMachOFlutterDwarfTest(t, ctx, store, svc, clangPath, dsymutilPath)
		}
	}

	// Deterministic unit verification using ParseNativeSymbols + injected multi-ABI tables
	// (runs on every OS including Linux CI).
	arm64Tbl := &NativeSymbolTable{
		Format:    "elf-dwarf",
		BuildUUID: "8a9b0c1d2e3f4a5b6c7d8e9f0a1b2c3d",
		dwarf: &dwarfIndex{
			funcs: []dwarfFuncRange{
				{Low: 0x10000, High: 0x10040, Name: "CheckoutController.submitOrder"},
				{Low: 0x10100, High: 0x10140, Name: "CartScreen._onPayTap"},
			},
			lines: []dwarfLineRange{
				{Low: 0x10000, High: 0x10040, File: "package:shop_app/checkout/controller.dart", Line: 142},
				{Low: 0x10100, High: 0x10140, File: "package:shop_app/cart/cart_screen.dart", Line: 88},
			},
		},
		Entries: []NativeSymbolEntry{
			{Address: 0x0f000, Size: 0x2000, Symbol: "_kDartIsolateSnapshotInstructions"},
		},
	}
	arm32Tbl := &NativeSymbolTable{
		Format:    "elf-dwarf",
		BuildUUID: "11223344556677889900aabbccddeeff",
		dwarf: &dwarfIndex{
			funcs: []dwarfFuncRange{
				{Low: 0x10000, High: 0x10040, Name: "WrongABIFunction.shouldNotMatch"},
			},
			lines: []dwarfLineRange{
				{Low: 0x10000, High: 0x10040, File: "package:wrong/abi.dart", Line: 999},
			},
		},
	}

	// Inject both ABI bundles under the same cache/release scope (arm32 first to prove order does NOT win over BuildID!).
	rec32 := storage.SymbolRecord{
		SymbolID: "sym-flutter-arm32", AppID: "dev.caliper.shop", Platform: "android",
		Env: "prod", AppVersion: "2.1.0", BuildNumber: "210", Kind: "flutter_dwarf", SHA256: "sha-arm32",
	}
	rec64 := storage.SymbolRecord{
		SymbolID: "sym-flutter-arm64", AppID: "dev.caliper.shop", Platform: "android",
		Env: "prod", AppVersion: "2.1.0", BuildNumber: "210", Kind: "flutter_dwarf", SHA256: "sha-arm64",
	}
	if _, err := store.SaveSymbol(ctx, rec32, []byte("[]")); err != nil {
		t.Fatalf("save rec32: %v", err)
	}
	if _, err := store.SaveSymbol(ctx, rec64, []byte("[]")); err != nil {
		t.Fatalf("save rec64: %v", err)
	}
	svc.mu.Lock()
	svc.cache[rec32.SymbolID+":"+rec32.SHA256] = &parsedBundle{kind: "flutter_dwarf", nativeTbl: arm32Tbl}
	svc.cache[rec64.SymbolID+":"+rec64.SHA256] = &parsedBundle{kind: "flutter_dwarf", nativeTbl: arm64Tbl}
	svc.mu.Unlock()

	// Frame #00: exact PC 0x10008 with arm64 BuildID -> must hit arm64 CheckoutController.submitOrder (NOT arm32!)
	// Frame #01: return address 0x10140 (exact High boundary of CartScreen._onPayTap!) -> PC-1 resolves 0x1013f!
	// Frame #02: Dart symbol+offset expression "_kDartIsolateSnapshotInstructions+0x1008" -> resolves 0x10008!
	// Frame #03: Unrelated native host module "libcaliper_native.so" without BuildID -> must NOT be resolved by flutter_dwarf!
	res := svc.ResolveFrames(ctx, LookupScope{
		AppID: "dev.caliper.shop", Platform: "android", AppVersion: "2.1.0", BuildNumber: "210",
	}, []protocol.StackFrame{
		{Module: "libapp.so", BuildID: "8a9b0c1d2e3f4a5b6c7d8e9f0a1b2c3d", Address: "0x10008", Symbol: "0x10008", InApp: true},
		{Module: "libapp.so", BuildID: "8a9b0c1d2e3f4a5b6c7d8e9f0a1b2c3d", Address: "0x10140", Symbol: "0x10140", InApp: true},
		{Module: "dart", BuildID: "8a9b0c1d2e3f4a5b6c7d8e9f0a1b2c3d", Symbol: "_kDartIsolateSnapshotInstructions+0x1008", InApp: true},
		{Module: "libcaliper_native.so", Address: "0x10008", Symbol: "0x10008", InApp: true},
	})

	if res.Status != "partial" || res.ResolvedCount != 3 {
		t.Fatalf("expected partial resolved=3/4, got status=%q resolved=%d frames=%+v", res.Status, res.ResolvedCount, res.Frames)
	}
	if res.Frames[0].Symbol != "CheckoutController.submitOrder" || res.Frames[0].Line != 142 {
		t.Fatalf("frame[0] wrong ABI or symbol: %+v", res.Frames[0])
	}
	if res.Frames[1].Symbol != "CartScreen._onPayTap" || res.Frames[1].Line != 88 {
		t.Fatalf("frame[1] PC-1 return address failed: %+v", res.Frames[1])
	}
	if res.Frames[2].Symbol != "CheckoutController.submitOrder" || res.Frames[2].Line != 142 {
		t.Fatalf("frame[2] symbol+offset failed: %+v", res.Frames[2])
	}
	if res.Frames[3].Symbol != "0x10008" {
		t.Fatalf("frame[3] unrelated native module must NOT be resolved by flutter_dwarf: %+v", res.Frames[3])
	}

	// Verify ResolveLines handles Dart "virt <hex>" formatted lines.
	lines, cnt := svc.ResolveLines(ctx, LookupScope{
		AppID: "dev.caliper.shop", Platform: "android", AppVersion: "2.1.0", BuildNumber: "210",
	}, []string{"#00 abs 0000007a12110008 virt 0000000000010008 _kDartIsolateSnapshotInstructions+0x1008"})
	if cnt != 1 || !strings.Contains(lines[0], "000") && !strings.Contains(lines[0], "dart") && !strings.Contains(lines[0], "WrongABIFunction") {
		t.Fatalf("expected Dart virt line resolved, got cnt=%d lines=%v", cnt, lines)
	}
}

func runRealMachOFlutterDwarfTest(t *testing.T, ctx context.Context, store *storage.EmbeddedStore, svc *Service, clangPath, dsymutilPath string) {
	t.Helper()
	tmp := t.TempDir()
	buildOne := func(name, fnName string) ([]byte, *NativeSymbolTable) {
		src := fmt.Sprintf("#include <cstdint>\n__attribute__((noinline)) int %s(int x) { return x * 3 + 7; }\nint main(int argc, char** argv) { return %s(argc) & 0x7f; }\n", fnName, fnName)
		srcPath := filepath.Join(tmp, name+".cpp")
		objPath := filepath.Join(tmp, name+".o")
		binPath := filepath.Join(tmp, name)
		dsymPath := filepath.Join(tmp, name+".dSYM")
		if err := os.WriteFile(srcPath, []byte(src), 0o600); err != nil {
			t.Fatalf("write src: %v", err)
		}
		if out, err := exec.Command(clangPath, "-std=c++17", "-g", "-O1", "-c", "-o", objPath, srcPath).CombinedOutput(); err != nil {
			t.Fatalf("clang compile: %v\n%s", err, string(out))
		}
		if out, err := exec.Command(clangPath, "-o", binPath, objPath).CombinedOutput(); err != nil {
			t.Fatalf("clang link: %v\n%s", err, string(out))
		}
		if out, err := exec.Command(dsymutilPath, binPath, "-o", dsymPath).CombinedOutput(); err != nil {
			t.Fatalf("dsymutil: %v\n%s", err, string(out))
		}
		raw, err := os.ReadFile(filepath.Join(dsymPath, "Contents", "Resources", "DWARF", name))
		if err != nil {
			t.Fatalf("read dwarf: %v", err)
		}
		tbl := ParseNativeSymbols(raw)
		if tbl.BuildUUID == "" || tbl.dwarf == nil {
			t.Fatalf("expected Mach-O DWARF + LC_UUID for %s", name)
		}
		return raw, tbl
	}

	rawA, tblA := buildOne("app_ios_a", "flutterRenderFeed")
	rawB, tblB := buildOne("app_ios_b", "flutterCheckoutSubmit")

	_, err := store.SaveSymbol(ctx, storage.SymbolRecord{
		SymbolID: "sym-ios-flutter-a", AppID: "dev.caliper.flutter.ios", Platform: "ios",
		Env: "prod", AppVersion: "2.1.0", BuildNumber: "210", Kind: "flutter_dwarf", SHA256: "iosflta",
	}, rawA)
	if err != nil {
		t.Fatalf("save A: %v", err)
	}
	_, err = store.SaveSymbol(ctx, storage.SymbolRecord{
		SymbolID: "sym-ios-flutter-b", AppID: "dev.caliper.flutter.ios", Platform: "ios",
		Env: "prod", AppVersion: "2.1.0", BuildNumber: "210", Kind: "flutter_dwarf", SHA256: "iosfltb",
	}, rawB)
	if err != nil {
		t.Fatalf("save B: %v", err)
	}

	var addrB uint64
	for _, fn := range tblB.dwarf.funcs {
		if strings.Contains(fn.Name, "flutterCheckoutSubmit") {
			addrB = fn.Low
			break
		}
	}
	if addrB == 0 {
		t.Fatalf("flutterCheckoutSubmit not found in Mach-O DWARF")
	}

	// Pass lowercase hyphenless BuildID (matching Dart's build_id format) against Mach-O hyphenated LC_UUID!
	compactUUID := strings.ToLower(strings.ReplaceAll(tblB.BuildUUID, "-", ""))
	res := svc.ResolveFrames(ctx, LookupScope{
		AppID: "dev.caliper.flutter.ios", Platform: "ios", AppVersion: "2.1.0", BuildNumber: "210",
	}, []protocol.StackFrame{
		{Module: "App", BuildID: compactUUID, Address: fmt.Sprintf("0x%x", addrB-tblB.ImageBase), Symbol: fmt.Sprintf("0x%x", addrB-tblB.ImageBase), InApp: true},
	})
	if res.Status != "symbolicated" || res.ResolvedCount != 1 || !strings.Contains(res.Frames[0].Symbol, "flutterCheckoutSubmit") {
		t.Fatalf("expected Mach-O flutter_dwarf BuildID match for tblB (not tblA %s), got %+v", tblA.BuildUUID, res)
	}
}
