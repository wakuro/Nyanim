package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func TestStopCancelsReaderBeforeCleanup(t *testing.T) {
	s := &session{}
	started, drained := make(chan struct{}), make(chan struct{})
	server := httptest.NewServer(s.track(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		close(started)
		<-r.Context().Done()
		close(drained)
	})))
	defer server.Close()
	s.server = server.Config
	go func() {
		res, err := http.Get(server.URL)
		if err == nil {
			res.Body.Close()
		}
	}()
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	select {
	case <-started:
	case <-ctx.Done():
		t.Fatal("lecture non lancée")
	}
	stopped := make(chan struct{})
	go func() { s.stopServing(); close(stopped) }()
	select {
	case <-stopped:
	case <-ctx.Done():
		t.Fatal("arrêt bloqué")
	}
	select {
	case <-drained:
	default:
		t.Fatal("lecture encore active lors de la fermeture")
	}
}
