package supervisor

import (
	"context"
	"errors"
	"io"
	"net"
	"os"
	"os/exec"
	"runtime"
	"syscall"
	"time"
)

const stopGrace = 5 * time.Second

func command(ctx context.Context, argv []string) *exec.Cmd {
	cmd := exec.CommandContext(ctx, argv[0], argv[1:]...)
	cmd.Cancel = func() error {
		if runtime.GOOS == "windows" {
			return cmd.Process.Kill()
		}
		return cmd.Process.Signal(syscall.SIGTERM)
	}
	cmd.WaitDelay = stopGrace
	cmd.Stderr = os.Stderr
	return cmd
}

// Process runs argv until it exits or ctx is done.
func Process(argv []string) Run {
	return func(ctx context.Context) error {
		cmd := command(ctx, argv)
		cmd.Stdout = os.Stderr
		err := cmd.Run()
		if err == nil {
			err = errors.New("exited")
		}
		return err
	}
}

// Feed runs argv and streams its stdout to the TCP address. If either side
// ends, the other is stopped so the supervisor restarts the pair.
func Feed(argv []string, addr string) Run {
	return func(ctx context.Context) error {
		conn, err := (&net.Dialer{Timeout: 5 * time.Second}).DialContext(ctx, "tcp", addr)
		if err != nil {
			return err
		}
		defer conn.Close()

		runCtx, cancel := context.WithCancel(ctx)
		defer cancel()
		cmd := command(runCtx, argv)
		out, err := cmd.StdoutPipe()
		if err != nil {
			return err
		}
		if err := cmd.Start(); err != nil {
			return err
		}
		copyErr := make(chan error, 1)
		go func() {
			_, e := io.Copy(conn, out)
			cancel() // connection lost or process gone: stop the other side
			copyErr <- e
		}()
		e := <-copyErr
		if werr := cmd.Wait(); e == nil {
			e = werr
		}
		if e == nil {
			e = errors.New("exited")
		}
		return e
	}
}
