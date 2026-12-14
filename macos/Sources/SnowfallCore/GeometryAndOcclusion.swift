import Foundation
import CoreGraphics

/// Screen-local 2D point in points, top-left origin, +Y downward.
public struct SimPoint: Equatable, Sendable {
    public var x: Float
    public var y: Float

    public init(x: Float, y: Float) {
        self.x = x
        self.y = y
    }
}

/// Screen-local axis-aligned rectangle in points, top-left origin, +Y downward.
public struct SimRect: Equatable, Sendable {
    public var x: Float
    public var y: Float
    public var width: Float
    public var height: Float

    public init(x: Float, y: Float, width: Float, height: Float) {
        self.x = x
        self.y = y
        self.width = max(0, width)
        self.height = max(0, height)
    }

    public var minX: Float { x }
    public var maxX: Float { x + width }
    public var minY: Float { y }
    public var maxY: Float { y + height }
    public var midX: Float { x + width * 0.5 }
    public var midY: Float { y + height * 0.5 }

    public func contains(x px: Float, y py: Float) -> Bool {
        px >= minX && px <= maxX && py >= minY && py <= maxY
    }

    public func intersects(_ other: SimRect) -> Bool {
        minX < other.maxX && maxX > other.minX && minY < other.maxY && maxY > other.minY
    }

    public func intersection(_ other: SimRect) -> SimRect? {
        let ix0 = max(minX, other.minX)
        let iy0 = max(minY, other.minY)
        let ix1 = min(maxX, other.maxX)
        let iy1 = min(maxY, other.maxY)
        guard ix1 > ix0, iy1 > iy0 else { return nil }
        return SimRect(x: ix0, y: iy0, width: ix1 - ix0, height: iy1 - iy0)
    }
}

/// Closed-open 1D horizontal segment `[start, end)` in screen-local X coordinates.
public struct Span1D: Equatable, Sendable {
    public var start: Float
    public var end: Float

    public init(start: Float, end: Float) {
        self.start = start
        self.end = end
    }

    public var length: Float { max(0, end - start) }

    public func contains(_ x: Float) -> Bool {
        x >= start && x <= end
    }

    /// Subtracts an occluding interval `[cutStart, cutEnd)` from `self`.
    public func subtracting(start cutStart: Float, end cutEnd: Float) -> [Span1D] {
        if cutEnd <= start || cutStart >= end {
            return [self]
        }
        var result: [Span1D] = []
        if cutStart > start {
            result.append(Span1D(start: start, end: cutStart))
        }
        if cutEnd < end {
            result.append(Span1D(start: cutEnd, end: end))
        }
        return result
    }
}

public enum SurfaceID: Hashable, Sendable {
    case window(UInt32)
    case dock
    case screenBottom
    case menuBar
}

public struct WindowSnapshot: Equatable, Sendable {
    public var id: UInt32
    public var ownerName: String
    public var frame: SimRect
    public var layer: Int
    public var isFullscreen: Bool

    public init(
        id: UInt32,
        ownerName: String,
        frame: SimRect,
        layer: Int = 0,
        isFullscreen: Bool = false
    ) {
        self.id = id
        self.ownerName = ownerName
        self.frame = frame
        self.layer = layer
        self.isFullscreen = isFullscreen
    }
}

public struct DisplayLayout: Equatable, Sendable {
    public var screenSize: SimPoint
    public var menuBarHeight: Float
    /// Dock top shelf rectangle (screen-local Y-down), if Dock is visible on bottom.
    public var dockRect: SimRect?
    /// True if an app window is covering this display in fullscreen mode.
    public var hasFullscreenApp: Bool
    /// Z-ordered front-to-back normal windows visible on this display.
    public var windows: [WindowSnapshot]

    public init(
        screenSize: SimPoint,
        menuBarHeight: Float = 25,
        dockRect: SimRect? = nil,
        hasFullscreenApp: Bool = false,
        windows: [WindowSnapshot] = []
    ) {
        self.screenSize = screenSize
        self.menuBarHeight = menuBarHeight
        self.dockRect = dockRect
        self.hasFullscreenApp = hasFullscreenApp
        self.windows = windows
    }
}

public enum CoordinateMapper {
    /// Converts a CoreGraphics global window rect (top-left primary screen origin, Y-down)
    /// into AppKit global coordinates (bottom-left primary screen origin, Y-up).
    public static func cgRectToAppKitGlobal(_ cgRect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        let appKitY = primaryScreenHeight - cgRect.origin.y - cgRect.height
        return CGRect(x: cgRect.origin.x, y: appKitY, width: cgRect.width, height: cgRect.height)
    }

    /// Converts an AppKit global rect into screen-local top-left Y-down `SimRect`.
    public static func appKitGlobalToScreenLocal(_ rect: CGRect, screenFrame: CGRect) -> SimRect {
        let localX = Float(rect.origin.x - screenFrame.origin.x)
        let localTopY = Float(screenFrame.maxY - rect.maxY)
        return SimRect(x: localX, y: localTopY, width: Float(rect.width), height: Float(rect.height))
    }

    /// Converts an AppKit global point (like `NSEvent.mouseLocation`) into screen-local top-left Y-down `SimPoint`.
    public static func appKitPointToScreenLocal(_ point: CGPoint, screenFrame: CGRect) -> SimPoint {
        let localX = Float(point.x - screenFrame.origin.x)
        let localY = Float(screenFrame.maxY - point.y)
        return SimPoint(x: localX, y: localY)
    }
}

public struct ResolvedWindowSpans: Equatable, Sendable {
    public var window: WindowSnapshot
    /// Unoccluded segments along the window's top edge (where snow lands & sits).
    public var topSpans: [Span1D]
    /// Unoccluded segments along the window's bottom edge (where icicles hang).
    public var bottomSpans: [Span1D]
}

public enum OcclusionSolver {
    /// Computes visible (unoccluded) top and bottom edge spans for a Z-ordered front-to-back window list.
    /// `cornerInset` keeps snow drifts cleanly inside macOS rounded window corners.
    public static func resolveWindowSpans(
        windowsFrontToBack: [WindowSnapshot],
        screenWidth: Float,
        screenHeight: Float,
        menuBarHeight: Float,
        cornerInset: Float = 8.0,
        minSpanWidth: Float = 16.0
    ) -> [ResolvedWindowSpans] {
        var resolved: [ResolvedWindowSpans] = []
        resolved.reserveCapacity(windowsFrontToBack.count)

        var occluders: [SimRect] = []
        occluders.reserveCapacity(windowsFrontToBack.count)

        for win in windowsFrontToBack {
            let f = win.frame
            let inset = min(cornerInset, f.width * 0.15)
            let left = max(0, f.minX + inset)
            let right = min(screenWidth, f.maxX - inset)

            var topSpans: [Span1D] = []
            var bottomSpans: [Span1D] = []

            if right - left >= minSpanWidth {
                // Only allow top-edge accumulation if top edge is visible below the menu bar and above screen bottom.
                if f.minY >= max(0, menuBarHeight - 2.0) && f.minY <= screenHeight - 8.0 {
                    topSpans = subtractOccluders(
                        initial: Span1D(start: left, end: right),
                        edgeY: f.minY,
                        toleranceY: 3.0,
                        occluders: occluders,
                        minSpanWidth: minSpanWidth
                    )
                }

                // Bottom edge is visible for icicles if inside screen vertical bounds.
                if f.maxY >= menuBarHeight + 20.0 && f.maxY <= screenHeight - 10.0 {
                    bottomSpans = subtractOccluders(
                        initial: Span1D(start: left, end: right),
                        edgeY: f.maxY,
                        toleranceY: 4.0,
                        occluders: occluders,
                        minSpanWidth: minSpanWidth
                    )
                }
            }

            resolved.append(ResolvedWindowSpans(window: win, topSpans: topSpans, bottomSpans: bottomSpans))
            occluders.append(f)
        }

        return resolved
    }

    public static func subtractOccluders(
        initial: Span1D,
        edgeY: Float,
        toleranceY: Float,
        occluders: [SimRect],
        minSpanWidth: Float
    ) -> [Span1D] {
        var spans = [initial]
        for occ in occluders {
            guard occ.minY <= edgeY + toleranceY && occ.maxY >= edgeY - toleranceY else {
                continue
            }
            var next: [Span1D] = []
            next.reserveCapacity(spans.count + 1)
            for span in spans {
                next.append(contentsOf: span.subtracting(start: occ.minX, end: occ.maxX))
            }
            spans = next
            if spans.isEmpty { break }
        }
        return spans.filter { $0.length >= minSpanWidth }
    }
}
