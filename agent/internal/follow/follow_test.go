package follow

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

type fake struct {
	spotify, apple string
	groups         map[string]string
}

func (f *fake) handler(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Method string            `json:"method"`
		Params map[string]string `json:"params"`
	}
	_ = json.NewDecoder(r.Body).Decode(&req)
	if req.Method == "Group.SetStream" {
		f.groups[req.Params["id"]] = req.Params["stream_id"]
		_, _ = w.Write([]byte(`{"id":1,"jsonrpc":"2.0","result":{}}`))
		return
	}
	var gs []map[string]string
	for id, s := range f.groups {
		gs = append(gs, map[string]string{"id": id, "stream_id": s})
	}
	st, _ := json.Marshal(map[string]any{"result": map[string]any{"server": map[string]any{
		"streams": []map[string]string{{"id": "Spotify", "status": f.spotify}, {"id": "AppleMusic", "status": f.apple}},
		"groups":  gs,
	}}})
	_, _ = w.Write(st)
}

func TestFollowsNewlyPlayingStream(t *testing.T) {
	f := &fake{spotify: "idle", apple: "idle", groups: map[string]string{"g1": "Spotify", "g2": "Spotify"}}
	ts := httptest.NewServer(http.HandlerFunc(f.handler))
	defer ts.Close()
	fl := New(ts.URL)
	ctx := context.Background()

	// Already playing at startup: only recorded, nothing moves.
	f.spotify = "playing"
	if err := fl.Tick(ctx); err != nil {
		t.Fatal(err)
	}
	if f.groups["g1"] != "Spotify" {
		t.Fatalf("first tick changed a group: %v", f.groups)
	}

	// Apple Music starts: every group follows.
	f.apple = "playing"
	if err := fl.Tick(ctx); err != nil {
		t.Fatal(err)
	}
	if f.groups["g1"] != "AppleMusic" || f.groups["g2"] != "AppleMusic" {
		t.Fatalf("groups = %v", f.groups)
	}

	// A manual choice sticks until another stream starts.
	f.groups["g1"] = "Spotify"
	if err := fl.Tick(ctx); err != nil {
		t.Fatal(err)
	}
	if f.groups["g1"] != "Spotify" {
		t.Fatalf("manual choice was overridden: %v", f.groups)
	}
}

func TestTickReportsServerDown(t *testing.T) {
	ts := httptest.NewServer(http.NotFoundHandler())
	url := ts.URL
	ts.Close()
	if err := New(url).Tick(context.Background()); err == nil {
		t.Fatal("expected an error")
	}
}
