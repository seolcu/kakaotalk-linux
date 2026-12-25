package main

import "testing"

func TestPortalGlob(t *testing.T) {
	for in, want := range map[string]string{
		"*.*":     "*",
		"*":       "*",
		"*.jpg":   "*.[jJ][pP][gG]",
		"*.MP4":   "*.[mM][pP]4",
		"사진*.png": "사진*.[pP][nN][gG]",
	} {
		if got := portalGlob(in); got != want {
			t.Errorf("portalGlob(%q) = %q, want %q", in, got, want)
		}
	}
}
