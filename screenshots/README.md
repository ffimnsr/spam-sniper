# Screenshots

Captured from the SpamSniper iOS app running in the iOS 26.5 Simulator (dark appearance, status bar pinned to 9:41).

- `iphone/` — iPhone 17 Pro (402 × 874 pt, 1206 × 2622 px)
- `ipad/` — iPad Pro 13-inch (M5) (1032 × 1376 pt, 2064 × 2752 px)

Both folders contain the same set of screens:

| File | Screen |
| --- | --- |
| `01-home.png` | Home / Command Center |
| `02-settings.png` | Settings |
| `03-trusted-keys.png` | Settings → Trusted Keys |
| `04-sync-diagnostics.png` | Settings → Sync Diagnostics |
| `05-blocklists.png` | Choose Blocklists |
| `06-search.png` | Number Search |
| `07-about.png` | About |
| `08-add-repository.png` | Add Repository sheet |
| `09-add-personal-entry.png` | Add to Personal List sheet |
| `10-import-trusted-key.png` | Import Key sheet |

## Regenerating

The app target is iPhone-only (`TARGETED_DEVICE_FAMILY = 1`), so the iPad set was built with
`TARGETED_DEVICE_FAMILY="1,2"` passed to `xcodebuild`; no project settings were changed.

```sh
xcodebuild -project SpamSniper/SpamSniper.xcodeproj \
  -scheme SpamSniper \
  -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/ScreenshotDD \
  build

xcrun simctl boot <device-udid>
xcrun simctl install <device-udid> build/ScreenshotDD/Build/Products/Debug-iphonesimulator/SpamSniper.app
xcrun simctl launch <device-udid> com.vastorigins.app.SpamSniper
xcrun simctl io <device-udid> screenshot screenshots/iphone/01-home.png
```
