package main

import (
	"bytes"
	"encoding/binary"
	"fmt"
	"image"
	"image/color"
	imagepng "image/png"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"
)

const audioDeviceLimit = 64

var (
	// Match full Wine .reg sections line-by-line until the next section header at column 0,
	// so brackets inside device names or values never cut a match short.
	audioSection    = regexp.MustCompile(`(?im)^\[Software\\\\Wine\\\\Drivers\\\\winepulse\.drv\\\\devices(?:\\\\|\])[^\r\n]*(?:\r?\n(?:[^\[\r\n][^\r\n]*)?)*`)
	policySection   = regexp.MustCompile(`(?im)^\[Software\\\\Microsoft\\\\Windows\\\\CurrentVersion\\\\Policies\\\\Explorer\][^\r\n]*(?:\r?\n(?:[^\[\r\n][^\r\n]*)?)*`)
	fontLinkSection = regexp.MustCompile(`(?im)^\[Software\\\\Microsoft\\\\Windows NT\\\\CurrentVersion\\\\FontLink\\\\SystemLink\][^\r\n]*(?:\r?\n(?:[^\[\r\n][^\r\n]*)?)*`)
	fontLinkValue   = regexp.MustCompile(`(?im)^("[^"\r\n]+"=str\(7\):")((?:[^"\\\r\n]|\\.)*)"(\r?)$`)
)

func regEOL(data []byte) string {
	if bytes.Contains(data, []byte("\r\n")) {
		return "\r\n"
	}
	return "\n"
}

// hasRegValue reports whether section already defines a value named name (case-insensitively).
func hasRegValue(section []byte, name string) bool {
	quoted := `"` + name + `"`
	for _, line := range bytes.Split(section, []byte("\n")) {
		line = bytes.TrimSuffix(line, []byte("\r"))
		if eq := bytes.IndexByte(line, '='); eq > 0 && strings.EqualFold(string(line[:eq]), quoted) {
			return true
		}
	}
	return false
}

// preparePrefix runs while Wine is stopped. Wine keeps every audio device it has ever seen and
// scans the list once per device. On a shared network with AirPlay discovery, this grew to about
// 1,950 entries and stalled login for minutes. It also hides Wine's tray, whose popup menu does
// not close under Wayland.
func preparePrefix(prefix string) error {
	path := filepath.Join(prefix, "user.reg")
	data, err := os.ReadFile(path)
	if os.IsNotExist(err) {
		return linkEmojiFont(prefix)
	}
	if err != nil {
		return err
	}
	eol := regEOL(data)
	out := data
	if n := len(audioSection.FindAll(data, -1)); n > audioDeviceLimit {
		out = audioSection.ReplaceAll(out, nil)
		fmt.Printf("audio_devices_pruned=%d\n", n)
	}
	const policy = `[Software\\Microsoft\\Windows\\CurrentVersion\\Policies\\Explorer]`
	if loc := policySection.FindIndex(out); loc != nil {
		if !hasRegValue(out[loc[0]:loc[1]], "NoTrayItemsDisplay") {
			pos := loc[0]
			for lineIdx := 0; pos < loc[1]; lineIdx++ {
				if lineIdx > 0 && out[pos] != '#' {
					break
				}
				nl := bytes.IndexByte(out[pos:loc[1]], '\n')
				if nl < 0 {
					pos = loc[1]
					break
				}
				pos += nl + 1
			}
			var buf bytes.Buffer
			buf.Grow(len(out) + 64)
			buf.Write(out[:pos])
			if pos > loc[0] && out[pos-1] != '\n' {
				buf.WriteString(eol)
			}
			buf.WriteString("\"NoTrayItemsDisplay\"=dword:00000001")
			buf.WriteString(eol)
			buf.Write(out[pos:])
			out = buf.Bytes()
		}
	} else {
		trimmed := bytes.TrimRight(out, "\r\n")
		var buf bytes.Buffer
		buf.Grow(len(trimmed) + 128)
		if len(trimmed) > 0 {
			buf.Write(trimmed)
			buf.WriteString(eol)
			buf.WriteString(eol)
		}
		fmt.Fprintf(&buf, "%s %d%s\"NoTrayItemsDisplay\"=dword:00000001%s", policy, time.Now().Unix(), eol, eol)
		out = buf.Bytes()
	}
	if !bytes.Equal(out, data) {
		if err := os.WriteFile(path+".tmp", out, 0o644); err != nil {
			return err
		}
		if err := os.Rename(path+".tmp", path); err != nil {
			return err
		}
	}
	return linkEmojiFont(prefix)
}

const emojiLink = `NOTOEMOJI-REGULAR.TTF,Noto Emoji\0`

func endsWithNulEscape(b []byte) bool {
	if len(b) < 2 || b[len(b)-1] != '0' {
		return false
	}
	slashes := 0
	for i := len(b) - 2; i >= 0 && b[i] == '\\'; i-- {
		slashes++
	}
	return slashes%2 == 1
}

func appendEmojiLink(line []byte) []byte {
	m := fontLinkValue.FindSubmatch(line)
	prefix, val, cr := m[1], m[2], m[3]
	for endsWithNulEscape(val) {
		val = val[:len(val)-2]
	}
	sep := ""
	if len(val) > 0 {
		sep = `\0`
	}
	out := make([]byte, 0, len(prefix)+len(val)+len(sep)+len(emojiLink)+1+len(cr))
	out = append(out, prefix...)
	out = append(out, val...)
	out = append(out, sep...)
	out = append(out, emojiLink...)
	out = append(out, '"')
	return append(out, cr...)
}

// linkEmojiFont makes Noto Emoji a fallback for the fonts KakaoTalk uses. Wine's GDI cannot draw
// colour fonts, so emoji are monochrome. Above the BMP, this needs the patched win32u.so.
func linkEmojiFont(prefix string) error {
	path := filepath.Join(prefix, "system.reg")
	data, err := os.ReadFile(path)
	if os.IsNotExist(err) {
		return nil
	}
	if err != nil {
		return err
	}
	loc := fontLinkSection.FindIndex(data)
	if loc == nil {
		return nil
	}
	section := data[loc[0]:loc[1]]
	if bytes.Contains(bytes.ToLower(section), []byte("noto emoji")) {
		return nil
	}
	eol := regEOL(data)
	trimmed := bytes.TrimRight(section, "\r\n")
	trailing := section[len(trimmed):]
	if len(trailing) == 0 {
		trailing = []byte(eol)
	}
	updated := fontLinkValue.ReplaceAllFunc(trimmed, appendEmojiLink)
	updated = updated[:len(updated):len(updated)]
	for _, name := range []string{"Malgun Gothic", "맑은 고딕", "Noto Sans CJK KR", "Tahoma", "Segoe UI", "System"} {
		if !hasRegValue(updated, name) {
			updated = append(updated, []byte(eol+"\""+name+`"=str(7):"`+emojiLink+`"`)...)
		}
	}
	if bytes.Equal(updated, trimmed) && bytes.Equal(trailing, section[len(trimmed):]) {
		return nil
	}
	var out bytes.Buffer
	out.Grow(len(data) - len(section) + len(updated) + len(trailing))
	out.Write(data[:loc[0]])
	out.Write(updated)
	out.Write(trailing)
	out.Write(data[loc[1]:])
	if err := os.WriteFile(path+".tmp", out.Bytes(), 0o644); err != nil {
		return err
	}
	return os.Rename(path+".tmp", path)
}

// extractIcon saves the largest icon in a PE file's resources as a PNG.
func extractIcon(exe, png string) (err error) {
	defer func() {
		if recover() != nil {
			err = fmt.Errorf("cannot read icon from %s", exe)
		}
	}()
	d, err := os.ReadFile(exe)
	if err != nil {
		return err
	}
	u16 := func(o int) int { return int(binary.LittleEndian.Uint16(d[o:])) }
	u32 := func(o int) int { return int(binary.LittleEndian.Uint32(d[o:])) }
	pe := u32(0x3c)
	sections, optional := u16(pe+6), u16(pe+20)
	rva := u32(pe + 24 + 112 + 8*2)
	offset := func(r int) int {
		for i := 0; i < sections; i++ {
			s := pe + 24 + optional + 40*i
			vs, va, rs, rp := u32(s+8), u32(s+12), u32(s+16), u32(s+20)
			if vs < rs {
				vs = rs
			}
			if va <= r && r < va+vs {
				return r - va + rp
			}
		}
		return -1
	}
	base := offset(rva)
	if base < 0 {
		return fmt.Errorf("no resources in %s", exe)
	}
	var best []byte
	var walk func(dir, depth int, wanted bool)
	walk = func(dir, depth int, wanted bool) {
		n := u16(base+dir+12) + u16(base+dir+14)
		for i := 0; i < n; i++ {
			e := base + dir + 16 + 8*i
			name, target := u32(e), u32(e+4)
			if target&0x80000000 != 0 {
				if depth > 0 || name == 3 { // RT_ICON at the top level
					walk(target&0x7fffffff, depth+1, true)
				}
				continue
			}
			if !wanted {
				continue
			}
			o := offset(u32(base + target))
			size := u32(base + target + 4)
			if o >= 0 && o+size <= len(d) && size > len(best) {
				best = d[o : o+size]
			}
		}
	}
	walk(0, 0, false)
	if best == nil {
		return fmt.Errorf("no icon in %s", exe)
	}
	if bytes.HasPrefix(best, []byte("\x89PNG")) {
		return os.WriteFile(png, best, 0o644)
	}
	// A 32-bit DIB: BGRA rows from the bottom up, with height doubled for the AND mask.
	size := int(binary.LittleEndian.Uint32(best))
	w := int(binary.LittleEndian.Uint32(best[4:]))
	h := int(binary.LittleEndian.Uint32(best[8:])) / 2
	if binary.LittleEndian.Uint16(best[14:]) != 32 || size+w*h*4 > len(best) {
		return fmt.Errorf("unsupported icon format in %s", exe)
	}
	img := image.NewNRGBA(image.Rect(0, 0, w, h))
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			p := best[size+(h-1-y)*w*4+x*4:]
			img.SetNRGBA(x, y, color.NRGBA{p[2], p[1], p[0], p[3]})
		}
	}
	f, err := os.Create(png)
	if err != nil {
		return err
	}
	defer f.Close()
	return imagepng.Encode(f, img)
}
