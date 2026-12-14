# Snowfall for Windows

A native Windows desktop snow app inspired by [snowfallmac.com](https://snowfallmac.com) (part of the unified [snowfall](https://github.com/shahvajra7-lgtm/snowfall) repository). Renders 3D-shaded falling snow, window & Taskbar accumulation, growing icicles, cursor-interactive snowmen, and a snowplow animation in a transparent click-through overlay.

## Features

- **Transparent Click-Through Overlay (`PerMonitorV2` HiDPI)**: Renders smoothly over your Windows 10/11 desktop across single or multi-monitor setups without interfering with clicks or typing.
- **Window & Taskbar Snow Accumulation**: Uses `EnumWindows` + `DwmGetWindowAttribute(DWMWA_EXTENDED_FRAME_BOUNDS)` + Z-order occlusion so snow drifts sit flush on visible window title bars and the Windows Taskbar.
- **Window Physics**: Moving fast, shaking, resizing, or closing a window causes accumulated snow to slosh, slide off, and tumble down into particles.
- **Growing Icicles**: Stationary windows grow translucent icicles along their bottom edges that snap into falling ice shards when moved or closed.
- **Cursor-Interactive Snowmen & Snowball Building**:
  - Rub or drag your cursor along snow on the Taskbar, screen bottom, or windows (or hold `Alt` while moving along a shelf) to roll 3D-shaded snowballs that grow and hop-stack into a snowman.
  - Standing snowmen track your cursor, wave when hovered, playfully toss snowballs (which you can swat mid-air!), and topple when clicked or swiped.
- **Snowplow Clear Animation**: Clicking **Clear Snow** dispatches animated snowplow trucks across the Taskbar, screen bottom, and snow-covered windows—scooping drifts into flying spray and snapping icicles.
- **System Tray Controls**: Includes presets (`Flurry`, `Cozy`, `Blizzard`), live sliders (`Intensity`, `Flake Size`, `Fall Speed`, `Wind`, `Drift Depth`), feature toggles, fullscreen app pause, battery saver mode, and Launch at Windows Startup.

---

## Download & Run (Windows 10 / 11)

1. Go to [**Releases**](https://github.com/shahvajra7-lgtm/snowfall/releases) and download **`Snowfall-Windows-x64.zip`** *(for Intel/AMD laptops)* or **`Snowfall-Windows-arm64.zip`** *(for ARM64/Snapdragon laptops)*.
2. Extract **`Snowfall.exe`** (self-contained single executable—no extra .NET install required) and double-click it.
3. If **Windows SmartScreen** shows *"Windows protected your PC"* on this unsigned open-source app, click **More info** → **Run anyway**.
4. Click the **snowflake icon** in your bottom-right **System Tray** (or `^` overflow tray) to open controls.

## Build from Source

Requires the [.NET 8 SDK](https://dotnet.microsoft.com/download/dotnet/8.0) on Windows:

```powershell
git clone https://github.com/shahvajra7-lgtm/snowfall.git
cd snowfall/windows

# Run core simulation & physics tests
dotnet run --project tests/SnowfallCore.Tests/SnowfallCore.Tests.csproj

# Publish standalone self-contained Snowfall.exe
dotnet publish src/SnowfallApp/SnowfallApp.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -o publish
```

## License

MIT — see [LICENSE](../LICENSE).
