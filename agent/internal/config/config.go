// Package config loads and writes the agent's JSON configuration.
package config

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
)

const (
	RoleNode = "node"
	RoleHub  = "hub"

	KindProcess = "process"
	KindFeed    = "feed" // Command's stdout is streamed to Target (host:port)
)

type Service struct {
	Name    string   `json:"name"`
	Kind    string   `json:"kind"`
	Command []string `json:"command"`
	Target  string   `json:"target,omitempty"`
}

type Config struct {
	Role     string    `json:"role"`
	Listen   string    `json:"listen"` // bind to the Tailscale address, never 0.0.0.0
	Token    string    `json:"token"`
	Services []Service `json:"services"`
	// Follow is the Snapcast HTTP base URL; when set, groups follow whichever
	// stream starts playing. Hub only.
	Follow string `json:"follow,omitempty"`
}

func DefaultPath() (string, error) {
	dir, err := os.UserConfigDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, "Lyricsflow", "agent.json"), nil
}

func NewToken() (string, error) {
	b := make([]byte, 24)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return hex.EncodeToString(b), nil
}

func (c Config) Validate() error {
	if c.Role != RoleNode && c.Role != RoleHub {
		return fmt.Errorf("role must be %q or %q", RoleNode, RoleHub)
	}
	if c.Listen == "" || c.Token == "" {
		return errors.New("listen and token are required")
	}
	seen := map[string]bool{}
	for _, s := range c.Services {
		if s.Name == "" || len(s.Command) == 0 || seen[s.Name] {
			return fmt.Errorf("service %q: needs a unique name and a command", s.Name)
		}
		if s.Kind == KindFeed && s.Target == "" {
			return fmt.Errorf("service %q: feed needs a target", s.Name)
		}
		if s.Kind != KindProcess && s.Kind != KindFeed {
			return fmt.Errorf("service %q: unknown kind %q", s.Name, s.Kind)
		}
		seen[s.Name] = true
	}
	return nil
}

func Load(path string) (Config, error) {
	var c Config
	b, err := os.ReadFile(path)
	if err != nil {
		return c, err
	}
	if err := json.Unmarshal(b, &c); err != nil {
		return c, fmt.Errorf("%s: %w", path, err)
	}
	return c, c.Validate()
}

// Save writes the config readable only by its owner: it holds the token.
func Save(path string, c Config) error {
	if err := c.Validate(); err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	b, err := json.MarshalIndent(c, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(path, append(b, '\n'), 0o600)
}

const pairingPrefix = "lf1:"

// PairingCode is what the user pastes into the app: this agent's address and
// token, so no one types either by hand.
func PairingCode(c Config, name string) string {
	b, _ := json.Marshal(map[string]string{"n": name, "u": "http://" + c.Listen, "t": c.Token})
	return pairingPrefix + base64.RawURLEncoding.EncodeToString(b)
}

// ShairportConf is the AirPlay receiver's own config. By default shairport
// refuses new connections for up to a minute after a phone drops without
// saying goodbye (screen lock, Wi-Fi sleep), so let a new connection take
// over. (Its session_timeout cannot go below 60 s.) Metadata is off: nothing
// reads its pipe.
const ShairportConf = `sessioncontrol = { allow_session_interruption = "yes"; };
metadata = { enabled = "no"; };
`

// WriteShairportConf puts the config next to the agent's own and returns its path.
func WriteShairportConf(configPath string) (string, error) {
	path := filepath.Join(filepath.Dir(configPath), "shairport.conf")
	return path, os.WriteFile(path, []byte(ShairportConf), 0o644)
}
