import AppKit
import CoreGraphics
import Foundation
import IOKit.ps
import SnowfallCore

@MainActor
public final class WindowServerObserver {
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    public init() {}

    public func isOnBatteryOrLowPower() -> Bool {
        if ProcessInfo.processInfo.isLowPowerModeEnabled {
            return true
        }
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(blob)?.takeRetainedValue() as String? else {
            return false
        }
        return type == kIOPSBatteryPowerValue
    }

    public func captureLayouts(for screens: [NSScreen]) -> [CGDirectDisplayID: DisplayLayout] {
        guard let primaryScreen = NSScreen.screens.first else {
            return [:]
        }
        let primaryHeight = primaryScreen.frame.height

        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let rawList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []

        struct RawWindow {
            let id: UInt32
            let owner: String
            let layer: Int
            let appKitRect: CGRect
        }

        var normalWindows: [RawWindow] = []
        var dockWindows: [RawWindow] = []

        for entry in rawList {
            if let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pid == ownPID {
                continue
            }
            let alpha = entry[kCGWindowAlpha as String] as? Double ?? 1.0
            guard alpha > 0.05 else { continue }

            guard let boundsDict = entry[kCGWindowBounds as String] as? [String: Any],
                  let cgRect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  cgRect.width >= 20, cgRect.height >= 14 else {
                continue
            }

            let owner = entry[kCGWindowOwnerName as String] as? String ?? ""
            let layer = entry[kCGWindowLayer as String] as? Int ?? 0
            let wid = entry[kCGWindowNumber as String] as? UInt32 ?? 0
            let appKitRect = CoordinateMapper.cgRectToAppKitGlobal(cgRect, primaryScreenHeight: primaryHeight)

            if layer == 0 {
                // Skip tiny floating pills/tooltips and hidden 1px helper windows
                if appKitRect.width >= 80 && appKitRect.height >= 36 {
                    normalWindows.append(RawWindow(id: wid, owner: owner, layer: layer, appKitRect: appKitRect))
                }
            } else if owner == "Dock" && (layer == 20 || layer == 19) {
                dockWindows.append(RawWindow(id: wid, owner: owner, layer: layer, appKitRect: appKitRect))
            }
        }

        var result: [CGDirectDisplayID: DisplayLayout] = [:]

        for screen in screens {
            guard let displayID = screen.displayID else { continue }
            let sFrame = screen.frame
            let vFrame = screen.visibleFrame
            let menuBarH = max(0, Float(sFrame.maxY - vFrame.maxY))

            // Identify visible windows intersecting this screen in front-to-back order
            var screenWindows: [WindowSnapshot] = []
            var hasFullscreenApp = false

            for rw in normalWindows {
                guard rw.appKitRect.intersects(sFrame) else { continue }
                let localRect = CoordinateMapper.appKitGlobalToScreenLocal(rw.appKitRect, screenFrame: sFrame)

                // Check for native fullscreen app window covering the display
                let coversWidth = localRect.width >= Float(sFrame.width) - 4
                let coversHeight = localRect.height >= Float(sFrame.height) - 4
                let isDesktopBackdrop = rw.owner == "Finder" || rw.owner == "Window Server" || rw.owner == "Wallpaper"
                if coversWidth && coversHeight {
                    if !isDesktopBackdrop {
                        hasFullscreenApp = true
                    }
                    continue
                }

                // Skip invisible full-width backdrop helpers
                if isDesktopBackdrop && localRect.width >= Float(sFrame.width) - 10 && localRect.minY <= 2 {
                    continue
                }

                screenWindows.append(
                    WindowSnapshot(
                        id: rw.id,
                        ownerName: rw.owner,
                        frame: localRect,
                        layer: rw.layer,
                        isFullscreen: false
                    )
                )
            }

            // Detect Dock top shelf on this screen (bottom Dock)
            var dockRect: SimRect? = nil
            for dw in dockWindows where dw.appKitRect.intersects(sFrame) {
                let localDock = CoordinateMapper.appKitGlobalToScreenLocal(dw.appKitRect, screenFrame: sFrame)
                // Bottom Dock pill: positioned in lower quarter, height < 180, width < screen width
                if localDock.minY > Float(sFrame.height) * 0.65 && localDock.height <= 180 && localDock.width >= 80 {
                    // Use the visible inset if smaller/tighter or the actual pill bounds
                    if let existing = dockRect {
                        if localDock.width < existing.width {
                            dockRect = localDock
                        }
                    } else {
                        dockRect = localDock
                    }
                }
            }

            // Fallback to visibleFrame bottom inset if Dock pill window wasn't reported separately
            if dockRect == nil {
                let bottomInset = Float(vFrame.minY - sFrame.minY)
                if bottomInset > 12 {
                    let fallbackW = min(Float(sFrame.width) * 0.72, 900)
                    let fallbackX = (Float(sFrame.width) - fallbackW) * 0.5
                    dockRect = SimRect(
                        x: fallbackX,
                        y: Float(sFrame.height) - bottomInset,
                        width: fallbackW,
                        height: bottomInset
                    )
                }
            }

            result[displayID] = DisplayLayout(
                screenSize: SimPoint(x: Float(sFrame.width), y: Float(sFrame.height)),
                menuBarHeight: menuBarH,
                dockRect: dockRect,
                hasFullscreenApp: hasFullscreenApp,
                windows: screenWindows
            )
        }

        return result
    }
}

public extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}
