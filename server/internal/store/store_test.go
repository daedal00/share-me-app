package store

import (
	"errors"
	"fmt"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

func open(t *testing.T, path string) *Store {
	t.Helper()
	s, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	return s
}

func TestCacheSurvivesRestartAndExpires(t *testing.T) {
	path := filepath.Join(t.TempDir(), "db")
	s := open(t, path)
	if err := s.Put("k", map[string]string{"a": "b"}, time.Hour); err != nil {
		t.Fatal(err)
	}
	_ = s.Close()

	s = open(t, path)
	defer s.Close()
	var got map[string]string
	if !s.Get("k", &got) || got["a"] != "b" {
		t.Fatalf("after restart: %v", got)
	}
	s.Now = func() time.Time { return time.Now().Add(2 * time.Hour) }
	if s.Get("k", &got) {
		t.Error("expired entry returned")
	}
	if err := s.Sweep(); err != nil {
		t.Fatal(err)
	}
	s.Now = time.Now
	if s.Get("k", &got) {
		t.Error("sweep kept an expired entry")
	}
}

func TestReserveNeverExceedsLimit(t *testing.T) {
	s := open(t, filepath.Join(t.TempDir(), "db"))
	defer s.Close()
	var granted atomic.Int32
	var wg sync.WaitGroup
	for range 20 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if _, err := s.Reserve("u", 5, time.Now().Add(time.Hour)); err == nil {
				granted.Add(1)
			} else if !errors.Is(err, ErrLimit) {
				t.Error(err)
			}
		}()
	}
	wg.Wait()
	if granted.Load() != 5 {
		t.Errorf("granted %d, want 5", granted.Load())
	}
	_ = s.Refund("u")
	if left, err := s.Reserve("u", 5, time.Now().Add(time.Hour)); err != nil || left != 0 {
		t.Errorf("after refund: left %d, %v", left, err)
	}
}

// Anyone can make pages, and each page read is an entry. That must never fill the disk everyone's saves are on.
func TestCacheStopsAtItsLimit(t *testing.T) {
	path := filepath.Join(t.TempDir(), "db")
	s, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	s.MaxCache = 100_000
	value := strings.Repeat("x", 10_000)
	full := 0
	for i := range 30 {
		if err := s.Put(fmt.Sprint(i), value, time.Duration(i+1)*time.Hour); errors.Is(err, ErrFull) {
			full++
		}
	}
	if full != 21 {
		t.Errorf("%d refused, want 21", full)
	}
	if err := s.Put("0", value, 90*time.Hour); err != nil {
		t.Errorf("replacing an entry: %v", err)
	}
	if err := s.Put("big", strings.Repeat("x", maxValue), time.Hour); !errors.Is(err, ErrFull) {
		t.Errorf("one huge value: %v", err)
	}
	// It counts what's there after a restart.
	_ = s.Close()
	if s, err = Open(path); err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	s.MaxCache = 100_000
	if err := s.Put("new", value, time.Hour); !errors.Is(err, ErrFull) {
		t.Errorf("after a restart: %v", err)
	}
	// The hourly sweep makes room by dropping what would expire soonest.
	if err := s.Sweep(); err != nil {
		t.Fatal(err)
	}
	var out string
	if s.Get("1", &out) || !s.Get("0", &out) || !s.Get("8", &out) {
		t.Error("dropped the wrong entries")
	}
	if err := s.Put("new", value, time.Hour); err != nil {
		t.Errorf("after sweeping: %v", err)
	}
}
