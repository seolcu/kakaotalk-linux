package main

import (
	"bufio"
	"fmt"
	"os"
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

func connectBus(t *testing.T) *dbus.Conn {
	t.Helper()
	conn, err := dbus.ConnectSessionBus()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { conn.Close() })
	return conn
}

func ownWatcherName(t *testing.T, conn *dbus.Conn) {
	t.Helper()
	reply, err := conn.RequestName(watcherName, dbus.NameFlagDoNotQueue)
	if err != nil || reply != dbus.RequestNameReplyPrimaryOwner {
		t.Fatalf("RequestName = %v, %v", reply, err)
	}
}

func exportWatcher(t *testing.T, conn *dbus.Conn) fakeWatcher {
	t.Helper()
	watcher := make(fakeWatcher, 16)
	if err := conn.Export(watcher, watcherPath, watcherName); err != nil {
		t.Fatal(err)
	}
	return watcher
}

func startTray(t *testing.T) <-chan error {
	t.Helper()
	// No process has this prefix, so a KakaoTalk running on this PC does not matter.
	t.Setenv("KAKAO_PREFIX", t.TempDir())
	done := make(chan error, 1)
	go func() { done <- runTray() }()
	return done
}

func waitRegistered(t *testing.T, watcher fakeWatcher, done <-chan error) {
	t.Helper()
	want := fmt.Sprintf("org.kde.StatusNotifierItem-%d-1", os.Getpid())
	select {
	case item := <-watcher:
		if item != want {
			t.Fatalf("registered %q, want %q", item, want)
		}
	case err := <-done:
		t.Fatalf("runTray returned early: %v", err)
	case <-time.After(8 * time.Second):
		t.Fatal("the tray did not register with the watcher")
	}
}

// expectNoMore outlasts one poll, which must not register the item again.
func expectNoMore(t *testing.T, watcher fakeWatcher) {
	t.Helper()
	select {
	case <-watcher:
		t.Error("registered twice with the same watcher")
	case <-time.After(3500 * time.Millisecond):
	}
}

// A panel that restarts between two polls loses its items, although the watcher name never looks gone.
func TestTrayRegistersAgainAfterQuickWatcherRestart(t *testing.T) {
	startSessionBus(t)
	conn := connectBus(t)
	watcher := exportWatcher(t, conn)
	ownWatcherName(t, conn)
	done := startTray(t)
	waitRegistered(t, watcher, done)

	conn.Close()
	conn = connectBus(t)
	watcher = exportWatcher(t, conn)
	ownWatcherName(t, conn)
	waitRegistered(t, watcher, done)
	expectNoMore(t, watcher)
}

// Waybar reloads its settings without reconnecting, so the watcher keeps its unique name.
func TestTrayRegistersAgainWhenWatcherRetakesName(t *testing.T) {
	startSessionBus(t)
	conn := connectBus(t)
	watcher := exportWatcher(t, conn)
	ownWatcherName(t, conn)
	done := startTray(t)
	waitRegistered(t, watcher, done)

	if _, err := conn.ReleaseName(watcherName); err != nil {
		t.Fatal(err)
	}
	ownWatcherName(t, conn)
	waitRegistered(t, watcher, done)
	expectNoMore(t, watcher)
}

// A watcher can own the name before its object answers, and no further signal follows.
func TestTrayRetriesUntilWatcherIsReady(t *testing.T) {
	startSessionBus(t)
	conn := connectBus(t)
	ownWatcherName(t, conn)
	done := startTray(t)
	time.Sleep(time.Second)
	watcher := exportWatcher(t, conn)
	waitRegistered(t, watcher, done)
	expectNoMore(t, watcher)
}
