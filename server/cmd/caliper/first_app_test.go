package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/caliper-apm/caliper/server/internal/storage"
)

func TestFirstAppScope(t *testing.T) {
	const app = "dev.caliper.first"
	if !validFirstApp("127.0.0.1:8088", app) || validFirstApp(":8088", app) || validFirstApp("0.0.0.0:8088", app) || validFirstApp("127.0.0.1:8088", "a|b") {
		t.Fatal("expected a loopback address and an unambiguous app ID")
	}
	store, err := storage.OpenEmbedded("")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	if err := configureFirstApp(store, app); err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct {
		id, platform, env string
		rate              uint32
	}{
		{app, "android", "dev", 1_000_000}, {app, "ios", "dev", 1_000_000},
		{app, "android", "prod", 30_000}, {app, "ios", "staging", 30_000}, {"other", "android", "dev", 30_000},
	} {
		policy, err := store.GetPolicy(context.Background(), c.id, c.platform, c.env)
		if err != nil || policy.RatePPM != c.rate {
			t.Fatalf("%+v: %+v, %v", c, policy, err)
		}
	}
}

func TestFirstAppConsole(t *testing.T) {
	next := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(http.StatusNoContent) })
	handler := firstAppConsole(next, "dev.caliper.first")
	for _, path := range []string{"/?lang=zh", "/?setup=dev.caliper.first&env=dev", "/healthz"} {
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, httptest.NewRequest("GET", path, nil))
		if path == "/?lang=zh" {
			if w.Code != http.StatusFound || w.Header().Get("Location") != "/?env=dev&lang=zh&setup=dev.caliper.first" {
				t.Fatalf("missing setup redirect: %v", w)
			}
		} else if w.Code != http.StatusNoContent {
			t.Fatalf("unexpected redirect: %q", path)
		}
	}
}
