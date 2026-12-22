package main

import (
	"context"
	"io"
	"net"
	"net/http"
	"testing"
	"time"
)

func TestServeFinishesOpenRequests(t *testing.T) {
	free, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	addr := free.Addr().String()
	free.Close()

	started, release := make(chan struct{}), make(chan struct{})
	srv := &http.Server{Addr: addr, Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/slow" {
			close(started)
			<-release
			io.WriteString(w, "saved")
		}
	})}
	stop, cancel := context.WithCancel(t.Context())
	served := make(chan error, 1)
	go func() { served <- serveUntil(stop, srv) }()
	for i := 0; ; i++ {
		if res, err := http.Get("http://" + addr); err == nil {
			res.Body.Close()
			break
		}
		if i == 100 {
			t.Fatal("server did not start")
		}
		time.Sleep(20 * time.Millisecond)
	}

	body := make(chan string, 1)
	go func() {
		res, err := http.Get("http://" + addr + "/slow")
		if err != nil {
			body <- err.Error()
			return
		}
		defer res.Body.Close()
		text, _ := io.ReadAll(res.Body)
		body <- string(text)
	}()
	<-started
	cancel()
	select {
	case err := <-served:
		t.Fatalf("stopped during a request: %v", err)
	case <-time.After(100 * time.Millisecond):
	}
	close(release)
	if got := <-body; got != "saved" {
		t.Fatal(got)
	}
	if err := <-served; err != nil {
		t.Fatal(err)
	}
}
