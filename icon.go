package main

import (
	"io"
	"net/http"
)

// The mem brand seal, served at /ui/icon.svg so the UI (and bookmarks or
// install prompts) show the family mark with no build step and no external
// asset. Part of the six-marks-one-seal brand family.
const memIconSVG = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" role="img" aria-label="mem">
  <rect width="64" height="64" rx="14" fill="#0B0A09"/>
  <g transform="translate(32 32) rotate(-6)">
    <path d="M -16 -21 H 12 L 21 -12 V 16 A 5 5 0 0 1 16 21 H -16 A 5 5 0 0 1 -21 16 V -16 A 5 5 0 0 1 -16 -21 Z" fill="#FAF8D0"/>
    <g fill="none" stroke="#0B0A09" stroke-width="3.6" stroke-linecap="butt" stroke-linejoin="miter" stroke-miterlimit="10">
    <path d="M -12 12 V -6 A 6 6 0 0 1 0 -6 V 12 M 0 -6 A 6 6 0 0 1 12 -6 V 12"/>
    </g>
  </g>
</svg>
`

func handleUIIcon(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "image/svg+xml; charset=utf-8")
	w.Header().Set("Cache-Control", "public, max-age=86400")
	io.WriteString(w, memIconSVG)
}
