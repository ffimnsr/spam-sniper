#!/usr/bin/env python3
"""
Generate App Store submission images for SpamSniper.

Reads raw simulator/device captures from screenshots/iphone/ and screenshots/ipad/
and renders themed App Store Connect artwork into store-submissions/:
  - store-submissions/iphone/          (1206 x 2622 px, 6 slides with 2 diagonal spans)
  - store-submissions/ipad/            (2064 x 2752 px, 6 slides with 2 diagonal spans)
  - store-submissions/header/          (5244 x 2950 px, 3840 x 1646 px)
  - store-submissions/search-results/  (5244 x 2950 px, 3840 x 2560 px, 1920 x 1280 px)

Apple App Store Connect Supported Dimensions Reference:
  - iPhone App Previews:     1920 x 886 px, 886 x 1920 px
  - iPhone App Screenshots:  2556 x 1179 px, 1179 x 2556 px, 2622 x 1206 px, 1206 x 2622 px
  - iPad App Previews:       1600 x 1200 px, 1200 x 1600 px
  - iPad App Screenshots:    2732 x 2048 px, 2048 x 2732 px, 2752 x 2064 px, 2064 x 2752 px
  - Header Image:            5244 x 2950 px, 3840 x 1646 px
  - Search Results Image:    5244 x 2950 px, 3840 x 2560 px, 1920 x 1280 px

Requirements:
  - Google Chrome (macOS /Applications/Google Chrome.app)
  - Pillow (in .venv or system Python)
"""

from __future__ import annotations

import argparse
import html
import subprocess
import sys
import tempfile
from pathlib import Path
from PIL import Image

REPO_ROOT = Path(__file__).resolve().parent.parent
SCREENSHOTS_DIR = REPO_ROOT / "screenshots"
OUTPUT_DIR = REPO_ROOT / "store-submissions"
APP_ICON_PATH = (
    REPO_ROOT
    / "SpamSniper"
    / "SpamSniper"
    / "Assets.xcassets"
    / "AppIcon.appiconset"
    / "dark.jpg"
)
CHROME_BIN = Path("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")

# Official Apple App Store Connect supported dimensions (px)
APPLE_GUIDELINE_DIMENSIONS = {
    "iphone_app_previews": [(1920, 886), (886, 1920)],
    "iphone_app_screenshots": [(2556, 1179), (1179, 2556), (2622, 1206), (1206, 2622)],
    "ipad_app_previews": [(1600, 1200), (1200, 1600)],
    "ipad_app_screenshots": [(2732, 2048), (2048, 2732), (2752, 2064), (2064, 2752)],
    "header_images": [(5244, 2950), (3840, 1646)],
    "search_results_images": [(5244, 2950), (3840, 2560), (1920, 1280)],
}

# Active screenshot render targets (rendered at 2x from exact integer logical CSS sizes)
DEVICES = {
    "iphone": {
        "logical_w": 603,
        "logical_h": 1311,
        "scale": 2,  # -> 1206 x 2622 px (Apple iPhone screenshot guideline)
        "src_dir": SCREENSHOTS_DIR / "iphone",
        "out_dir": OUTPUT_DIR / "iphone",
    },
    "ipad": {
        "logical_w": 1032,
        "logical_h": 1376,
        "scale": 2,  # -> 2064 x 2752 px (Apple iPad screenshot guideline)
        "src_dir": SCREENSHOTS_DIR / "ipad",
        "out_dir": OUTPUT_DIR / "ipad",
    },
}


def file_uri(path: Path) -> str:
    return path.resolve().as_uri()


def shared_css() -> str:
    """Exact SpamSniper dark theme tokens derived from ContentViewTheme.swift."""
    return """
:root {
  --page-bg-1: #050812;
  --page-bg-2: #0D1421;
  --page-bg-3: #141A2E;

  --hero-1: #0D142E;
  --hero-2: #0D455C;
  --hero-3: #36296B;

  --tint: #7AEBF0;
  --tint-soft: rgba(122, 235, 240, 0.16);
  --tint-border: rgba(122, 235, 240, 0.38);

  --success: #6BEBA8;
  --success-soft: rgba(107, 235, 168, 0.16);
  --success-border: rgba(107, 235, 168, 0.38);

  --warning: #FFA16B;
  --warning-soft: rgba(255, 161, 107, 0.16);
  --warning-border: rgba(255, 161, 107, 0.38);

  --btn-1: #1AA8B8;
  --btn-2: #57DBE0;

  --glow-cyan: rgba(26, 184, 204, 0.40);
  --glow-violet: rgba(140, 89, 255, 0.27);

  --text-primary: #FFFFFF;
  --text-secondary: rgba(255, 255, 255, 0.74);
  --text-tertiary: rgba(255, 255, 255, 0.52);

  --glass-bg: rgba(18, 25, 42, 0.62);
  --glass-border: rgba(255, 255, 255, 0.20);
}

* {
  box-sizing: border-box;
  margin: 0;
  padding: 0;
}

html, body {
  width: 100%;
  height: 100%;
  overflow: hidden;
  background: var(--page-bg-1);
  font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "SF Pro Text", "Helvetica Neue", sans-serif;
  color: var(--text-primary);
  -webkit-font-smoothing: antialiased;
  text-rendering: geometricPrecision;
}

.canvas {
  position: relative;
  overflow: hidden;
  background: linear-gradient(155deg, var(--page-bg-1) 0%, var(--page-bg-2) 48%, var(--page-bg-3) 100%);
}

/* Subtle tactical dot grid */
.grid-overlay {
  position: absolute;
  inset: 0;
  background-image: radial-gradient(rgba(122, 235, 240, 0.16) 1px, transparent 1px);
  background-size: 28px 28px;
  opacity: 0.20;
  mask-image: radial-gradient(ellipse 85% 75% at 50% 42%, black 25%, transparent 90%);
  -webkit-mask-image: radial-gradient(ellipse 85% 75% at 50% 42%, black 25%, transparent 90%);
  pointer-events: none;
}

/* Ambient glow orbs matching ContentView+Presentation.swift */
.glow {
  position: absolute;
  border-radius: 50%;
  filter: blur(90px);
  pointer-events: none;
}

.glow-cyan {
  background: radial-gradient(circle, var(--glow-cyan) 0%, rgba(13, 69, 92, 0.16) 50%, transparent 74%);
}

.glow-violet {
  background: radial-gradient(circle, var(--glow-violet) 0%, rgba(54, 41, 107, 0.16) 50%, transparent 74%);
}

/* Subtle diagonal light sweep bridging panoramic pairs */
.diagonal-beam {
  position: absolute;
  pointer-events: none;
  background: linear-gradient(
    90deg,
    transparent 0%,
    rgba(122, 235, 240, 0.09) 28%,
    rgba(107, 235, 168, 0.07) 52%,
    rgba(140, 89, 255, 0.10) 76%,
    transparent 100%
  );
  filter: blur(36px);
}

/* Sniper reticle SVG backdrop */
.reticle-layer {
  position: absolute;
  inset: 0;
  pointer-events: none;
}

/* Typography & Badges */
.brand-row {
  display: inline-flex;
  align-items: center;
  gap: 14px;
  margin-bottom: 18px;
}

.app-icon {
  width: 48px;
  height: 48px;
  border-radius: 12px;
  object-fit: cover;
  border: 1px solid rgba(255, 255, 255, 0.22);
  box-shadow: 0 10px 26px rgba(0, 0, 0, 0.45), 0 0 24px rgba(122, 235, 240, 0.22);
}

.brand-meta {
  display: flex;
  flex-direction: column;
  gap: 2px;
}

.brand-name {
  font-size: 20px;
  font-weight: 800;
  letter-spacing: -0.02em;
  color: #FFFFFF;
  line-height: 1.1;
}

.brand-tag {
  font-size: 11px;
  font-weight: 700;
  letter-spacing: 0.10em;
  text-transform: uppercase;
  color: var(--success);
}

.pill {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  padding: 7px 15px;
  border-radius: 999px;
  font-size: 12px;
  font-weight: 700;
  letter-spacing: 0.09em;
  text-transform: uppercase;
  margin-bottom: 16px;
  backdrop-filter: blur(16px);
  -webkit-backdrop-filter: blur(16px);
}

.pill-cyan {
  background: var(--tint-soft);
  border: 1px solid var(--tint-border);
  color: var(--tint);
}

.pill-success {
  background: var(--success-soft);
  border: 1px solid var(--success-border);
  color: var(--success);
}

.pill-dot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  background: currentColor;
  box-shadow: 0 0 10px currentColor;
}

.headline {
  font-weight: 850;
  letter-spacing: -0.034em;
  line-height: 1.05;
  color: #FFFFFF;
}

.headline .accent {
  background: linear-gradient(95deg, #7AEBF0 0%, #6BEBA8 100%);
  -webkit-background-clip: text;
  background-clip: text;
  color: transparent;
}

.headline .accent-violet {
  background: linear-gradient(95deg, #7AEBF0 0%, #A990FF 100%);
  -webkit-background-clip: text;
  background-clip: text;
  color: transparent;
}

.subtitle {
  margin-top: 14px;
  font-weight: 500;
  line-height: 1.38;
  color: var(--text-secondary);
}

/* Floating glass feature chips */
.feature-chips {
  display: flex;
  flex-wrap: wrap;
  gap: 9px;
  margin-top: 20px;
}

.chip {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  padding: 8px 14px;
  border-radius: 13px;
  background: rgba(255, 255, 255, 0.07);
  border: 1px solid rgba(255, 255, 255, 0.17);
  backdrop-filter: blur(18px);
  -webkit-backdrop-filter: blur(18px);
  font-size: 13px;
  font-weight: 600;
  color: rgba(255, 255, 255, 0.90);
  box-shadow: 0 8px 22px rgba(0, 0, 0, 0.25);
}

.chip svg {
  width: 15px;
  height: 15px;
  flex-shrink: 0;
}

/* Realistic iPhone 17 Pro Titanium Frame */
.iphone-wrap {
  position: absolute;
  transform-origin: center center;
}

.iphone-backlight {
  position: absolute;
  inset: 4%;
  border-radius: 18%;
  filter: blur(54px);
  opacity: 0.68;
  pointer-events: none;
}

.iphone-frame {
  position: relative;
  width: 100%;
  aspect-ratio: 1206 / 2622;
  padding: 2.7%;
  border-radius: 14.5% / 6.7%;
  background: linear-gradient(
    142deg,
    #68768c 0%,
    #242c3b 18%,
    #101520 46%,
    #1c2433 74%,
    #526075 94%,
    #7b8aa2 100%
  );
  box-shadow:
    0 34px 90px rgba(0, 0, 0, 0.72),
    0 12px 30px rgba(0, 0, 0, 0.55),
    inset 0 0 0 1.5px rgba(255, 255, 255, 0.26),
    inset 0 0 0 3px rgba(0, 0, 0, 0.55);
}

/* Titanium side buttons */
.iphone-frame::before {
  content: "";
  position: absolute;
  left: -3px;
  top: 18%;
  width: 3px;
  height: 18%;
  border-radius: 2px 0 0 2px;
  background: linear-gradient(180deg, #627086, #283142, #5b687d);
  box-shadow: 0 128px 0 0 #343e52;
}

.iphone-frame::after {
  content: "";
  position: absolute;
  right: -3px;
  top: 24%;
  width: 3px;
  height: 11%;
  border-radius: 0 2px 2px 0;
  background: linear-gradient(180deg, #627086, #283142, #5b687d);
}

.iphone-bezel {
  position: relative;
  width: 100%;
  height: 100%;
  padding: 1.7%;
  border-radius: 12.6% / 5.8%;
  background: #04060a;
  box-shadow: inset 0 0 0 1px rgba(255, 255, 255, 0.08);
}

.iphone-screen {
  position: relative;
  width: 100%;
  height: 100%;
  border-radius: 11.4% / 5.2%;
  overflow: hidden;
  background: #050812;
}

.iphone-screen img {
  display: block;
  width: 100%;
  height: 100%;
  object-fit: cover;
  object-position: top center;
}

.dynamic-island {
  position: absolute;
  top: 1.35%;
  left: 50%;
  transform: translateX(-50%);
  width: 28.5%;
  height: 3.05%;
  border-radius: 999px;
  background: #000000;
  box-shadow: inset 0 0 0 0.8px rgba(255, 255, 255, 0.07);
  z-index: 4;
}

.dynamic-island::after {
  content: "";
  position: absolute;
  right: 11%;
  top: 50%;
  transform: translateY(-50%);
  width: 9px;
  height: 9px;
  border-radius: 50%;
  background: radial-gradient(circle at 35% 35%, #2e4a66 0%, #0d1624 55%, #05080f 100%);
  box-shadow: inset 0 0 0 1px rgba(122, 235, 240, 0.18);
}

.screen-sheen {
  position: absolute;
  inset: 0;
  background: linear-gradient(
    132deg,
    rgba(255, 255, 255, 0.075) 0%,
    rgba(255, 255, 255, 0.02) 24%,
    transparent 44%
  );
  pointer-events: none;
  z-index: 5;
}

/* Realistic iPad Pro 13-inch Space Black Frame */
.ipad-wrap {
  position: absolute;
  transform-origin: center center;
}

.ipad-backlight {
  position: absolute;
  inset: 4%;
  border-radius: 6%;
  filter: blur(60px);
  opacity: 0.64;
  pointer-events: none;
}

.ipad-frame {
  position: relative;
  width: 100%;
  aspect-ratio: 2064 / 2752;
  padding: 2.0%;
  border-radius: 5.2% / 3.9%;
  background: linear-gradient(
    142deg,
    #616e82 0%,
    #1f2633 20%,
    #0f141e 50%,
    #1d2433 78%,
    #525f73 96%,
    #748299 100%
  );
  box-shadow:
    0 36px 96px rgba(0, 0, 0, 0.72),
    0 12px 32px rgba(0, 0, 0, 0.52),
    inset 0 0 0 1.5px rgba(255, 255, 255, 0.24),
    inset 0 0 0 3px rgba(0, 0, 0, 0.55);
}

.ipad-bezel {
  position: relative;
  width: 100%;
  height: 100%;
  padding: 1.5%;
  border-radius: 3.9% / 2.95%;
  background: #04060a;
  box-shadow: inset 0 0 0 1px rgba(255, 255, 255, 0.07);
}

.ipad-camera {
  position: absolute;
  top: 0.55%;
  left: 50%;
  transform: translateX(-50%);
  width: 7px;
  height: 7px;
  border-radius: 50%;
  background: radial-gradient(circle at 35% 35%, #2d4c68 0%, #0c1522 65%, #04070d 100%);
  z-index: 6;
}

.ipad-screen {
  position: relative;
  width: 100%;
  height: 100%;
  border-radius: 2.7% / 2.05%;
  overflow: hidden;
  background: #050812;
}

.ipad-screen img {
  display: block;
  width: 100%;
  height: 100%;
  object-fit: cover;
  object-position: top center;
}
"""


ICON_SHIELD = """<svg viewBox="0 0 24 24" fill="none" stroke="#6BEBA8" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/><path d="m9 12 2 2 4-4"/></svg>"""
ICON_KEY = """<svg viewBox="0 0 24 24" fill="none" stroke="#7AEBF0" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><circle cx="7.5" cy="15.5" r="5.5"/><path d="m21 2-9.6 9.6"/><path d="m15.5 7.5 3 3L22 7l-3-3"/></svg>"""
ICON_USERS = """<svg viewBox="0 0 24 24" fill="none" stroke="#6BEBA8" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="m16 11 2 2 4-4"/></svg>"""
ICON_TAG = """<svg viewBox="0 0 24 24" fill="none" stroke="#7AEBF0" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><path d="M12 2H2v10l9.29 9.29a1 1 0 0 0 1.42 0l8.58-8.58a1 1 0 0 0 0-1.42L12 2Z"/><circle cx="7" cy="7" r="1.5" fill="#7AEBF0"/></svg>"""
ICON_BAN = """<svg viewBox="0 0 24 24" fill="none" stroke="#FFA16B" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="10"/><path d="m4.9 4.9 14.2 14.2"/></svg>"""
ICON_REPO = """<svg viewBox="0 0 24 24" fill="none" stroke="#A990FF" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><ellipse cx="12" cy="5" rx="9" ry="3"/><path d="M3 5v14a9 3 0 0 0 18 0V5"/><path d="M3 12a9 3 0 0 0 18 0"/></svg>"""


def reticle_svg(w: int, h: int, cx: float, cy: float, r_base: float) -> str:
    """Subtle tactical concentric crosshair motif inspired by the SpamSniper icon."""
    r1 = r_base
    r2 = r_base * 1.45
    r3 = r_base * 1.95
    return f"""
<svg class="reticle-layer" viewBox="0 0 {w} {h}" width="{w}" height="{h}" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <linearGradient id="ringGrad" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#7AEBF0" stop-opacity="0.26"/>
      <stop offset="50%" stop-color="#6BEBA8" stop-opacity="0.11"/>
      <stop offset="100%" stop-color="#8C59FF" stop-opacity="0.24"/>
    </linearGradient>
  </defs>
  <g fill="none" stroke="url(#ringGrad)">
    <circle cx="{cx}" cy="{cy}" r="{r1}" stroke-width="1.2" opacity="0.58"/>
    <circle cx="{cx}" cy="{cy}" r="{r2}" stroke-width="1.2" stroke-dasharray="10 14" opacity="0.50"/>
    <circle cx="{cx}" cy="{cy}" r="{r3}" stroke-width="1" opacity="0.34"/>
    <line x1="{cx - r3 - 40}" y1="{cy}" x2="{cx - r1 + 30}" y2="{cy}" stroke-width="1" opacity="0.36"/>
    <line x1="{cx + r1 - 30}" y1="{cy}" x2="{cx + r3 + 40}" y2="{cy}" stroke-width="1" opacity="0.36"/>
    <line x1="{cx}" y1="{cy - r3 - 40}" x2="{cx}" y2="{cy - r1 + 30}" stroke-width="1" opacity="0.36"/>
    <line x1="{cx}" y1="{cy + r1 - 30}" x2="{cx}" y2="{cy + r3 + 40}" stroke-width="1" opacity="0.36"/>
  </g>
</svg>
"""


def phone_markup(src: Path, style: str, backlight: str, extra_class: str = "") -> str:
    return f"""
<div class="iphone-wrap {extra_class}" style="{style}">
  <div class="iphone-backlight" style="background:{backlight};"></div>
  <div class="iphone-frame">
    <div class="iphone-bezel">
      <div class="iphone-screen">
        <div class="dynamic-island"></div>
        <img src="{html.escape(file_uri(src))}" alt="" />
        <div class="screen-sheen"></div>
      </div>
    </div>
  </div>
</div>
"""


def ipad_markup(src: Path, style: str, backlight: str, extra_class: str = "") -> str:
    return f"""
<div class="ipad-wrap {extra_class}" style="{style}">
  <div class="ipad-backlight" style="background:{backlight};"></div>
  <div class="ipad-frame">
    <div class="ipad-bezel">
      <div class="ipad-camera"></div>
      <div class="ipad-screen">
        <img src="{html.escape(file_uri(src))}" alt="" />
        <div class="screen-sheen"></div>
      </div>
    </div>
  </div>
</div>
"""


def wrap_doc(w: int, h: int, body: str, extra_css: str = "") -> str:
    return f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8" />
<style>
{shared_css()}
.canvas {{ width: {w}px; height: {h}px; }}
{extra_css}
</style>
</head>
<body>
<div class="canvas">
{body}
</div>
</body>
</html>
"""


# ---------------------------------------------------------------------------
# iPhone Templates (logical 603 x 1311 per slide -> 1206 x 2622 px at 2x)
# ---------------------------------------------------------------------------

def build_iphone_pair_a(src_dir: Path) -> str:
    """Slides 01 & 02: Seamless panoramic canvas (1206 x 1311 logical -> 2412 x 2622 px).
    Device 1 (01-home.png) spans diagonally across the x=603 seam into Slide 02,
    paired in parallel with Device 2 (05-blocklists.png).
    """
    w, h = 1206, 1311
    icon_uri = html.escape(file_uri(APP_ICON_PATH))

    extra_css = """
.header-left {
  position: absolute;
  left: 48px;
  top: 60px;
  width: 507px;
  z-index: 10;
}
.header-right {
  position: absolute;
  left: 651px;
  top: 60px;
  width: 507px;
  z-index: 10;
}
.headline { font-size: 51px; }
.subtitle { font-size: 19.5px; max-width: 476px; }
"""

    body = f"""
<div class="grid-overlay"></div>
<div class="glow glow-cyan" style="width:560px;height:560px;left:-130px;top:-100px;"></div>
<div class="glow glow-violet" style="width:600px;height:600px;left:340px;top:390px;"></div>
<div class="glow glow-cyan" style="width:540px;height:540px;left:800px;top:50px;opacity:0.85;"></div>
<div class="glow glow-violet" style="width:480px;height:480px;left:860px;top:840px;opacity:0.75;"></div>
<div class="diagonal-beam" style="width:1420px;height:240px;left:-110px;top:695px;transform:rotate(-17deg);"></div>
{reticle_svg(w, h, 603, 786, 192)}

<div class="header-left">
  <div class="brand-row">
    <img class="app-icon" src="{icon_uri}" alt="SpamSniper" />
    <div class="brand-meta">
      <div class="brand-name">SpamSniper</div>
      <div class="brand-tag">Live Call Protection</div>
    </div>
  </div>
  <h1 class="headline">Block Spam Calls.<br><span class="accent">Automatically.</span></h1>
  <p class="subtitle">Curated community blocklists synced straight to your iPhone’s Call Blocking engine.</p>
</div>

<div class="header-right">
  <div class="pill pill-cyan"><span class="pill-dot"></span>Regional Catalog</div>
  <h1 class="headline">Pick Your Region.<br><span class="accent">Stay Protected.</span></h1>
  <p class="subtitle">Choose country feeds across PH, US, UK, or add custom repos—selections stay saved per source.</p>
</div>

{phone_markup(
    src_dir / "01-home.png",
    style="width:444px; left:248px; top:418px; transform:rotate(-17deg); z-index:4;",
    backlight="linear-gradient(155deg, rgba(26,184,204,0.55), rgba(140,89,255,0.42))",
)}

{phone_markup(
    src_dir / "05-blocklists.png",
    style="width:431px; left:766px; top:390px; transform:rotate(-17deg); z-index:3;",
    backlight="linear-gradient(155deg, rgba(122,235,240,0.48), rgba(107,235,168,0.34))",
)}
"""
    return wrap_doc(w, h, body, extra_css)


def build_iphone_slide_3(src_dir: Path) -> str:
    """Slide 03: Protection Modes & Custom Repos (02-settings.png)."""
    w, h = 603, 1311
    extra_css = """
.header {
  position: absolute;
  left: 44px;
  right: 44px;
  top: 62px;
  text-align: center;
  z-index: 10;
}
.headline { font-size: 49px; }
.subtitle { font-size: 19px; margin-left: auto; margin-right: auto; max-width: 486px; }
.feature-chips { justify-content: center; margin-top: 20px; }
"""
    body = f"""
<div class="grid-overlay"></div>
<div class="glow glow-cyan" style="width:520px;height:520px;left:-125px;top:330px;"></div>
<div class="glow glow-violet" style="width:490px;height:490px;right:-135px;top:110px;"></div>
{reticle_svg(w, h, 301.5, 786, 160)}

<div class="header">
  <div class="pill pill-cyan"><span class="pill-dot"></span>Flexible Control</div>
  <h1 class="headline">Block Calls—or<br><span class="accent">Just Label Them.</span></h1>
  <p class="subtitle">Switch repo entries between full blocking and caller ID labels while personal blocks stay active.</p>
  <div class="feature-chips">
    <div class="chip">{ICON_BAN} Block Mode</div>
    <div class="chip">{ICON_TAG} Label Only</div>
    <div class="chip">{ICON_REPO} Custom Repos</div>
  </div>
</div>

{phone_markup(
    src_dir / "02-settings.png",
    style="width:456px; left:73.5px; top:434px; z-index:4;",
    backlight="linear-gradient(160deg, rgba(26,184,204,0.52), rgba(140,89,255,0.42))",
)}
"""
    return wrap_doc(w, h, body, extra_css)


def build_iphone_pair_b(src_dir: Path) -> str:
    """Slides 04 & 05: Seamless panoramic canvas (1206 x 1311 logical -> 2412 x 2622 px).
    Device 1 (06-search.png) spans diagonally across the x=603 seam into Slide 05,
    paired in parallel with Device 2 (09-add-personal-entry.png).
    """
    w, h = 1206, 1311
    extra_css = """
.header-left {
  position: absolute;
  left: 48px;
  top: 62px;
  width: 507px;
  z-index: 10;
}
.header-right {
  position: absolute;
  left: 651px;
  top: 62px;
  width: 507px;
  z-index: 10;
}
.headline { font-size: 50px; }
.subtitle { font-size: 19.5px; max-width: 476px; }
"""
    body = f"""
<div class="grid-overlay"></div>
<div class="glow glow-violet" style="width:560px;height:560px;left:-130px;top:36px;opacity:0.9;"></div>
<div class="glow glow-cyan" style="width:620px;height:620px;left:320px;top:400px;"></div>
<div class="glow glow-violet" style="width:530px;height:530px;left:800px;top:110px;"></div>
<div class="glow glow-cyan" style="width:490px;height:490px;left:785px;top:805px;opacity:0.78;"></div>
<div class="diagonal-beam" style="width:1420px;height:230px;left:-110px;top:720px;transform:rotate(-17deg);"></div>
{reticle_svg(w, h, 603, 804, 188)}

<div class="header-left">
  <div class="pill pill-cyan"><span class="pill-dot"></span>Instant Lookup</div>
  <h1 class="headline">Search Every<br><span class="accent-violet">Blocked Number.</span></h1>
  <p class="subtitle">Paste or type any phone number to inspect your merged repository and personal feed on-device.</p>
</div>

<div class="header-right">
  <div class="pill pill-success"><span class="pill-dot"></span>Personal List</div>
  <h1 class="headline">Add Numbers<br><span class="accent">&amp; Custom Notes.</span></h1>
  <p class="subtitle">Manually block persistent callers with names, notes, and tags merged straight into iOS.</p>
</div>

{phone_markup(
    src_dir / "06-search.png",
    style="width:444px; left:248px; top:416px; transform:rotate(-17deg); z-index:4;",
    backlight="linear-gradient(155deg, rgba(140,89,255,0.48), rgba(26,184,204,0.52))",
)}

{phone_markup(
    src_dir / "09-add-personal-entry.png",
    style="width:431px; left:766px; top:388px; transform:rotate(-17deg); z-index:3;",
    backlight="linear-gradient(155deg, rgba(107,235,168,0.44), rgba(26,184,204,0.46))",
)}
"""
    return wrap_doc(w, h, body, extra_css)


def build_iphone_slide_6(src_dir: Path) -> str:
    """Slide 06: Verified & Private (04-sync-diagnostics.png + depth peek of 03-trusted-keys.png)."""
    w, h = 603, 1311
    extra_css = """
.header {
  position: absolute;
  left: 42px;
  right: 42px;
  top: 60px;
  text-align: center;
  z-index: 10;
}
.headline { font-size: 48px; }
.subtitle { font-size: 19px; margin-left: auto; margin-right: auto; max-width: 492px; }
.feature-chips { justify-content: center; margin-top: 20px; }
.secondary-phone {
  opacity: 0.86;
  filter: brightness(0.88);
}
"""
    body = f"""
<div class="grid-overlay"></div>
<div class="glow glow-cyan" style="width:510px;height:510px;right:-125px;top:350px;"></div>
<div class="glow glow-violet" style="width:490px;height:490px;left:-125px;top:125px;"></div>
{reticle_svg(w, h, 301.5, 804, 168)}

<div class="header">
  <div class="pill pill-success"><span class="pill-dot"></span>Verified &amp; Private</div>
  <h1 class="headline">OpenPGP Signed.<br><span class="accent">Contacts Safe.</span></h1>
  <p class="subtitle">Every blocklist signature is cryptographically verified on-device, and saved contacts are never blocked.</p>
  <div class="feature-chips">
    <div class="chip">{ICON_KEY} OpenPGP Verified</div>
    <div class="chip">{ICON_USERS} Contacts Excluded</div>
    <div class="chip">{ICON_SHIELD} Local SQLite</div>
  </div>
</div>

{phone_markup(
    src_dir / "03-trusted-keys.png",
    style="width:371px; left:240px; top:488px; transform:rotate(10deg); z-index:2;",
    backlight="linear-gradient(155deg, rgba(140,89,255,0.40), rgba(26,184,204,0.30))",
    extra_class="secondary-phone",
)}

{phone_markup(
    src_dir / "04-sync-diagnostics.png",
    style="width:422px; left:44px; top:438px; transform:rotate(-4deg); z-index:5;",
    backlight="linear-gradient(155deg, rgba(107,235,168,0.48), rgba(26,184,204,0.48))",
)}
"""
    return wrap_doc(w, h, body, extra_css)


# ---------------------------------------------------------------------------
# iPad Pro 13-inch Templates (logical 1032 x 1376 per slide -> 2064 x 2752 px at 2x)
# ---------------------------------------------------------------------------

def build_ipad_pair_a(src_dir: Path) -> str:
    """iPad Slides 01 & 02: Seamless panoramic canvas (2064 x 1376 logical)."""
    w, h = 2064, 1376
    icon_uri = html.escape(file_uri(APP_ICON_PATH))
    extra_css = """
.header-left {
  position: absolute;
  left: 68px;
  top: 60px;
  width: 880px;
  z-index: 10;
}
.header-right {
  position: absolute;
  left: 1100px;
  top: 60px;
  width: 896px;
  z-index: 10;
}
.app-icon { width: 58px; height: 58px; border-radius: 14px; }
.brand-name { font-size: 24px; }
.brand-tag { font-size: 13px; }
.pill { font-size: 14px; padding: 9px 18px; }
.headline { font-size: 64px; }
.subtitle { font-size: 23.5px; max-width: 780px; }
"""
    body = f"""
<div class="grid-overlay"></div>
<div class="glow glow-cyan" style="width:820px;height:820px;left:-160px;top:-120px;"></div>
<div class="glow glow-violet" style="width:860px;height:860px;left:640px;top:380px;"></div>
<div class="glow glow-cyan" style="width:760px;height:760px;left:1420px;top:40px;opacity:0.86;"></div>
<div class="glow glow-violet" style="width:680px;height:680px;left:1480px;top:860px;opacity:0.72;"></div>
<div class="diagonal-beam" style="width:2360px;height:280px;left:-150px;top:730px;transform:rotate(-15deg);"></div>
{reticle_svg(w, h, 1032, 830, 260)}

<div class="header-left">
  <div class="brand-row">
    <img class="app-icon" src="{icon_uri}" alt="SpamSniper" />
    <div class="brand-meta">
      <div class="brand-name">SpamSniper</div>
      <div class="brand-tag">Live Call Protection</div>
    </div>
  </div>
  <h1 class="headline">Block Spam Calls.<br><span class="accent">Automatically.</span></h1>
  <p class="subtitle">Curated community blocklists synced straight to your device’s native Call Blocking engine.</p>
</div>

<div class="header-right">
  <div class="pill pill-cyan"><span class="pill-dot"></span>Regional Catalog</div>
  <h1 class="headline">Pick Your Region.<br><span class="accent">Stay Protected.</span></h1>
  <p class="subtitle">Choose country feeds across PH, US, UK, or add custom repos—selections stay saved per source.</p>
</div>

{ipad_markup(
    src_dir / "01-home.png",
    style="width:710px; left:445px; top:446px; transform:rotate(-15deg); z-index:4;",
    backlight="linear-gradient(155deg, rgba(26,184,204,0.52), rgba(140,89,255,0.40))",
)}

{ipad_markup(
    src_dir / "05-blocklists.png",
    style="width:680px; left:1304px; top:416px; transform:rotate(-15deg); z-index:3;",
    backlight="linear-gradient(155deg, rgba(122,235,240,0.46), rgba(107,235,168,0.34))",
)}
"""
    return wrap_doc(w, h, body, extra_css)


def build_ipad_slide_3(src_dir: Path) -> str:
    """iPad Slide 03: Protection Modes & Repositories (02-settings.png)."""
    w, h = 1032, 1376
    extra_css = """
.header {
  position: absolute;
  left: 68px;
  right: 68px;
  top: 56px;
  text-align: center;
  z-index: 10;
}
.pill { font-size: 14px; padding: 9px 18px; }
.headline { font-size: 60px; }
.subtitle { font-size: 23px; margin-left: auto; margin-right: auto; max-width: 780px; }
.feature-chips { justify-content: center; margin-top: 22px; gap: 12px; }
.chip { font-size: 16px; padding: 10px 18px; }
"""
    body = f"""
<div class="grid-overlay"></div>
<div class="glow glow-cyan" style="width:760px;height:760px;left:-180px;top:360px;"></div>
<div class="glow glow-violet" style="width:720px;height:720px;right:-180px;top:120px;"></div>
{reticle_svg(w, h, 516, 840, 240)}

<div class="header">
  <div class="pill pill-cyan"><span class="pill-dot"></span>Flexible Control</div>
  <h1 class="headline">Block Calls—or<br><span class="accent">Just Label Them.</span></h1>
  <p class="subtitle">Switch repo entries between full blocking and caller ID labels while personal blocks stay active.</p>
  <div class="feature-chips">
    <div class="chip">{ICON_BAN} Block Mode</div>
    <div class="chip">{ICON_TAG} Label Only</div>
    <div class="chip">{ICON_REPO} Custom Repos</div>
  </div>
</div>

{ipad_markup(
    src_dir / "02-settings.png",
    style="width:746px; left:143px; top:456px; z-index:4;",
    backlight="linear-gradient(160deg, rgba(26,184,204,0.50), rgba(140,89,255,0.40))",
)}
"""
    return wrap_doc(w, h, body, extra_css)


def build_ipad_pair_b(src_dir: Path) -> str:
    """iPad Slides 04 & 05: Seamless panoramic canvas (2064 x 1376 logical)."""
    w, h = 2064, 1376
    extra_css = """
.header-left {
  position: absolute;
  left: 68px;
  top: 60px;
  width: 880px;
  z-index: 10;
}
.header-right {
  position: absolute;
  left: 1100px;
  top: 60px;
  width: 896px;
  z-index: 10;
}
.pill { font-size: 14px; padding: 9px 18px; }
.headline { font-size: 64px; }
.subtitle { font-size: 23.5px; max-width: 780px; }
"""
    body = f"""
<div class="grid-overlay"></div>
<div class="glow glow-violet" style="width:820px;height:820px;left:-160px;top:30px;opacity:0.9;"></div>
<div class="glow glow-cyan" style="width:860px;height:860px;left:620px;top:400px;"></div>
<div class="glow glow-violet" style="width:740px;height:740px;left:1420px;top:110px;"></div>
<div class="glow glow-cyan" style="width:700px;height:700px;left:1400px;top:840px;opacity:0.78;"></div>
<div class="diagonal-beam" style="width:2360px;height:270px;left:-150px;top:750px;transform:rotate(-15deg);"></div>
{reticle_svg(w, h, 1032, 840, 255)}

<div class="header-left">
  <div class="pill pill-cyan"><span class="pill-dot"></span>Instant Lookup</div>
  <h1 class="headline">Search Every<br><span class="accent-violet">Blocked Number.</span></h1>
  <p class="subtitle">Paste or type any phone number to inspect your merged repository and personal feed on-device.</p>
</div>

<div class="header-right">
  <div class="pill pill-success"><span class="pill-dot"></span>Personal List</div>
  <h1 class="headline">Add Numbers<br><span class="accent">&amp; Custom Notes.</span></h1>
  <p class="subtitle">Manually block persistent callers with display names, notes, and tags merged into the live feed.</p>
</div>

{ipad_markup(
    src_dir / "06-search.png",
    style="width:710px; left:445px; top:446px; transform:rotate(-15deg); z-index:4;",
    backlight="linear-gradient(155deg, rgba(140,89,255,0.46), rgba(26,184,204,0.50))",
)}

{ipad_markup(
    src_dir / "09-add-personal-entry.png",
    style="width:680px; left:1304px; top:416px; transform:rotate(-15deg); z-index:3;",
    backlight="linear-gradient(155deg, rgba(107,235,168,0.42), rgba(26,184,204,0.44))",
)}
"""
    return wrap_doc(w, h, body, extra_css)


def build_ipad_slide_6(src_dir: Path) -> str:
    """iPad Slide 06: Verified & Private (04-sync-diagnostics.png + 03-trusted-keys.png)."""
    w, h = 1032, 1376
    extra_css = """
.header {
  position: absolute;
  left: 68px;
  right: 68px;
  top: 56px;
  text-align: center;
  z-index: 10;
}
.pill { font-size: 14px; padding: 9px 18px; }
.headline { font-size: 60px; }
.subtitle { font-size: 23px; margin-left: auto; margin-right: auto; max-width: 790px; }
.feature-chips { justify-content: center; margin-top: 22px; gap: 12px; }
.chip { font-size: 16px; padding: 10px 18px; }
.secondary-ipad {
  opacity: 0.86;
  filter: brightness(0.88);
}
"""
    body = f"""
<div class="grid-overlay"></div>
<div class="glow glow-cyan" style="width:740px;height:740px;right:-160px;top:360px;"></div>
<div class="glow glow-violet" style="width:720px;height:720px;left:-160px;top:120px;"></div>
{reticle_svg(w, h, 516, 840, 240)}

<div class="header">
  <div class="pill pill-success"><span class="pill-dot"></span>Verified &amp; Private</div>
  <h1 class="headline">OpenPGP Signed.<br><span class="accent">Contacts Safe.</span></h1>
  <p class="subtitle">Every blocklist signature is cryptographically verified on-device, and saved contacts are never blocked.</p>
  <div class="feature-chips">
    <div class="chip">{ICON_KEY} OpenPGP Verified</div>
    <div class="chip">{ICON_USERS} Contacts Excluded</div>
    <div class="chip">{ICON_SHIELD} Local SQLite</div>
  </div>
</div>

{ipad_markup(
    src_dir / "03-trusted-keys.png",
    style="width:590px; left:380px; top:512px; transform:rotate(8deg); z-index:2;",
    backlight="linear-gradient(155deg, rgba(140,89,255,0.40), rgba(26,184,204,0.30))",
    extra_class="secondary-ipad",
)}

{ipad_markup(
    src_dir / "04-sync-diagnostics.png",
    style="width:680px; left:72px; top:462px; transform:rotate(-3.5deg); z-index:5;",
    backlight="linear-gradient(155deg, rgba(107,235,168,0.46), rgba(26,184,204,0.46))",
)}
"""
    return wrap_doc(w, h, body, extra_css)


# ---------------------------------------------------------------------------
# Header Images (5244 x 2950 px [16:9] and 3840 x 1646 px [21:9])
# ---------------------------------------------------------------------------

def build_header_16x9(iphone_dir: Path) -> str:
    """Header image 16:9 — logical 2622 x 1475 -> 5244 x 2950 px at 2x."""
    w, h = 2622, 1475
    icon_uri = html.escape(file_uri(APP_ICON_PATH))
    extra_css = """
.copy-col {
  position: absolute;
  left: 168px;
  top: 50%;
  transform: translateY(-52%);
  width: 1060px;
  z-index: 10;
}
.brand-row { gap: 24px; margin-bottom: 34px; }
.app-icon { width: 96px; height: 96px; border-radius: 24px; }
.brand-name { font-size: 38px; }
.brand-tag { font-size: 18px; letter-spacing: 0.12em; margin-top: 4px; }
.headline { font-size: 118px; line-height: 1.03; }
.subtitle { font-size: 38px; max-width: 940px; margin-top: 28px; line-height: 1.38; }
.feature-chips { gap: 18px; margin-top: 40px; }
.chip { font-size: 24px; padding: 16px 26px; border-radius: 20px; gap: 12px; }
.chip svg { width: 26px; height: 26px; }
.back-phone { opacity: 0.88; filter: brightness(0.90); }
.grid-overlay { background-size: 40px 40px; }
"""
    body = f"""
<div class="grid-overlay"></div>
<div class="glow glow-cyan" style="width:1280px;height:1280px;left:-260px;top:-220px;filter:blur(130px);"></div>
<div class="glow glow-violet" style="width:1360px;height:1360px;left:1080px;top:380px;filter:blur(140px);"></div>
<div class="glow glow-cyan" style="width:1200px;height:1200px;right:-140px;top:-160px;filter:blur(130px);"></div>
<div class="diagonal-beam" style="width:2900px;height:420px;left:-140px;top:640px;transform:rotate(-13deg);filter:blur(64px);"></div>
{reticle_svg(w, h, 1860, 760, 380)}

<div class="copy-col">
  <div class="brand-row">
    <img class="app-icon" src="{icon_uri}" alt="SpamSniper" />
    <div class="brand-meta">
      <div class="brand-name">SpamSniper</div>
      <div class="brand-tag">Live Call Protection for iOS</div>
    </div>
  </div>
  <h1 class="headline">Silence Spam Calls.<br><span class="accent">Automatically.</span></h1>
  <p class="subtitle">Repo-driven community blocklists, OpenPGP signature verification, and Contacts-safe native iOS call blocking.</p>
  <div class="feature-chips">
    <div class="chip">{ICON_KEY} OpenPGP Signed</div>
    <div class="chip">{ICON_TAG} Block or Label Only</div>
    <div class="chip">{ICON_USERS} Contacts Safe</div>
  </div>
</div>

{phone_markup(
    iphone_dir / "05-blocklists.png",
    style="width:520px; left:1310px; top:260px; transform:rotate(-13deg); z-index:3;",
    backlight="linear-gradient(155deg, rgba(140,89,255,0.44), rgba(26,184,204,0.34))",
    extra_class="back-phone",
)}

{phone_markup(
    iphone_dir / "01-home.png",
    style="width:580px; left:1645px; top:110px; transform:rotate(-13deg); z-index:5;",
    backlight="linear-gradient(155deg, rgba(26,184,204,0.58), rgba(107,235,168,0.40))",
)}

{phone_markup(
    iphone_dir / "02-settings.png",
    style="width:520px; left:2045px; top:290px; transform:rotate(-13deg); z-index:4;",
    backlight="linear-gradient(155deg, rgba(122,235,240,0.42), rgba(140,89,255,0.44))",
    extra_class="back-phone",
)}
"""
    return wrap_doc(w, h, body, extra_css)


def build_header_21x9(iphone_dir: Path) -> str:
    """Header image 21:9 panoramic — logical 1920 x 823 -> 3840 x 1646 px at 2x."""
    w, h = 1920, 823
    icon_uri = html.escape(file_uri(APP_ICON_PATH))
    extra_css = """
.copy-col {
  position: absolute;
  left: 112px;
  top: 50%;
  transform: translateY(-50%);
  width: 780px;
  z-index: 10;
}
.brand-row { gap: 18px; margin-bottom: 22px; }
.app-icon { width: 68px; height: 68px; border-radius: 17px; }
.brand-name { font-size: 28px; }
.brand-tag { font-size: 13.5px; letter-spacing: 0.11em; }
.headline { font-size: 76px; line-height: 1.03; }
.subtitle { font-size: 25px; max-width: 680px; margin-top: 18px; line-height: 1.36; }
.feature-chips { gap: 12px; margin-top: 26px; }
.chip { font-size: 16.5px; padding: 11px 18px; border-radius: 15px; gap: 9px; }
.chip svg { width: 18px; height: 18px; }
.back-phone { opacity: 0.88; filter: brightness(0.90); }
.grid-overlay { background-size: 32px 32px; }
"""
    body = f"""
<div class="grid-overlay"></div>
<div class="glow glow-cyan" style="width:920px;height:920px;left:-200px;top:-220px;filter:blur(110px);"></div>
<div class="glow glow-violet" style="width:920px;height:920px;left:760px;top:160px;filter:blur(120px);"></div>
<div class="glow glow-cyan" style="width:860px;height:860px;right:-120px;top:-160px;filter:blur(110px);"></div>
<div class="diagonal-beam" style="width:2200px;height:280px;left:-140px;top:340px;transform:rotate(-12deg);filter:blur(50px);"></div>
{reticle_svg(w, h, 1380, 420, 260)}

<div class="copy-col">
  <div class="brand-row">
    <img class="app-icon" src="{icon_uri}" alt="SpamSniper" />
    <div class="brand-meta">
      <div class="brand-name">SpamSniper</div>
      <div class="brand-tag">Live Call Protection for iOS</div>
    </div>
  </div>
  <h1 class="headline">Silence Spam Calls.<br><span class="accent">Automatically.</span></h1>
  <p class="subtitle">Verified community blocklists, personal blocking, and Contacts-safe protection built natively for iOS.</p>
  <div class="feature-chips">
    <div class="chip">{ICON_KEY} OpenPGP Signed</div>
    <div class="chip">{ICON_TAG} Block or Label Only</div>
    <div class="chip">{ICON_USERS} Contacts Safe</div>
  </div>
</div>

{phone_markup(
    iphone_dir / "05-blocklists.png",
    style="width:356px; left:952px; top:112px; transform:rotate(-13deg); z-index:3;",
    backlight="linear-gradient(155deg, rgba(140,89,255,0.44), rgba(26,184,204,0.34))",
    extra_class="back-phone",
)}

{phone_markup(
    iphone_dir / "01-home.png",
    style="width:392px; left:1202px; top:48px; transform:rotate(-13deg); z-index:5;",
    backlight="linear-gradient(155deg, rgba(26,184,204,0.58), rgba(107,235,168,0.40))",
)}

{phone_markup(
    iphone_dir / "02-settings.png",
    style="width:356px; left:1482px; top:136px; transform:rotate(-13deg); z-index:4;",
    backlight="linear-gradient(155deg, rgba(122,235,240,0.42), rgba(140,89,255,0.44))",
    extra_class="back-phone",
)}
"""
    return wrap_doc(w, h, body, extra_css)


# ---------------------------------------------------------------------------
# Search Results Images (5244 x 2950 px [16:9], 3840 x 2560 px [3:2], 1920 x 1280 px [3:2])
# ---------------------------------------------------------------------------

def build_search_results_16x9(iphone_dir: Path) -> str:
    """Search Results 16:9 — logical 2622 x 1475 -> 5244 x 2950 px at 2x."""
    w, h = 2622, 1475
    icon_uri = html.escape(file_uri(APP_ICON_PATH))
    extra_css = """
.copy-col {
  position: absolute;
  left: 176px;
  top: 50%;
  transform: translateY(-50%);
  width: 1120px;
  z-index: 10;
}
.brand-row { gap: 26px; margin-bottom: 38px; }
.app-icon { width: 116px; height: 116px; border-radius: 28px; }
.brand-name { font-size: 46px; }
.brand-tag { font-size: 20px; letter-spacing: 0.12em; margin-top: 6px; }
.headline { font-size: 132px; line-height: 1.02; }
.feature-chips { gap: 20px; margin-top: 44px; }
.chip { font-size: 28px; padding: 18px 30px; border-radius: 22px; gap: 14px; }
.chip svg { width: 30px; height: 30px; }
.back-phone { opacity: 0.90; filter: brightness(0.92); }
.grid-overlay { background-size: 42px 42px; }
"""
    body = f"""
<div class="grid-overlay"></div>
<div class="glow glow-cyan" style="width:1360px;height:1360px;left:-240px;top:-200px;filter:blur(135px);"></div>
<div class="glow glow-violet" style="width:1320px;height:1320px;left:1080px;top:360px;filter:blur(145px);"></div>
<div class="glow glow-cyan" style="width:1180px;height:1180px;right:-160px;top:-140px;filter:blur(130px);"></div>
<div class="diagonal-beam" style="width:2900px;height:440px;left:-140px;top:580px;transform:rotate(-11deg);filter:blur(64px);"></div>
{reticle_svg(w, h, 1840, 740, 390)}

<div class="copy-col">
  <div class="brand-row">
    <img class="app-icon" src="{icon_uri}" alt="SpamSniper" />
    <div class="brand-meta">
      <div class="brand-name">SpamSniper</div>
      <div class="brand-tag">Call Blocker &amp; Spam Shield</div>
    </div>
  </div>
  <h1 class="headline">Block Spam Calls.<br><span class="accent">Automatically.</span></h1>
  <div class="feature-chips">
    <div class="chip">{ICON_SHIELD} Native iOS Blocking</div>
    <div class="chip">{ICON_KEY} OpenPGP Verified</div>
    <div class="chip">{ICON_USERS} Contacts Safe</div>
  </div>
</div>

{phone_markup(
    iphone_dir / "01-home.png",
    style="width:620px; left:1420px; top:112px; transform:rotate(-11deg); z-index:5;",
    backlight="linear-gradient(155deg, rgba(26,184,204,0.62), rgba(107,235,168,0.42))",
)}

{phone_markup(
    iphone_dir / "02-settings.png",
    style="width:560px; left:1895px; top:270px; transform:rotate(-11deg); z-index:4;",
    backlight="linear-gradient(155deg, rgba(140,89,255,0.48), rgba(26,184,204,0.42))",
    extra_class="back-phone",
)}
"""
    return wrap_doc(w, h, body, extra_css)


def build_search_results_3x2(iphone_dir: Path) -> str:
    """Search Results 3:2 — logical 1920 x 1280 -> 3840 x 2560 px at 2x (and 1920 x 1280 px downscaled)."""
    w, h = 1920, 1280
    icon_uri = html.escape(file_uri(APP_ICON_PATH))
    extra_css = """
.copy-col {
  position: absolute;
  left: 120px;
  top: 50%;
  transform: translateY(-50%);
  width: 820px;
  z-index: 10;
}
.brand-row { gap: 22px; margin-bottom: 32px; }
.app-icon { width: 96px; height: 96px; border-radius: 24px; }
.brand-name { font-size: 38px; }
.brand-tag { font-size: 16px; letter-spacing: 0.12em; margin-top: 5px; }
.headline { font-size: 102px; line-height: 1.03; }
.subtitle { font-size: 30px; max-width: 720px; margin-top: 24px; line-height: 1.36; }
.feature-chips { gap: 14px; margin-top: 34px; }
.chip { font-size: 21px; padding: 14px 22px; border-radius: 18px; gap: 10px; }
.chip svg { width: 22px; height: 22px; }
.back-phone { opacity: 0.90; filter: brightness(0.92); }
.grid-overlay { background-size: 36px 36px; }
"""
    body = f"""
<div class="grid-overlay"></div>
<div class="glow glow-cyan" style="width:1040px;height:1040px;left:-200px;top:-180px;filter:blur(120px);"></div>
<div class="glow glow-violet" style="width:1060px;height:1060px;left:760px;top:300px;filter:blur(130px);"></div>
<div class="glow glow-cyan" style="width:940px;height:940px;right:-140px;top:-140px;filter:blur(120px);"></div>
<div class="diagonal-beam" style="width:2200px;height:360px;left:-140px;top:520px;transform:rotate(-12deg);filter:blur(56px);"></div>
{reticle_svg(w, h, 1340, 640, 320)}

<div class="copy-col">
  <div class="brand-row">
    <img class="app-icon" src="{icon_uri}" alt="SpamSniper" />
    <div class="brand-meta">
      <div class="brand-name">SpamSniper</div>
      <div class="brand-tag">Call Blocker &amp; Spam Shield</div>
    </div>
  </div>
  <h1 class="headline">Block Spam Calls.<br><span class="accent">Automatically.</span></h1>
  <p class="subtitle">Curated community blocklists, verified with OpenPGP, built natively for iOS.</p>
  <div class="feature-chips">
    <div class="chip">{ICON_KEY} OpenPGP Signed</div>
    <div class="chip">{ICON_USERS} Contacts Safe</div>
  </div>
</div>

{phone_markup(
    iphone_dir / "01-home.png",
    style="width:496px; left:1010px; top:112px; transform:rotate(-11deg); z-index:5;",
    backlight="linear-gradient(155deg, rgba(26,184,204,0.62), rgba(107,235,168,0.42))",
)}

{phone_markup(
    iphone_dir / "02-settings.png",
    style="width:452px; left:1388px; top:246px; transform:rotate(-11deg); z-index:4;",
    backlight="linear-gradient(155deg, rgba(140,89,255,0.48), rgba(26,184,204,0.42))",
    extra_class="back-phone",
)}
"""
    return wrap_doc(w, h, body, extra_css)


# ---------------------------------------------------------------------------
# Rendering & Slicing Engine
# ---------------------------------------------------------------------------

def render_html_to_png(html_content: str, logical_w: int, logical_h: int, scale: int, out_png: Path) -> None:
    with tempfile.NamedTemporaryFile("w", suffix=".html", delete=False, encoding="utf-8") as tmp:
        tmp.write(html_content)
        tmp_html = Path(tmp.name)

    try:
        cmd = [
            str(CHROME_BIN),
            "--headless=new",
            "--disable-gpu",
            "--no-sandbox",
            "--hide-scrollbars",
            "--allow-file-access-from-files",
            f"--force-device-scale-factor={scale}",
            f"--window-size={logical_w},{logical_h}",
            f"--screenshot={out_png}",
            file_uri(tmp_html),
        ]
        result = subprocess.run(cmd, capture_output=True, text=True, check=False)
        if result.returncode != 0 or not out_png.exists():
            print(result.stderr, file=sys.stderr)
            raise RuntimeError(f"Chrome failed to render {out_png.name} (exit {result.returncode})")
    finally:
        tmp_html.unlink(missing_ok=True)


def save_rgb_png(img: Image.Image, target: Path, expected_size: tuple[int, int]) -> None:
    if img.size != expected_size:
        raise ValueError(f"{target.name}: expected {expected_size}, got {img.size}")
    if img.mode != "RGB":
        img = img.convert("RGB")
    target.parent.mkdir(parents=True, exist_ok=True)
    img.save(target, format="PNG", optimize=True)
    print(f"  ✓ {target.relative_to(REPO_ROOT)} ({img.size[0]}×{img.size[1]}, {img.mode})")


def generate_device_set(device: str) -> None:
    cfg = DEVICES[device]
    lw, lh, scale = cfg["logical_w"], cfg["logical_h"], cfg["scale"]
    px_w, px_h = lw * scale, lh * scale
    src_dir: Path = cfg["src_dir"]
    out_dir: Path = cfg["out_dir"]
    out_dir.mkdir(parents=True, exist_ok=True)

    print(f"\nRendering {device} store submission screenshots ({px_w}×{px_h} px)...")

    builders = {
        "iphone": {
            "pair_a": build_iphone_pair_a,
            "slide_3": build_iphone_slide_3,
            "pair_b": build_iphone_pair_b,
            "slide_6": build_iphone_slide_6,
        },
        "ipad": {
            "pair_a": build_ipad_pair_a,
            "slide_3": build_ipad_slide_3,
            "pair_b": build_ipad_pair_b,
            "slide_6": build_ipad_slide_6,
        },
    }[device]

    with tempfile.TemporaryDirectory() as tmpdir:
        tmp = Path(tmpdir)

        # Pair A -> 01 & 02 (seamless 2-slide diagonal span)
        pair_a_png = tmp / f"{device}_pair_a.png"
        render_html_to_png(builders["pair_a"](src_dir), lw * 2, lh, scale, pair_a_png)
        with Image.open(pair_a_png) as pano:
            save_rgb_png(pano.crop((0, 0, px_w, px_h)), out_dir / "01-hero-protection.png", (px_w, px_h))
            save_rgb_png(pano.crop((px_w, 0, px_w * 2, px_h)), out_dir / "02-regional-blocklists.png", (px_w, px_h))

        # Slide 03
        s3_png = tmp / f"{device}_s3.png"
        render_html_to_png(builders["slide_3"](src_dir), lw, lh, scale, s3_png)
        with Image.open(s3_png) as im:
            save_rgb_png(im, out_dir / "03-protection-modes.png", (px_w, px_h))

        # Pair B -> 04 & 05 (seamless 2-slide diagonal span)
        pair_b_png = tmp / f"{device}_pair_b.png"
        render_html_to_png(builders["pair_b"](src_dir), lw * 2, lh, scale, pair_b_png)
        with Image.open(pair_b_png) as pano:
            save_rgb_png(pano.crop((0, 0, px_w, px_h)), out_dir / "04-number-search.png", (px_w, px_h))
            save_rgb_png(pano.crop((px_w, 0, px_w * 2, px_h)), out_dir / "05-personal-blocklist.png", (px_w, px_h))

        # Slide 06
        s6_png = tmp / f"{device}_s6.png"
        render_html_to_png(builders["slide_6"](src_dir), lw, lh, scale, s6_png)
        with Image.open(s6_png) as im:
            save_rgb_png(im, out_dir / "06-verified-privacy.png", (px_w, px_h))


def generate_headers() -> None:
    iphone_dir = SCREENSHOTS_DIR / "iphone"
    out_dir = OUTPUT_DIR / "header"
    out_dir.mkdir(parents=True, exist_ok=True)
    print("\nRendering header images (5244×2950 px, 3840×1646 px)...")

    with tempfile.TemporaryDirectory() as tmpdir:
        tmp = Path(tmpdir)

        h16_png = tmp / "header_5244x2950.png"
        render_html_to_png(build_header_16x9(iphone_dir), 2622, 1475, 2, h16_png)
        with Image.open(h16_png) as im:
            save_rgb_png(im, out_dir / "header-5244x2950.png", (5244, 2950))

        h21_png = tmp / "header_3840x1646.png"
        render_html_to_png(build_header_21x9(iphone_dir), 1920, 823, 2, h21_png)
        with Image.open(h21_png) as im:
            save_rgb_png(im, out_dir / "header-3840x1646.png", (3840, 1646))


def generate_search_results() -> None:
    iphone_dir = SCREENSHOTS_DIR / "iphone"
    out_dir = OUTPUT_DIR / "search-results"
    out_dir.mkdir(parents=True, exist_ok=True)
    print("\nRendering search results images (5244×2950 px, 3840×2560 px, 1920×1280 px)...")

    with tempfile.TemporaryDirectory() as tmpdir:
        tmp = Path(tmpdir)

        s16_png = tmp / "search_5244x2950.png"
        render_html_to_png(build_search_results_16x9(iphone_dir), 2622, 1475, 2, s16_png)
        with Image.open(s16_png) as im:
            save_rgb_png(im, out_dir / "search-results-5244x2950.png", (5244, 2950))

        s32_png = tmp / "search_3840x2560.png"
        render_html_to_png(build_search_results_3x2(iphone_dir), 1920, 1280, 2, s32_png)
        with Image.open(s32_png) as im:
            save_rgb_png(im, out_dir / "search-results-3840x2560.png", (3840, 2560))
            downscaled = im.convert("RGB").resize((1920, 1280), Image.Resampling.LANCZOS)
            save_rgb_png(downscaled, out_dir / "search-results-1920x1280.png", (1920, 1280))


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate App Store submission images for SpamSniper.")
    parser.add_argument(
        "--target",
        choices=["iphone", "ipad", "header", "search-results", "all"],
        default="all",
        help="Target asset group to render (default: all)",
    )
    args = parser.parse_args()

    if not CHROME_BIN.exists():
        sys.exit(f"Google Chrome not found at {CHROME_BIN}")

    if args.target in ("iphone", "all"):
        generate_device_set("iphone")
    if args.target in ("ipad", "all"):
        generate_device_set("ipad")
    if args.target in ("header", "all"):
        generate_headers()
    if args.target in ("search-results", "all"):
        generate_search_results()

    print("\nDone.")


if __name__ == "__main__":
    main()
