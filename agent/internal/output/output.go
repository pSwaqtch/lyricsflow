// Package output reads and switches the computer's audio output device.
package output

import (
	"context"
	"errors"
	"fmt"
	"os/exec"
	"runtime"
	"slices"
	"strings"
	"time"
)

var ErrUnsupported = errors.New("output switching is not supported on this computer")

const timeout = 10 * time.Second

// Controller wraps SwitchAudioSource (macOS). Other platforms report
// ErrUnsupported until their adapters exist.
type Controller struct {
	bin string
}

var searchPaths = []string{"/opt/homebrew/bin/SwitchAudioSource", "/usr/local/bin/SwitchAudioSource"}

func New() *Controller {
	if runtime.GOOS != "darwin" {
		return &Controller{}
	}
	if p, err := exec.LookPath("SwitchAudioSource"); err == nil {
		return &Controller{bin: p}
	}
	for _, p := range searchPaths {
		if _, err := exec.LookPath(p); err == nil {
			return &Controller{bin: p}
		}
	}
	return &Controller{}
}

func (c *Controller) run(args ...string) (string, error) {
	if c.bin == "" {
		return "", ErrUnsupported
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	out, err := exec.CommandContext(ctx, c.bin, args...).Output()
	return strings.TrimSpace(string(out)), err
}

func (c *Controller) List() ([]string, error) {
	out, err := c.run("-a", "-t", "output")
	if err != nil {
		return nil, err
	}
	var names []string
	for _, l := range strings.Split(out, "\n") {
		if l = strings.TrimSpace(l); l != "" {
			names = append(names, l)
		}
	}
	return names, nil
}

func (c *Controller) Current() (string, error) { return c.run("-c", "-t", "output") }

// Set switches output to a device that List reports; anything else is refused.
func (c *Controller) Set(name string) error {
	names, err := c.List()
	if err != nil {
		return err
	}
	if !slices.Contains(names, name) {
		return fmt.Errorf("unknown output %q", name)
	}
	_, err = c.run("-s", name, "-t", "output")
	return err
}
