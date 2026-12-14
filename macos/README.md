# Snowfall for Mac

A native Swift & Metal macOS menu-bar app that brings interactive falling snow, window accumulation, icicles, snowmen, and a snowplow animation to your desktop—inspired by [snowfallmac.com](https://snowfallmac.com).

## Features

- **GPU-Accelerated Metal Rendering (`MTKView`)**: 3D-shaded snow drifts, translucent glacial icicles, 6-fold crystalline snowflakes, soft atmospheric bokeh flakes, and 3D-lit snowmen, snowballs, and snowplow trucks (with a CoreGraphics fallback if Metal is unavailable).
- **Window, Dock & Menu Bar Accumulation**: Tracks visible window bounds via `CGWindowListCopyWindowInfo` (no Screen Recording permission or pixel capture) and clips drifts/icicles to unoccluded window edges in front-to-back Z-order.
- **Realistic Window Physics**: Dragging fast, shaking, or closing a window causes accumulated snow to slosh, slide off, and tumble down into particles.
- **Growing Icicles**: Stationary windows grow translucent icicles along their bottom edges that snap into falling ice shards when moved or closed.
- **Cursor-Interactive Snowmen & Snowball Building**:
  - Rub or drag your cursor along snow on the Dock, screen bottom, or windows (or hold Option `⌥` while moving along a shelf) to roll 3D-shaded snowballs that grow and hop-stack into a snowman.
  - Standing snowmen track your cursor, wave when hovered, playfully toss snowballs (which you can swat mid-air with your cursor!), and topple when clicked or swiped.
- **Snowplow Clear Animation**: Clicking **Clear Snow** dispatches animated snowplow trucks across the Dock, screen bottom, menu bar frost, and snow-covered windows—scooping drifts into flying spray and snapping icicles.
- **Menu-Bar Utility (`LSUIElement`)**: Includes presets (`Flurry`, `Cozy`, `Blizzard`), live sliders (`Intensity`, `Flake Size`, `Fall Speed`, `Wind`, `Drift Depth`), feature toggles, multi-display support, fullscreen app pause, battery saver mode, and Launch at Login.

---

## Install on Mac (macOS 13+, Apple Silicon & Intel)

### Option 1: Download Pre-Built Universal App (`.dmg`)
1. Go to [**Releases**](https://github.com/shahvajra7-lgtm/snowfall/releases) and download **`Snowfall-macOS.dmg`**.
2. Open **`Snowfall-macOS.dmg`** and drag **`Snowfall.app`** into **Applications**.
3. Double-click **Snowfall** from Applications. Because this free open-source release is not Apple-notarized (no paid Apple Developer ID), macOS shows **"Snowfall.app" Not Opened** on first launch. To open it safely:
   - **No Terminal (macOS 13–15+):**
     1. Click **Done** on the popup *(do not click Move to Bin)*.
     2. Open **System Settings → Privacy & Security**, scroll down to **Security**, and click **Open Anyway** next to `"Snowfall.app" was blocked...`.
     3. Authenticate with Touch ID / password and click **Open**.
   - **Or via Terminal:**
     ```bash
     xattr -cr /Applications/Snowfall.app
     open /Applications/Snowfall.app
     ```
4. Look for the **snowflake icon** (`❄️`) in your top-right menu bar to open controls (right-click or Option-click the icon to quickly pause/resume).

### Option 2: Build from Source

Requires macOS 13+ with Xcode or Apple Command Line Tools (`swift`).

```bash
git clone https://github.com/shahvajra7-lgtm/snowfall.git
cd snowfall/macos

# Build Universal Snowfall.app (arm64 + x86_64) & build/Snowfall-macOS.dmg
chmod +x build_app.sh
./build_app.sh

# Launch
open build/Snowfall.app
```

#### Running Tests
```bash
# Standard Xcode toolchain
swift test

# Apple Command Line Tools without Xcode.app
swift test --disable-sandbox -Xswiftc -load-plugin-library -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib
```

## License

MIT — see [LICENSE](../LICENSE).
