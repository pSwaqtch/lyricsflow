package api

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/pSwaqtch/lyricsflow/agent/internal/output"
	"github.com/pSwaqtch/lyricsflow/agent/internal/supervisor"
)

type fakeOut struct{ cur string }

func (f *fakeOut) List() ([]string, error)  { return []string{"Speakers", "Headphones"}, nil }
func (f *fakeOut) Current() (string, error) { return f.cur, nil }
func (f *fakeOut) Set(n string) error {
	if n != "Speakers" && n != "Headphones" {
		return fmt.Errorf("unknown output %q", n)
	}
	f.cur = n
	return nil
}

type noOut struct{ fakeOut }

func (noOut) List() ([]string, error) { return nil, output.ErrUnsupported }

func setup(t *testing.T, out Outputs) (*httptest.Server, *atomic.Int32) {
	t.Helper()
	var runs atomic.Int32
	m := supervisor.NewManager()
	m.Add("client", func(ctx context.Context) error { runs.Add(1); <-ctx.Done(); return ctx.Err() })
	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(cancel)
	go m.Run(ctx)
	ts := httptest.NewServer(New("node", "secret", m, out).Handler())
	t.Cleanup(ts.Close)
	return ts, &runs
}

func do(t *testing.T, method, url, token, body string) (*http.Response, map[string]any) {
	t.Helper()
	req, _ := http.NewRequest(method, url, strings.NewReader(body))
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	var m map[string]any
	_ = json.NewDecoder(res.Body).Decode(&m)
	return res, m
}

func TestRequiresToken(t *testing.T) {
	ts, _ := setup(t, &fakeOut{})
	for _, tok := range []string{"", "wrong"} {
		if res, _ := do(t, "GET", ts.URL+"/v1/status", tok, ""); res.StatusCode != 401 {
			t.Fatalf("token %q: status %d", tok, res.StatusCode)
		}
	}
	if res, _ := do(t, "GET", ts.URL+"/v1/status", "secret", ""); res.StatusCode != 200 {
		t.Fatalf("status %d", res.StatusCode)
	}
}

func TestRestartService(t *testing.T) {
	ts, runs := setup(t, &fakeOut{})
	for runs.Load() < 1 {
		time.Sleep(5 * time.Millisecond)
	}
	if res, _ := do(t, "POST", ts.URL+"/v1/services/client/restart", "secret", ""); res.StatusCode != 202 {
		t.Fatalf("status %d", res.StatusCode)
	}
	for i := 0; runs.Load() < 2; i++ {
		if i > 200 {
			t.Fatal("service was not restarted")
		}
		time.Sleep(10 * time.Millisecond)
	}
	if res, _ := do(t, "POST", ts.URL+"/v1/services/nope/restart", "secret", ""); res.StatusCode != 404 {
		t.Fatalf("unknown service: %d", res.StatusCode)
	}
	if res, _ := do(t, "POST", ts.URL+"/v1/services/client/explode", "secret", ""); res.StatusCode != 404 {
		t.Fatalf("unknown action: %d", res.StatusCode)
	}
}

func TestSetOutput(t *testing.T) {
	ts, _ := setup(t, &fakeOut{cur: "Speakers"})
	res, body := do(t, "POST", ts.URL+"/v1/output", "secret", `{"name":"Headphones"}`)
	if res.StatusCode != 200 || body["current"] != "Headphones" {
		t.Fatalf("got %d %v", res.StatusCode, body)
	}
	if res, _ := do(t, "POST", ts.URL+"/v1/output", "secret", `{"name":"HDMI; rm -rf /"}`); res.StatusCode != 400 {
		t.Fatalf("unknown output: %d", res.StatusCode)
	}
	if res, _ := do(t, "POST", ts.URL+"/v1/output", "secret", `{}`); res.StatusCode != 400 {
		t.Fatalf("missing name: %d", res.StatusCode)
	}
}

func TestOutputUnsupported(t *testing.T) {
	ts, _ := setup(t, &noOut{})
	if res, _ := do(t, "GET", ts.URL+"/v1/outputs", "secret", ""); res.StatusCode != 501 {
		t.Fatalf("status %d", res.StatusCode)
	}
}
