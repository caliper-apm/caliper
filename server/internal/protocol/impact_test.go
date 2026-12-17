package protocol

import (
	"encoding/json"
	"testing"
)

func TestImpactBoundsAndPrivacy(t *testing.T) {
	for _, raw := range []string{
		`{"journey_name":"tap","status":"started"}`,
		`{"journey_name":"tap","status":"success","duration_ms":3,"feedback_ms":4}`,
		`{"journey_name":"tap","status":"success","variant":"a"}`,
		`{"journey_name":"tap","status":"success","transfers":[{"resource":"a/b?key=c","wire_bytes":20,"disposition":"used"}]}`,
		`{"journey_name":"tap","status":"failure","transfers":[{"resource":"clip","wire_bytes":-1,"disposition":"used"}]}`,
		`{"journey_name":"tap","status":"failure","transfers":[{"resource":"clip","wire_bytes":1,"cache_hit":true,"disposition":"used"}]}`,
	} {
		e := Event{Kind: KindCustomScene, ContractVersion: 1, EventID: "event-bad-payload", OccurredAtMS: 1763540000000, Scene: "home_feed", Payload: json.RawMessage(raw)}
		if _, err := ValidateEvent(&e); err == nil {
			t.Fatal(raw)
		}
	}
}
