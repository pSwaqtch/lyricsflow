package supervisor

import (
	"context"
	"errors"
	"sync/atomic"
	"testing"
	"time"
)

func eventually(t *testing.T, what string, ok func() bool) {
	t.Helper()
	for i := 0; i < 200; i++ {
		if ok() {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for %s", what)
}

func fast(s *Service) {
	s.minDelay, s.maxDelay = 5*time.Millisecond, 20*time.Millisecond
}

func TestRestartsAfterFailure(t *testing.T) {
	var runs atomic.Int32
	m := NewManager()
	m.Add("x", func(ctx context.Context) error { runs.Add(1); return errors.New("boom") })
	fast(m.Get("x"))
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go m.Run(ctx)
	eventually(t, "second run", func() bool { return runs.Load() >= 2 })
	if got := m.Get("x").Status().LastError; got != "boom" {
		t.Fatalf("LastError = %q", got)
	}
}

func blocking(runs *atomic.Int32) Run {
	return func(ctx context.Context) error { runs.Add(1); <-ctx.Done(); return ctx.Err() }
}

func TestRestartIsImmediate(t *testing.T) {
	var runs atomic.Int32
	m := NewManager()
	m.Add("x", blocking(&runs))
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go m.Run(ctx)
	eventually(t, "first run", func() bool { return runs.Load() == 1 })
	m.Get("x").Restart()
	eventually(t, "second run", func() bool { return runs.Load() == 2 })
	if st := m.Get("x").Status().State; st != Running {
		t.Fatalf("state = %s", st)
	}
}

func TestStopThenStart(t *testing.T) {
	var runs atomic.Int32
	m := NewManager()
	m.Add("x", blocking(&runs))
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go m.Run(ctx)
	eventually(t, "running", func() bool { return runs.Load() == 1 })
	m.Get("x").Stop()
	eventually(t, "stopped", func() bool { return m.Get("x").Status().State == Stopped })
	m.Get("x").Start()
	eventually(t, "running again", func() bool { return runs.Load() == 2 })
}
