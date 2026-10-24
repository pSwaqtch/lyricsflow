// Package follow moves Snapcast groups onto whichever stream starts playing,
// so nobody has to pick Spotify or Apple Music by hand.
package follow

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"time"
)

const interval = 2 * time.Second

type Follower struct {
	url    string // Snapcast HTTP base, e.g. http://100.89.203.96:1780
	client *http.Client
	prev   map[string]string // stream id -> status at the last tick
}

func New(url string) *Follower {
	return &Follower{url: url, client: &http.Client{
		Timeout: 5 * time.Second,
		// snapserver closes its HTTP connections itself; reusing them logs noise.
		Transport: &http.Transport{DisableKeepAlives: true},
	}}
}

type status struct {
	Streams []struct {
		ID     string `json:"id"`
		Status string `json:"status"`
	} `json:"streams"`
	Groups []struct {
		ID       string `json:"id"`
		StreamID string `json:"stream_id"`
	} `json:"groups"`
}

func (f *Follower) rpc(ctx context.Context, method string, params, result any) error {
	body, _ := json.Marshal(map[string]any{"id": 1, "jsonrpc": "2.0", "method": method, "params": params})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, f.url+"/jsonrpc", bytes.NewReader(body))
	if err != nil {
		return err
	}
	res, err := f.client.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	var env struct {
		Result json.RawMessage `json:"result"`
		Error  *struct {
			Message string `json:"message"`
		} `json:"error"`
	}
	if err := json.NewDecoder(res.Body).Decode(&env); err != nil {
		return err
	}
	if env.Error != nil {
		return fmt.Errorf("%s: %s", method, env.Error.Message)
	}
	if result == nil {
		return nil
	}
	return json.Unmarshal(env.Result, result)
}

// Tick reads the server once. A stream that has just started playing pulls
// every group onto it; the first tick only records the starting state.
func (f *Follower) Tick(ctx context.Context) error {
	var res struct {
		Server status `json:"server"`
	}
	if err := f.rpc(ctx, "Server.GetStatus", nil, &res); err != nil {
		return err
	}
	now := map[string]string{}
	started := ""
	for _, s := range res.Server.Streams {
		now[s.ID] = s.Status
		if f.prev != nil && s.Status == "playing" && f.prev[s.ID] != "playing" && started == "" {
			started = s.ID
		}
	}
	f.prev = now
	if started == "" {
		return nil
	}
	for _, g := range res.Server.Groups {
		if g.StreamID == started {
			continue
		}
		p := map[string]string{"id": g.ID, "stream_id": started}
		if err := f.rpc(ctx, "Group.SetStream", p, nil); err != nil {
			return err
		}
		log.Printf("follow: group %s -> %s", g.ID, started)
	}
	return nil
}

// Run ticks until ctx is done; errors are logged and retried.
func (f *Follower) Run(ctx context.Context) {
	t := time.NewTicker(interval)
	defer t.Stop()
	for {
		if err := f.Tick(ctx); err != nil && ctx.Err() == nil {
			log.Printf("follow: %v", err)
		}
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}
