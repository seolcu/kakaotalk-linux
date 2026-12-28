package main

import (
	"bufio"
	"os/exec"
	"strings"
	"testing"
	"time"

	"github.com/godbus/dbus/v5"
)

type fakeWatcher chan string

func (w fakeWatcher) RegisterStatusNotifierItem(name string) *dbus.Error {
	w <- name
	return nil
}

func startSessionBus(t *testing.T) {
	t.Helper()
	bin, err := exec.LookPath("dbus-daemon")
	if err != nil {
		t.Skip("dbus-daemon is not installed")
	}
	cmd := exec.Command(bin, "--session", "--nofork", "--print-address")
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		cmd.Process.Kill()
		cmd.Wait()
	})
	address, err := bufio.NewReader(stdout).ReadString('\n')
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("DBUS_SESSION_BUS_ADDRESS", strings.TrimSpace(address))
}

func startWatcher(t *testing.T) (*dbus.Conn, fakeWatcher) {
	t.Helper()
	conn, err := dbus.ConnectSessionBus()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { conn.Close() })
	watcher := make(fakeWatcher, 16)
	if err := conn.Export(watcher, watcherPath, watcherName); err != nil {
		t.Fatal(err)
	}
	reply, err := conn.RequestName(watcherName, dbus.NameFlagDoNotQueue)
	if err != nil || reply != dbus.RequestNameReplyPrimaryOwner {
		t.Fatalf("RequestName = %v, %v", reply, err)
	}
	return conn, watcher
}

// A panel that restarts between two polls loses its items, although the watcher name never looks gone.
func TestTrayRegistersAgainAfterQuickWatcherRestart(t *testing.T) {
	startSessionBus(t)
	// No process has this prefix, so a KakaoTalk running on this PC does not matter.
	t.Setenv("KAKAO_PREFIX", t.TempDir())

	conn, watcher := startWatcher(t)
	done := make(chan error, 1)
	go func() { done <- runTray() }()
	var item string
	select {
	case item = <-watcher:
	case err := <-done:
		t.Fatalf("runTray returned early: %v", err)
	case <-time.After(5 * time.Second):
		t.Fatal("the tray never registered")
	}

	conn.Close()
	_, watcher = startWatcher(t)
	select {
	case again := <-watcher:
		if again != item {
			t.Errorf("registered %q again, want %q", again, item)
		}
	case err := <-done:
		t.Fatalf("runTray returned early: %v", err)
	case <-time.After(8 * time.Second):
		t.Fatal("the tray did not register with the restarted watcher")
	}

	// The same watcher must not get the item on every poll.
	select {
	case <-watcher:
		t.Error("registered twice with the same watcher")
	case <-time.After(4 * time.Second):
	}
}
