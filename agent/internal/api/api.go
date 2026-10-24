// Package api serves the agent's token-protected control API.
package api

import (
	"crypto/subtle"
	"encoding/json"
	"errors"
	"net/http"
	"os"
	"runtime"
	"strings"

	"github.com/pSwaqtch/lyricsflow/agent/internal/output"
	"github.com/pSwaqtch/lyricsflow/agent/internal/supervisor"
)

type Outputs interface {
	List() ([]string, error)
	Current() (string, error)
	Set(name string) error
}

type Server struct {
	role  string
	token string
	svc   *supervisor.Manager
	out   Outputs
}

func New(role, token string, svc *supervisor.Manager, out Outputs) *Server {
	return &Server{role, token, svc, out}
}

func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/status", s.status)
	mux.HandleFunc("POST /v1/services/{name}/{action}", s.action)
	mux.HandleFunc("GET /v1/outputs", s.outputs)
	mux.HandleFunc("POST /v1/output", s.setOutput)
	return s.auth(mux)
}

func (s *Server) auth(next http.Handler) http.Handler {
	want := []byte(s.token)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		got := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
		if subtle.ConstantTimeCompare([]byte(got), want) != 1 {
			writeErr(w, http.StatusUnauthorized, "unauthorized")
			return
		}
		next.ServeHTTP(w, r)
	})
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func writeErr(w http.ResponseWriter, code int, msg string) {
	writeJSON(w, code, map[string]string{"error": msg})
}

func (s *Server) status(w http.ResponseWriter, _ *http.Request) {
	host, _ := os.Hostname()
	writeJSON(w, http.StatusOK, map[string]any{
		"role": s.role, "host": host, "os": runtime.GOOS,
		"services": s.svc.Statuses(),
	})
}

func (s *Server) action(w http.ResponseWriter, r *http.Request) {
	svc := s.svc.Get(r.PathValue("name"))
	if svc == nil {
		writeErr(w, http.StatusNotFound, "unknown service")
		return
	}
	switch r.PathValue("action") {
	case "start":
		svc.Start()
	case "stop":
		svc.Stop()
	case "restart":
		svc.Restart()
	default:
		writeErr(w, http.StatusNotFound, "unknown action")
		return
	}
	writeJSON(w, http.StatusAccepted, svc.Status())
}

func outErr(w http.ResponseWriter, err error) {
	if errors.Is(err, output.ErrUnsupported) {
		writeErr(w, http.StatusNotImplemented, err.Error())
		return
	}
	writeErr(w, http.StatusBadGateway, err.Error())
}

func (s *Server) outputs(w http.ResponseWriter, _ *http.Request) {
	names, err := s.out.List()
	if err != nil {
		outErr(w, err)
		return
	}
	cur, err := s.out.Current()
	if err != nil {
		outErr(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"current": cur, "available": names})
}

func (s *Server) setOutput(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Name string `json:"name"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&body); err != nil || body.Name == "" {
		writeErr(w, http.StatusBadRequest, "name is required")
		return
	}
	if err := s.out.Set(body.Name); err != nil {
		if strings.HasPrefix(err.Error(), "unknown output") {
			writeErr(w, http.StatusBadRequest, err.Error())
			return
		}
		outErr(w, err)
		return
	}
	s.outputs(w, r)
}
