package symbolicator

import (
	"context"
	"testing"

	"github.com/caliper-apm/caliper/server/internal/protocol"
	"github.com/caliper-apm/caliper/server/internal/storage"
)

func TestApplePCAndCallerOnAdjacentLines(t *testing.T) {
	store, err := storage.OpenEmbedded("")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	ctx := context.Background()
	svc := NewService(store)
	rec := storage.SymbolRecord{SymbolID: "gallery-debug", AppID: "dev.caliper.gallery", Platform: "ios", Env: "dev", AppVersion: "1.0", BuildNumber: "10", Kind: "dsym", SHA256: "gallery-sha"}
	if _, err = store.SaveSymbol(ctx, rec, []byte("[]")); err != nil {
		t.Fatal(err)
	}
	svc.cache[rec.SymbolID+":"+rec.SHA256] = &parsedBundle{kind: "dsym", nativeTbl: &NativeSymbolTable{
		ModuleName: "Gallery", BuildUUID: "AA-BB", dwarf: &dwarfIndex{
			funcs: []dwarfFuncRange{{Low: 0x5700, High: 0x5708, Name: "load"}},
			lines: []dwarfLineRange{{Low: 0x5700, High: 0x5704, File: "Gallery.swift", Line: 16}, {Low: 0x5704, High: 0x5708, File: "Gallery.swift", Line: 17}},
		},
	}}
	scope := LookupScope{AppID: rec.AppID, Platform: "ios", AppVersion: "1.0", BuildNumber: "10"}
	raw := protocol.StackFrame{Module: "Gallery", BuildID: "aabb", Address: "0x5704", AddressKind: "pc", Symbol: "raw"}
	caller, other, unrelated := raw, raw, raw
	caller.AddressKind = "return"
	other.BuildID = "bbcc"
	unrelated.Module = "Foundation"
	res := svc.ResolveFrames(ctx, scope, []protocol.StackFrame{raw, caller, other, unrelated})
	if res.ResolvedCount != 2 || res.Frames[0].Line != 17 || res.Frames[1].Line != 16 || res.Frames[2].Line != 0 || res.Frames[3].Line != 0 {
		t.Fatalf("%+v", res)
	}
}
