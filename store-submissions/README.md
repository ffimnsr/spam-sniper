# Store Submissions

App Store Connect marketing assets for SpamSniper, generated from the raw app captures in [`../screenshots/`](../screenshots/) using the app's dark theme palette ([`ContentViewTheme.swift`](../SpamSniper/SpamSniper/ContentViewTheme.swift)).

All generated PNGs are 8-bit RGB with no alpha channel (App Store Connect compliant).

## Apple App Store Connect Supported Dimensions Reference

Kept here as the canonical local reference:

| Asset Type | Supported Sizes (px) | Generated in This Directory |
| --- | --- | --- |
| **iPhone App Previews** | `1920 × 886`, `886 × 1920` | *(video previews — reference only)* |
| **iPhone App Screenshots** | `2556 × 1179`, `1179 × 2556`, `2622 × 1206`, `1206 × 2622` | `iphone/` — **`1206 × 2622`** |
| **iPad App Previews** | `1600 × 1200`, `1200 × 1600` | *(video previews — reference only)* |
| **iPad App Screenshots** | `2732 × 2048`, `2048 × 2732`, `2752 × 2064`, `2064 × 2752` | `ipad/` — **`2064 × 2752`** |
| **Header Image** | `5244 × 2950`, `3840 × 1646` | `header/` — **`5244 × 2950`**, **`3840 × 1646`** |
| **Search Results Image** | `5244 × 2950`, `3840 × 2560`, `1920 × 1280` | `search-results/` — **`5244 × 2950`**, **`3840 × 2560`**, **`1920 × 1280`** |

## Directory Contents

### App Screenshots (`iphone/` & `ipad/`)

Slides `01`–`02` and `04`–`05` are rendered as seamless panoramic compositions where the angled hero device spans diagonally across the boundary between adjacent App Store images:

| # | File | Composition | Source Screenshot(s) |
| --- | --- | --- | --- |
| 1 | `01-hero-protection.png` | Diagonal span left (`01` ╲ `02`) | `01-home.png` |
| 2 | `02-regional-blocklists.png` | Diagonal span right (`01` ╲ `02`) | `01-home.png`, `05-blocklists.png` |
| 3 | `03-protection-modes.png` | Upright feature showcase | `02-settings.png` |
| 4 | `04-number-search.png` | Diagonal span left (`04` ╲ `05`) | `06-search.png` |
| 5 | `05-personal-blocklist.png` | Diagonal span right (`04` ╲ `05`) | `06-search.png`, `09-add-personal-entry.png` |
| 6 | `06-verified-privacy.png` | Layered trust & privacy showcase | `04-sync-diagnostics.png`, `03-trusted-keys.png` |

### Header Images (`header/`)

- `header-5244x2950.png` — **5244 × 2950 px** (16:9 widescreen hero with 3 angled iPhones)
- `header-3840x1646.png` — **3840 × 1646 px** (21:9 cinematic banner with 3 angled iPhones)

### Search Results Images (`search-results/`)

- `search-results-5244x2950.png` — **5244 × 2950 px** (16:9 high-impact search card)
- `search-results-3840x2560.png` — **3840 × 2560 px** (3:2 high-resolution search card)
- `search-results-1920x1280.png` — **1920 × 1280 px** (3:2 standard search card, supersampled from 3840 × 2560)

## Regenerating

After updating any raw captures in `screenshots/iphone/` or `screenshots/ipad/`:

```sh
.venv/bin/python3 scripts/generate-store-submissions.py
```

Or render a single asset group:

```sh
.venv/bin/python3 scripts/generate-store-submissions.py --target iphone
.venv/bin/python3 scripts/generate-store-submissions.py --target ipad
.venv/bin/python3 scripts/generate-store-submissions.py --target header
.venv/bin/python3 scripts/generate-store-submissions.py --target search-results
```
