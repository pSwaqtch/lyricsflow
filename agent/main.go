// lyricsflowd keeps this computer's audio services running and exposes a
// small token-protected API that the Lyricsflow app uses to control them.
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"log"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"github.com/pSwaqtch/lyricsflow/agent/internal/api"
	"github.com/pSwaqtch/lyricsflow/agent/internal/config"
	"github.com/pSwaqtch/lyricsflow/agent/internal/follow"
	"github.com/pSwaqtch/lyricsflow/agent/internal/install"
	"github.com/pSwaqtch/lyricsflow/agent/internal/output"
	"github.com/pSwaqtch/lyricsflow/agent/internal/supervisor"
)

const usage = `usage: lyricsflowd <command> [flags]

  init       write a config (prints the pairing token)
  pair       print the code that pairs this device in the Lyricsflow app
  run        run the agent in the foreground
  install    register with launchd (macOS) or systemd (Linux, as root)
  uninstall  remove that registration
`

func main() {
	if len(os.Args) < 2 {
		fmt.Fprint(os.Stderr, usage)
		os.Exit(2)
	}
	var err error
	switch os.Args[1] {
	case "init":
		err = initCmd(os.Args[2:])
	case "pair":
		err = pairCmd(os.Args[2:])
	case "run":
		err = runCmd(os.Args[2:])
	case "install":
		err = installCmd(os.Args[2:])
	case "uninstall":
		err = install.Uninstall()
	default:
		fmt.Fprint(os.Stderr, usage)
		os.Exit(2)
	}
	if err != nil {
		log.Fatal(err)
	}
}

func configFlag(fs *flag.FlagSet) *string {
	def, _ := config.DefaultPath()
	return fs.String("config", def, "config file")
}

func initCmd(args []string) error {
	fs := flag.NewFlagSet("init", flag.ExitOnError)
	path := configFlag(fs)
	role := fs.String("role", config.RoleNode, "node or hub")
	listen := fs.String("listen", "", "address to serve on, e.g. 100.78.5.18:7480 (the Tailscale IP)")
	hub := fs.String("hub", "", "node: Snapcast server host")
	hostID := fs.String("host-id", "", "node: Snapcast client id (default: hostname)")
	latency := fs.Int("latency", 0, "node: Snapcast client latency in ms")
	snapclient := fs.String("snapclient", "snapclient", "node: snapclient binary")
	shairport := fs.String("shairport", "", "node: shairport-sync binary; enables the Apple Music feed")
	feedPort := fs.Int("feed-port", 4953, "node: server TCP source port for the feed")
	followURL := fs.String("follow", "", "hub: Snapcast HTTP URL; groups follow whichever stream starts playing")
	compose := fs.String("compose", "", "hub: docker-compose.yml of the Snapcast server")
	force := fs.Bool("force", false, "overwrite an existing config (keeps its token)")
	if err := fs.Parse(args); err != nil {
		return err
	}

	c := config.Config{Role: *role, Listen: *listen, Follow: *followURL}
	if prev, err := config.Load(*path); err == nil && *force {
		c.Token = prev.Token
	} else if _, statErr := os.Stat(*path); statErr == nil {
		return fmt.Errorf("%s exists; pass -force to rewrite it", *path)
	}
	if c.Token == "" {
		tok, err := config.NewToken()
		if err != nil {
			return err
		}
		c.Token = tok
	}

	switch *role {
	case config.RoleNode:
		if *hub == "" {
			return errors.New("-hub is required for a node")
		}
		id := *hostID
		if id == "" {
			id, _ = os.Hostname()
		}
		client := []string{*snapclient, "-h", *hub, "--hostID", id}
		if *latency != 0 {
			client = append(client, "--latency", fmt.Sprint(*latency))
		}
		c.Services = append(c.Services, config.Service{Name: "client", Kind: config.KindProcess, Command: client})
		if *shairport != "" {
			conf, err := config.WriteShairportConf(*path)
			if err != nil {
				return err
			}
			c.Services = append(c.Services, config.Service{
				Name: "feed", Kind: config.KindFeed,
				Command: []string{*shairport, "-c", conf, "-a", "Snapcast AirPlay", "-p", "5001", "-o", "stdout"},
				Target:  fmt.Sprintf("%s:%d", *hub, *feedPort),
			})
		}
	case config.RoleHub:
		if *compose == "" {
			return errors.New("-compose is required for a hub")
		}
		abs, err := filepath.Abs(*compose)
		if err != nil {
			return err
		}
		c.Services = append(c.Services, config.Service{
			Name: "snapserver", Kind: config.KindProcess,
			Command: []string{"docker", "compose", "-f", abs, "up"},
		})
	}
	if err := config.Save(*path, c); err != nil {
		return err
	}
	fmt.Printf("wrote %s\ntoken: %s\n", *path, c.Token)
	return nil
}

func pairCmd(args []string) error {
	fs := flag.NewFlagSet("pair", flag.ExitOnError)
	path := configFlag(fs)
	if err := fs.Parse(args); err != nil {
		return err
	}
	cfg, err := config.Load(*path)
	if err != nil {
		return err
	}
	name, _ := os.Hostname()
	fmt.Println(config.PairingCode(cfg, name))
	return nil
}

func installCmd(args []string) error {
	fs := flag.NewFlagSet("install", flag.ExitOnError)
	path := configFlag(fs)
	if err := fs.Parse(args); err != nil {
		return err
	}
	if _, err := config.Load(*path); err != nil {
		return fmt.Errorf("run init first: %w", err)
	}
	bin, err := os.Executable()
	if err != nil {
		return err
	}
	return install.Install(bin, *path)
}

func runCmd(args []string) error {
	fs := flag.NewFlagSet("run", flag.ExitOnError)
	path := configFlag(fs)
	if err := fs.Parse(args); err != nil {
		return err
	}
	cfg, err := config.Load(*path)
	if err != nil {
		return err
	}

	mgr := supervisor.NewManager()
	for _, s := range cfg.Services {
		switch s.Kind {
		case config.KindFeed:
			mgr.Add(s.Name, supervisor.Feed(s.Command, s.Target))
		default:
			mgr.Add(s.Name, supervisor.Process(s.Command))
		}
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	srv := &http.Server{
		Addr:              cfg.Listen,
		Handler:           api.New(cfg.Role, cfg.Token, mgr, output.New()).Handler(),
		ReadHeaderTimeout: 5 * time.Second,
	}
	go func() {
		<-ctx.Done()
		shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = srv.Shutdown(shutdown)
	}()
	go func() {
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Printf("api: %v", err)
			stop()
		}
	}()

	if cfg.Follow != "" {
		go follow.New(cfg.Follow).Run(ctx)
	}

	log.Printf("lyricsflowd %s listening on %s (%s)", cfg.Role, cfg.Listen, strings.Join(names(cfg), ", "))
	mgr.Run(ctx) // returns once every service has exited
	return nil
}

func names(c config.Config) []string {
	var n []string
	for _, s := range c.Services {
		n = append(n, s.Name)
	}
	return n
}
