// Package install registers the agent with the OS service manager.
package install

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"text/template"
)

const (
	launchdLabel = "com.lyricsflow.agent"
	unitName     = "lyricsflowd.service"
)

var plist = template.Must(template.New("plist").Parse(`<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>` + launchdLabel + `</string>
  <key>ProgramArguments</key>
  <array>
    <string>{{.Binary}}</string>
    <string>run</string>
    <string>-config</string>
    <string>{{.Config}}</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardErrorPath</key><string>{{.Log}}</string>
  <key>StandardOutPath</key><string>{{.Log}}</string>
</dict>
</plist>
`))

var unit = template.Must(template.New("unit").Parse(`[Unit]
Description=Lyricsflow agent
After=network-online.target docker.service tailscaled.service
Wants=network-online.target

[Service]
ExecStart={{.Binary}} run -config {{.Config}}
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
`))

type params struct{ Binary, Config, Log string }

func run(name string, args ...string) error {
	out, err := exec.Command(name, args...).CombinedOutput()
	if err != nil {
		return fmt.Errorf("%s %v: %w: %s", name, args, err, out)
	}
	return nil
}

func plistPath() (string, error) {
	home, err := os.UserHomeDir()
	return filepath.Join(home, "Library", "LaunchAgents", launchdLabel+".plist"), err
}

// Install starts the agent at login (macOS) or boot (Linux, needs root).
func Install(binary, config string) error {
	switch runtime.GOOS {
	case "darwin":
		path, err := plistPath()
		if err != nil {
			return err
		}
		home, _ := os.UserHomeDir()
		logDir := filepath.Join(home, "Library", "Logs", "Lyricsflow")
		if err := os.MkdirAll(logDir, 0o755); err != nil {
			return err
		}
		if err := write(path, plist, params{binary, config, filepath.Join(logDir, "agent.log")}); err != nil {
			return err
		}
		domain := fmt.Sprintf("gui/%d", os.Getuid())
		_ = run("launchctl", "bootout", domain+"/"+launchdLabel) // replace a running copy
		return run("launchctl", "bootstrap", domain, path)
	case "linux":
		if err := write("/etc/systemd/system/"+unitName, unit, params{Binary: binary, Config: config}); err != nil {
			return err
		}
		if err := run("systemctl", "daemon-reload"); err != nil {
			return err
		}
		return run("systemctl", "enable", "--now", unitName)
	}
	return errors.New("install is not supported on " + runtime.GOOS + " yet")
}

func Uninstall() error {
	switch runtime.GOOS {
	case "darwin":
		path, err := plistPath()
		if err != nil {
			return err
		}
		_ = run("launchctl", "bootout", fmt.Sprintf("gui/%d/%s", os.Getuid(), launchdLabel))
		return os.Remove(path)
	case "linux":
		_ = run("systemctl", "disable", "--now", unitName)
		return os.Remove("/etc/systemd/system/" + unitName)
	}
	return errors.New("uninstall is not supported on " + runtime.GOOS + " yet")
}

func write(path string, t *template.Template, p params) error {
	f, err := os.OpenFile(path, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o644)
	if err != nil {
		return err
	}
	defer f.Close()
	return t.Execute(f, p)
}
