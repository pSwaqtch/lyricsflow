// Package supervisor keeps long-running services alive and lets the API
// start, stop, and restart them by name.
package supervisor

import (
	"context"
	"log"
	"sync"
	"time"
)

type State string

const (
	Running State = "running"
	Backoff State = "backoff"
	Stopped State = "stopped"
)

const (
	minDelay = 2 * time.Second
	maxDelay = 60 * time.Second
	healthy  = time.Minute // a run this long resets the backoff
)

// Run executes one service lifetime and returns when it ends or ctx is done.
type Run func(ctx context.Context) error

type Status struct {
	Name      string    `json:"name"`
	State     State     `json:"state"`
	Restarts  int       `json:"restarts"`
	LastError string    `json:"lastError,omitempty"`
	Since     time.Time `json:"since"`
}

type Service struct {
	name string
	run  Run
	kick chan struct{}

	mu       sync.Mutex
	enabled  bool
	cancel   context.CancelFunc
	state    State
	restarts int
	lastErr  string
	since    time.Time

	// delays are fields so tests can shorten them.
	minDelay, maxDelay time.Duration
}

func newService(name string, run Run) *Service {
	return &Service{
		name: name, run: run, enabled: true,
		kick:     make(chan struct{}, 1),
		state:    Stopped,
		since:    time.Now(),
		minDelay: minDelay, maxDelay: maxDelay,
	}
}

func (s *Service) Status() Status {
	s.mu.Lock()
	defer s.mu.Unlock()
	return Status{s.name, s.state, s.restarts, s.lastErr, s.since}
}

func (s *Service) wake() {
	select {
	case s.kick <- struct{}{}:
	default:
	}
}

func (s *Service) setState(st State) {
	s.state = st
	s.since = time.Now()
}

// Start enables the service and runs it if it is stopped.
func (s *Service) Start() {
	s.mu.Lock()
	s.enabled = true
	s.mu.Unlock()
	s.wake()
}

// Stop disables the service and ends the current run.
func (s *Service) Stop() {
	s.mu.Lock()
	s.enabled = false
	cancel := s.cancel
	s.mu.Unlock()
	if cancel != nil {
		cancel()
	}
}

// Restart ends the current run (if any) and starts a fresh one immediately.
func (s *Service) Restart() {
	s.mu.Lock()
	s.enabled = true
	cancel := s.cancel
	s.mu.Unlock()
	if cancel != nil {
		cancel()
	}
	s.wake()
}

func (s *Service) loop(ctx context.Context) {
	delay := s.minDelay
	for ctx.Err() == nil {
		s.mu.Lock()
		if !s.enabled {
			s.setState(Stopped)
			s.mu.Unlock()
			select {
			case <-ctx.Done():
			case <-s.kick:
			}
			delay = s.minDelay
			continue
		}
		runCtx, cancel := context.WithCancel(ctx)
		s.cancel = cancel
		s.setState(Running)
		s.mu.Unlock()

		started := time.Now()
		err := s.run(runCtx)
		interrupted := runCtx.Err() != nil
		cancel()
		log.Printf("service %s ended after %s (interrupted=%t): %v",
			s.name, time.Since(started).Round(time.Second), interrupted, err)

		s.mu.Lock()
		s.cancel = nil
		s.restarts++
		if err != nil && !interrupted {
			s.lastErr = err.Error()
		}
		if interrupted {
			s.mu.Unlock()
			delay = s.minDelay
			continue // Stop or Restart asked for this; loop re-reads enabled
		}
		s.setState(Backoff)
		s.mu.Unlock()

		if time.Since(started) >= healthy {
			delay = s.minDelay
		}
		select {
		case <-time.After(delay):
		case <-s.kick:
		case <-ctx.Done():
			return
		}
		if delay *= 2; delay > s.maxDelay {
			delay = s.maxDelay
		}
	}
}

// Manager owns a fixed set of named services.
type Manager struct {
	order    []string
	services map[string]*Service
}

func NewManager() *Manager {
	return &Manager{services: map[string]*Service{}}
}

func (m *Manager) Add(name string, run Run) {
	m.order = append(m.order, name)
	m.services[name] = newService(name, run)
}

// Get returns the named service, or nil when it does not exist.
func (m *Manager) Get(name string) *Service { return m.services[name] }

func (m *Manager) Statuses() []Status {
	out := make([]Status, 0, len(m.order))
	for _, n := range m.order {
		out = append(out, m.services[n].Status())
	}
	return out
}

// Run starts every service and blocks until ctx is done and all have exited.
func (m *Manager) Run(ctx context.Context) {
	var wg sync.WaitGroup
	for _, n := range m.order {
		s := m.services[n]
		wg.Add(1)
		go func() { defer wg.Done(); s.loop(ctx) }()
	}
	wg.Wait()
}
