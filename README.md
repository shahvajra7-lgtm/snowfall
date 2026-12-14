# Snowfall for macOS & Windows

Interactive falling snow, window & dock/taskbar accumulation, growing icicles, cursor-interactive snowmen & snowball rolling, and a snowplow animation—built natively for **macOS** (Swift + Metal) and **Windows** (C# + WPF + SkiaSharp) in one repository, inspired by [snowfallmac.com](https://snowfallmac.com).

## Features

- **Transparent Click-Through Overlay**: Floats seamlessly over open windows, the macOS Dock / Menu Bar, and the Windows Taskbar across single or multi-monitor setups without blocking clicks or typing.
- **3D-Shaded Snow & Window Physics**: Real-time snow drifts accumulate on visible (unoccluded) window edges and slide/tumble down when windows are dragged rapidly, shaken, resized, or closed.
- **Growing Icicles**: Stationary windows grow translucent icicles along their bottom edges that snap into falling ice shards when moved or closed.
- **Cursor-Interactive Snowmen & Snowball Building**:
  - Rub or drag your cursor along snow on the Dock/Taskbar, screen bottom, or windows (or hold `Option`/`Alt` while moving along a shelf) to roll snowballs that grow and hop-stack into a snowman.
  - Standing snowmen track your cursor, wave when hovered, playfully toss snowballs (which you can swat mid-air!), and topple when clicked or swiped.
- **Snowplow Clear Animation**: Clicking **Clear Snow** dispatches animated snowplow trucks across the Dock/Taskbar, screen bottom, and snow-covered windows—scooping drifts into flying spray and snapping icicles.
- **Tray / Menu Bar Controls**: Presets (`Flurry`, `Cozy`, `Blizzard`), live sliders (`Intensity`, `Flake Size`, `Fall Speed`, `Wind`, `Drift Depth`), feature toggles, fullscreen pause, battery saver mode, and launch-at-login/startup.

---

## Download & Install

Grab the latest installers from [**Releases**](https://github.com/shahvajra7-lgtm/snowfall/releases):

### macOS (`Snowfall-macOS.dmg` — Universal Apple Silicon + Intel, macOS 13+)
1. Download **`Snowfall-macOS.dmg`**, open it, and drag **`Snowfall.app`** into **Applications**.
2. On first launch, since this free open-source build is not Apple-notarized, macOS Gatekeeper shows **"Snowfall.app" Not Opened**:
   - **No Terminal:** Click **Done** *(not Move to Bin)* → open **System Settings → Privacy & Security** → scroll to **Security** → click **Open Anyway**.
   - **Or via Terminal:**
     ```bash
     xattr -cr /Applications/Snowfall.app && open /Applications/Snowfall.app
     ```
3. Look for the **snowflake icon** (`❄️`) in your top-right menu bar (right-click or Option-click to pause/resume).

### Windows (`Snowfall-Windows-x64.zip` / `Snowfall-Windows-arm64.zip` — Windows 10/11)
1. Download **`Snowfall-Windows-x64.zip`** *(Intel/AMD laptops)* or **`Snowfall-Windows-arm64.zip`** *(Snapdragon/ARM laptops)*.
2. Extract **`Snowfall.exe`** (self-contained single executable—no extra .NET install required) and double-click it.
3. If **Windows SmartScreen** prompts because this binary is unsigned, click **More info** → **Run anyway**.
4. Look for the **snowflake icon** in your bottom-right **System Tray** (or `^` overflow tray).

---

## Repository Layout & Building from Source

```
snowfall/
├── macos/      # Swift 6 + Metal macOS menu-bar app & tests
└── windows/    # C# / .NET 8 + WPF + SkiaSharp Windows tray app & tests
```

### Build macOS (`macos/`)
```bash
cd macos
swift test
chmod +x build_app.sh
./build_app.sh
open build/Snowfall.app
```
*(If using Apple Command Line Tools without Xcode.app, run tests with `swift test --disable-sandbox -Xswiftc -load-plugin-library -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib`.)*

### Build Windows (`windows/`)
```powershell
cd windows
dotnet run --project tests/SnowfallCore.Tests/SnowfallCore.Tests.csproj
dotnet publish src/SnowfallApp/SnowfallApp.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -o publish
```

## License

MIT — see [LICENSE](LICENSE).
