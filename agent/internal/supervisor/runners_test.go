package supervisor

import (
	"context"
	"io"
	"net"
	"testing"
	"time"
)

func TestFeedStreamsStdoutToTarget(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	got := make(chan string, 1)
	go func() {
		c, err := ln.Accept()
		if err != nil {
			return
		}
		defer c.Close()
		b, _ := io.ReadAll(c)
		got <- string(b)
	}()

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	// printf exits right away, which ends the feed; the data must still arrive.
	_ = Feed([]string{"printf", "pcm-bytes"}, ln.Addr().String())(ctx)
	select {
	case s := <-got:
		if s != "pcm-bytes" {
			t.Fatalf("target received %q", s)
		}
	case <-ctx.Done():
		t.Fatal("target received nothing")
	}
}

func TestFeedFailsWhenTargetUnreachable(t *testing.T) {
	ln, _ := net.Listen("tcp", "127.0.0.1:0")
	addr := ln.Addr().String()
	ln.Close()
	if err := Feed([]string{"printf", "x"}, addr)(context.Background()); err == nil {
		t.Fatal("expected a dial error")
	}
}
