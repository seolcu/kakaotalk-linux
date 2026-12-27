package main

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestPreparePrefixPrunesAudioDevicesWithBrackets(t *testing.T) {
	dir := t.TempDir()
	var b strings.Builder
	b.WriteString("WINE REGISTRY Version 2\n\n")
	b.WriteString("[Software\\\\Before] 1700000000\n\"keep\"=\"before\"\n\n")
	b.WriteString("[Software\\\\Wine\\\\Drivers\\\\winepulse.drv\\\\devices_other] 1700000000\n\"keep\"=\"other\"\n\n")
	b.WriteString("[Software\\\\Wine\\\\Drivers\\\\winepulse.drv\\\\devices\\\\0,alsa_output.pci.analog-stereo] 1700000000\n")
	b.WriteString("#time=1db2f3a12345678\n")
	b.WriteString("\"FriendlyName\"=\"Built-in Audio [Analog Stereo]\"\n")
	b.WriteString("\"guid\"=hex:01,02,03\n\n")
	b.WriteString("[Software\\\\Wine\\\\Drivers\\\\winepulse.drv\\\\devices\\\\1,raop_sink.Mac.[fe80::1].7000] 1700000000\n")
	b.WriteString("#time=1db2f3a12345679\n")
	b.WriteString("\"FriendlyName\"=\"AirPlay [Living Room]\"\n")
	b.WriteString("\"guid\"=hex:04,05,06\n\n")
	for i := 2; i <= audioDeviceLimit+2; i++ {
		fmt.Fprintf(&b, "[Software\\\\Wine\\\\Drivers\\\\winepulse.drv\\\\devices\\\\%d,sink-%d] 1700000000\n\"guid\"=hex:00\n\n", i, i)
	}
	b.WriteString("[Software\\\\After] 1700000000\n\"keep\"=\"after\"\n")

	userReg := filepath.Join(dir, "user.reg")
	if err := os.WriteFile(userReg, []byte(b.String()), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := preparePrefix(dir); err != nil {
		t.Fatalf("preparePrefix: %v", err)
	}
	gotBytes, err := os.ReadFile(userReg)
	if err != nil {
		t.Fatal(err)
	}
	got := string(gotBytes)
	for _, unwanted := range []string{
		`winepulse.drv\\devices\\`,
		`[Analog Stereo]`,
		`"guid"=hex:01,02,03`,
		`[Living Room]`,
		`"guid"=hex:04,05,06`,
		`fe80::1`,
	} {
		if strings.Contains(got, unwanted) {
			t.Errorf("pruned user.reg still contains %q:\n%s", unwanted, got)
		}
	}
	for _, wanted := range []string{
		"[Software\\\\Before] 1700000000\n\"keep\"=\"before\"",
		"[Software\\\\Wine\\\\Drivers\\\\winepulse.drv\\\\devices_other] 1700000000\n\"keep\"=\"other\"",
		"[Software\\\\After] 1700000000\n\"keep\"=\"after\"",
		`"NoTrayItemsDisplay"=dword:00000001`,
	} {
		if !strings.Contains(got, wanted) {
			t.Errorf("pruned user.reg missing %q:\n%s", wanted, got)
		}
	}
}

func TestPreparePrefixAudioDevicesBelowLimitKept(t *testing.T) {
	dir := t.TempDir()
	content := "WINE REGISTRY Version 2\n\n" +
		"[Software\\\\Wine\\\\Drivers\\\\winepulse.drv\\\\devices\\\\0,sink-0] 1700000000\n" +
		"\"FriendlyName\"=\"Built-in Audio [Analog Stereo]\"\n\n" +
		"[Software\\\\Microsoft\\\\Windows\\\\CurrentVersion\\\\Policies\\\\Explorer] 1700000000\n" +
		"\"NoTrayItemsDisplay\"=dword:00000001\n"
	userReg := filepath.Join(dir, "user.reg")
	if err := os.WriteFile(userReg, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := preparePrefix(dir); err != nil {
		t.Fatalf("preparePrefix: %v", err)
	}
	got, err := os.ReadFile(userReg)
	if err != nil {
		t.Fatal(err)
	}
	if string(got) != content {
		t.Errorf("user.reg modified when below limit:\ngot:\n%s\nwant:\n%s", got, content)
	}
}

func TestPreparePrefixNoTrayItemsDisplay(t *testing.T) {
	t.Run("ExistingSectionNoTrailingNewline", func(t *testing.T) {
		dir := t.TempDir()
		content := "[Software\\\\Example] 1700000000\n\"a\"=\"b\"\n\n[Software\\\\Microsoft\\\\Windows\\\\CurrentVersion\\\\Policies\\\\Explorer] 1700000000"
		userReg := filepath.Join(dir, "user.reg")
		if err := os.WriteFile(userReg, []byte(content), 0o644); err != nil {
			t.Fatal(err)
		}
		if err := preparePrefix(dir); err != nil {
			t.Fatalf("preparePrefix: %v", err)
		}
		got, err := os.ReadFile(userReg)
		if err != nil {
			t.Fatal(err)
		}
		want := "[Software\\\\Example] 1700000000\n\"a\"=\"b\"\n\n" +
			"[Software\\\\Microsoft\\\\Windows\\\\CurrentVersion\\\\Policies\\\\Explorer] 1700000000\n" +
			"\"NoTrayItemsDisplay\"=dword:00000001\n"
		if string(got) != want {
			t.Errorf("got:\n%q\nwant:\n%q", string(got), want)
		}
	})

	t.Run("ExistingSectionWithMetadata", func(t *testing.T) {
		dir := t.TempDir()
		content := "[Software\\\\Microsoft\\\\Windows\\\\CurrentVersion\\\\Policies\\\\Explorer] 1700000000\n" +
			"#time=1db2f3a12345678\n" +
			"\"Other\"=dword:00000001\n"
		userReg := filepath.Join(dir, "user.reg")
		if err := os.WriteFile(userReg, []byte(content), 0o644); err != nil {
			t.Fatal(err)
		}
		if err := preparePrefix(dir); err != nil {
			t.Fatalf("preparePrefix: %v", err)
		}
		got, err := os.ReadFile(userReg)
		if err != nil {
			t.Fatal(err)
		}
		want := "[Software\\\\Microsoft\\\\Windows\\\\CurrentVersion\\\\Policies\\\\Explorer] 1700000000\n" +
			"#time=1db2f3a12345678\n" +
			"\"NoTrayItemsDisplay\"=dword:00000001\n" +
			"\"Other\"=dword:00000001\n"
		if string(got) != want {
			t.Errorf("got:\n%s\nwant:\n%s", string(got), want)
		}

		// Idempotency check.
		if err := preparePrefix(dir); err != nil {
			t.Fatalf("second preparePrefix: %v", err)
		}
		got2, err := os.ReadFile(userReg)
		if err != nil {
			t.Fatal(err)
		}
		if string(got2) != want {
			t.Errorf("not idempotent:\ngot:\n%s\nwant:\n%s", string(got2), want)
		}
	})

	t.Run("HeaderSubstringInValueIgnored", func(t *testing.T) {
		dir := t.TempDir()
		content := "[Software\\\\History] 1700000000\n" +
			"\"last\"=\"[Software\\\\Microsoft\\\\Windows\\\\CurrentVersion\\\\Policies\\\\Explorer]\"\n"
		userReg := filepath.Join(dir, "user.reg")
		if err := os.WriteFile(userReg, []byte(content), 0o644); err != nil {
			t.Fatal(err)
		}
		if err := preparePrefix(dir); err != nil {
			t.Fatalf("preparePrefix: %v", err)
		}
		gotBytes, err := os.ReadFile(userReg)
		if err != nil {
			t.Fatal(err)
		}
		got := string(gotBytes)
		if !strings.HasPrefix(got, content+"\n[Software\\\\Microsoft\\\\Windows\\\\CurrentVersion\\\\Policies\\\\Explorer] ") {
			t.Errorf("expected new policy section appended, got:\n%s", got)
		}
		if !strings.HasSuffix(got, "\"NoTrayItemsDisplay\"=dword:00000001\n") {
			t.Errorf("expected NoTrayItemsDisplay at end, got:\n%s", got)
		}
	})
}

func TestLinkEmojiFont(t *testing.T) {
	t.Run("MiddleSection", func(t *testing.T) {
		dir := t.TempDir()
		content := "[Software\\\\Before] 1700000000\n\"a\"=\"b\"\n\n" +
			"[Software\\\\Microsoft\\\\Windows NT\\\\CurrentVersion\\\\FontLink\\\\SystemLink] 1700000000\n" +
			"#time=1db2f3a12345678\n" +
			"\"Tahoma\"=str(7):\"seguisym.ttf,Segoe UI Symbol\\0\"\n\n" +
			"[Software\\\\After] 1700000000\n\"c\"=\"d\"\n"
		sysReg := filepath.Join(dir, "system.reg")
		if err := os.WriteFile(sysReg, []byte(content), 0o644); err != nil {
			t.Fatal(err)
		}
		if err := linkEmojiFont(dir); err != nil {
			t.Fatalf("linkEmojiFont: %v", err)
		}
		gotBytes, err := os.ReadFile(sysReg)
		if err != nil {
			t.Fatal(err)
		}
		got := string(gotBytes)
		want := "[Software\\\\Before] 1700000000\n\"a\"=\"b\"\n\n" +
			"[Software\\\\Microsoft\\\\Windows NT\\\\CurrentVersion\\\\FontLink\\\\SystemLink] 1700000000\n" +
			"#time=1db2f3a12345678\n" +
			"\"Tahoma\"=str(7):\"seguisym.ttf,Segoe UI Symbol\\0NOTOEMOJI-REGULAR.TTF,Noto Emoji\\0\"\n" +
			"\"Malgun Gothic\"=str(7):\"NOTOEMOJI-REGULAR.TTF,Noto Emoji\\0\"\n" +
			"\"맑은 고딕\"=str(7):\"NOTOEMOJI-REGULAR.TTF,Noto Emoji\\0\"\n" +
			"\"Noto Sans CJK KR\"=str(7):\"NOTOEMOJI-REGULAR.TTF,Noto Emoji\\0\"\n" +
			"\"Segoe UI\"=str(7):\"NOTOEMOJI-REGULAR.TTF,Noto Emoji\\0\"\n" +
			"\"System\"=str(7):\"NOTOEMOJI-REGULAR.TTF,Noto Emoji\\0\"\n\n" +
			"[Software\\\\After] 1700000000\n\"c\"=\"d\"\n"
		if got != want {
			t.Errorf("got:\n%s\nwant:\n%s", got, want)
		}

		// Idempotency check.
		if err := linkEmojiFont(dir); err != nil {
			t.Fatalf("second linkEmojiFont: %v", err)
		}
		got2, err := os.ReadFile(sysReg)
		if err != nil {
			t.Fatal(err)
		}
		if string(got2) != want {
			t.Errorf("not idempotent:\ngot:\n%s\nwant:\n%s", string(got2), want)
		}
	})

	for _, tc := range []struct {
		name    string
		content string
	}{
		{
			name: "LastSectionSingleNewline",
			content: "[Software\\\\Microsoft\\\\Windows NT\\\\CurrentVersion\\\\FontLink\\\\SystemLink] 1700000000\n" +
				"\"Tahoma\"=str(7):\"seguisym.ttf,Segoe UI Symbol\\0\"\n",
		},
		{
			name: "LastSectionNoTrailingNewline",
			content: "[Software\\\\Microsoft\\\\Windows NT\\\\CurrentVersion\\\\FontLink\\\\SystemLink] 1700000000\n" +
				"\"Tahoma\"=str(7):\"seguisym.ttf,Segoe UI Symbol\\0\"",
		},
		{
			name: "EmptySectionAtEOF",
			content: "[Software\\\\Microsoft\\\\Windows NT\\\\CurrentVersion\\\\FontLink\\\\SystemLink] 1700000000\n" +
				"#time=1db2f3a12345678\n",
		},
	} {
		t.Run(tc.name, func(t *testing.T) {
			dir := t.TempDir()
			sysReg := filepath.Join(dir, "system.reg")
			if err := os.WriteFile(sysReg, []byte(tc.content), 0o644); err != nil {
				t.Fatal(err)
			}
			if err := linkEmojiFont(dir); err != nil {
				t.Fatalf("linkEmojiFont: %v", err)
			}
			gotBytes, err := os.ReadFile(sysReg)
			if err != nil {
				t.Fatal(err)
			}
			got := string(gotBytes)
			for _, font := range []string{"Malgun Gothic", "맑은 고딕", "Noto Sans CJK KR", "Tahoma", "Segoe UI", "System"} {
				if !strings.Contains(got, `"`+font+`"=str(7):`) {
					t.Errorf("missing font %q in:\n%s", font, got)
				}
			}
			if !strings.Contains(got, "NOTOEMOJI-REGULAR.TTF,Noto Emoji\\0") {
				t.Errorf("missing Noto Emoji entry in:\n%s", got)
			}
			if !strings.HasSuffix(got, "\n") {
				t.Errorf("expected trailing newline in:\n%q", got)
			}
		})
	}

	t.Run("ExistingValuesNulSeparators", func(t *testing.T) {
		dir := t.TempDir()
		content := "[Software\\\\Microsoft\\\\Windows NT\\\\CurrentVersion\\\\FontLink\\\\SystemLink] 1700000000\n" +
			"\"Tahoma\"=str(7):\"malgun.ttf,Malgun Gothic\"\n" +
			"\"Segoe UI\"=str(7):\"\"\n" +
			"\"System\"=str(7):\"foo\\\\0\"\n\n" +
			"[Software\\\\After] 1700000000\n"
		sysReg := filepath.Join(dir, "system.reg")
		if err := os.WriteFile(sysReg, []byte(content), 0o644); err != nil {
			t.Fatal(err)
		}
		if err := linkEmojiFont(dir); err != nil {
			t.Fatalf("linkEmojiFont: %v", err)
		}
		gotBytes, err := os.ReadFile(sysReg)
		if err != nil {
			t.Fatal(err)
		}
		got := string(gotBytes)
		for _, wantLine := range []string{
			`"Tahoma"=str(7):"malgun.ttf,Malgun Gothic\0NOTOEMOJI-REGULAR.TTF,Noto Emoji\0"`,
			`"Segoe UI"=str(7):"NOTOEMOJI-REGULAR.TTF,Noto Emoji\0"`,
			`"System"=str(7):"foo\\0\0NOTOEMOJI-REGULAR.TTF,Noto Emoji\0"`,
		} {
			if !strings.Contains(got, wantLine) {
				t.Errorf("expected line %s in:\n%s", wantLine, got)
			}
		}
	})

	t.Run("PreparePrefixWithoutUserRegStillLinksSystemReg", func(t *testing.T) {
		dir := t.TempDir()
		content := "[Software\\\\Microsoft\\\\Windows NT\\\\CurrentVersion\\\\FontLink\\\\SystemLink] 1700000000\n" +
			"\"Tahoma\"=str(7):\"seguisym.ttf,Segoe UI Symbol\\0\"\n"
		sysReg := filepath.Join(dir, "system.reg")
		if err := os.WriteFile(sysReg, []byte(content), 0o644); err != nil {
			t.Fatal(err)
		}
		if err := preparePrefix(dir); err != nil {
			t.Fatalf("preparePrefix: %v", err)
		}
		gotBytes, err := os.ReadFile(sysReg)
		if err != nil {
			t.Fatal(err)
		}
		if !strings.Contains(string(gotBytes), "Noto Emoji") {
			t.Errorf("expected Noto Emoji linked even without user.reg, got:\n%s", string(gotBytes))
		}
	})

	t.Run("EmptyPrefixDirNoError", func(t *testing.T) {
		if err := preparePrefix(t.TempDir()); err != nil {
			t.Fatalf("preparePrefix on empty dir: %v", err)
		}
	})
}
