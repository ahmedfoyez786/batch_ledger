#!/usr/bin/env python3
"""Generate the PWA PNG icons from web/icons/icon.svg.

Binary files cannot be pushed through Muse's GitHub connector, so the
PNG icons (and sqlite3.wasm, see README) are generated at build time
instead of being committed.

Usage: pip install cairosvg && python3 tool/generate_icons.py
"""
import pathlib

import cairosvg

ROOT = pathlib.Path(__file__).resolve().parent.parent
SVG = ROOT / "web" / "icons" / "icon.svg"

TARGETS = {
    "web/icons/Icon-512.png": 512,
    "web/icons/Icon-maskable-512.png": 512,
    "web/icons/Icon-192.png": 192,
    "web/icons/Icon-maskable-192.png": 192,
    "web/icons/apple-touch-icon.png": 180,
    "web/favicon.png": 32,
}

for relative, size in TARGETS.items():
    out = ROOT / relative
    cairosvg.svg2png(
        url=str(SVG), write_to=str(out), output_width=size, output_height=size
    )
    print(f"created {relative} ({size}x{size})")
