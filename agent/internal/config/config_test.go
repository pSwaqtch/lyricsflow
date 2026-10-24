package config

import (
	"encoding/base64"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func valid() Config {
	return Config{Role: RoleNode, Listen: "100.1.2.3:7480", Token: "t", Services: []Service{
		{Name: "client", Kind: KindProcess, Command: []string{"snapclient"}},
		{Name: "feed", Kind: KindFeed, Command: []string{"shairport-sync"}, Target: "h:4953"},
	}}
}

func TestSaveLoadRoundTripAndPermissions(t *testing.T) {
	p := filepath.Join(t.TempDir(), "sub", "agent.json")
	if err := Save(p, valid()); err != nil {
		t.Fatal(err)
	}
	got, err := Load(p)
	if err != nil || got.Token != "t" || len(got.Services) != 2 {
		t.Fatalf("Load = %+v, %v", got, err)
	}
	if st, _ := os.Stat(p); st.Mode().Perm() != 0o600 {
		t.Fatalf("mode = %v", st.Mode().Perm())
	}
}

func TestValidateRejects(t *testing.T) {
	cases := map[string]func(*Config){
		"role":      func(c *Config) { c.Role = "x" },
		"token":     func(c *Config) { c.Token = "" },
		"duplicate": func(c *Config) { c.Services[1].Name = "client" },
		"feed":      func(c *Config) { c.Services[1].Target = "" },
		"kind":      func(c *Config) { c.Services[0].Kind = "shell" },
		"command":   func(c *Config) { c.Services[0].Command = nil },
	}
	for name, mutate := range cases {
		c := valid()
		mutate(&c)
		if c.Validate() == nil {
			t.Errorf("%s: expected an error", name)
		}
	}
}

func TestPairingCode(t *testing.T) {
	code := PairingCode(valid(), "Mac")
	if !strings.HasPrefix(code, "lf1:") {
		t.Fatalf("code = %q", code)
	}
	raw, err := base64.RawURLEncoding.DecodeString(strings.TrimPrefix(code, "lf1:"))
	if err != nil {
		t.Fatal(err)
	}
	var got map[string]string
	if err := json.Unmarshal(raw, &got); err != nil {
		t.Fatal(err)
	}
	if got["n"] != "Mac" || got["u"] != "http://100.1.2.3:7480" || got["t"] != "t" {
		t.Fatalf("payload = %v", got)
	}
}

func TestWriteShairportConfAllowsTakeover(t *testing.T) {
	path, err := WriteShairportConf(filepath.Join(t.TempDir(), "agent.json"))
	if err != nil {
		t.Fatal(err)
	}
	b, _ := os.ReadFile(path)
	for _, want := range []string{`allow_session_interruption = "yes"`, `enabled = "no"`} {
		if !strings.Contains(string(b), want) {
			t.Errorf("shairport.conf lacks %q", want)
		}
	}
}
