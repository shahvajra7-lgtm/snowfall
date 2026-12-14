import AppKit
import CoreGraphics
import Metal
import ServiceManagement
import SwiftUI
import SnowfallCore

@MainActor
private final class SnowmanHitView: NSView {
    var onClicked: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.01).cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        onClicked?()
    }
}

@MainActor
private final class DisplayOverlayController {
    let displayID: CGDirectDisplayID
    var screen: NSScreen
    let window: NSWindow
    let engine: SnowfallEngine
    let metalView: MetalSnowView?
    let softwareView: SoftwareSnowView?
    private var hitWindows: [NSWindow] = []

    init(
        displayID: CGDirectDisplayID,
        screen: NSScreen,
        config: SnowfallConfig,
        metalDevice: MTLDevice?
    ) {
        self.displayID = displayID
        self.screen = screen
        let size = SimPoint(x: Float(screen.frame.width), y: Float(screen.frame.height))
        self.engine = SnowfallEngine(screenSize: size, config: config)

        let win = NSWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = false
        win.ignoresMouseEvents = true
        win.isReleasedWhenClosed = false
        win.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 1)
        win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

        let bounds = NSRect(origin: .zero, size: screen.frame.size)
        if let dev = metalDevice, let mView = MetalSnowView(frame: bounds, device: dev) {
            self.metalView = mView
            self.softwareView = nil
            win.contentView = mView
        } else {
            let sView = SoftwareSnowView(frame: bounds)
            self.metalView = nil
            self.softwareView = sView
            win.contentView = sView
        }

        self.window = win
    }

    var isUsingMetal: Bool { metalView != nil }

    func setFPS(_ fps: Int) {
        metalView?.preferredFramesPerSecond = fps
        softwareView?.setTargetFPS(fps)
    }

    func updateScreenFrame(_ newScreen: NSScreen) {
        self.screen = newScreen
        window.setFrame(newScreen.frame, display: false)
        let localBounds = NSRect(origin: .zero, size: newScreen.frame.size)
        metalView?.frame = localBounds
        softwareView?.frame = localBounds
        engine.updateScreenSize(SimPoint(x: Float(newScreen.frame.width), y: Float(newScreen.frame.height)))
    }

    func show() {
        window.orderFrontRegardless()
    }

    func syncHitWindows(rects: [SimRect], config: SnowfallConfig, isPaused: Bool) {
        guard config.isRunning && config.snowmenEnabled && !isPaused else {
            for hw in hitWindows { hw.orderOut(nil) }
            return
        }

        while hitWindows.count < rects.count {
            let hw = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 52, height: 64),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false,
                screen: screen
            )
            hw.isOpaque = false
            hw.backgroundColor = .clear
            hw.hasShadow = false
            hw.ignoresMouseEvents = false
            hw.isReleasedWhenClosed = false
            hw.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
            hw.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            hw.contentView = SnowmanHitView(frame: NSRect(x: 0, y: 0, width: 52, height: 64))
            hitWindows.append(hw)
        }

        for i in 0..<hitWindows.count {
            let hw = hitWindows[i]
            if i < rects.count {
                let r = rects[i]
                let appKitRect = NSRect(
                    x: screen.frame.origin.x + CGFloat(r.x),
                    y: screen.frame.maxY - CGFloat(r.maxY),
                    width: CGFloat(r.width),
                    height: CGFloat(r.height)
                )
                hw.setFrame(appKitRect, display: false)
                if let hv = hw.contentView as? SnowmanHitView {
                    hv.frame = NSRect(origin: .zero, size: appKitRect.size)
                    let center = SimPoint(x: r.midX, y: r.midY)
                    hv.onClicked = { [weak self] in
                        _ = self?.engine.knockDownSnowman(at: center)
                    }
                }
                hw.orderFrontRegardless()
            } else {
                hw.orderOut(nil)
            }
        }
    }

    func teardown() {
        softwareView?.stopLoop()
        for hw in hitWindows {
            hw.orderOut(nil)
            hw.close()
        }
        hitWindows.removeAll()
        window.orderOut(nil)
        window.close()
    }
}

@MainActor
public final class SnowfallAppDelegate: NSObject, NSApplicationDelegate {
    private let viewModel = SnowfallViewModel()
    private let windowObserver = WindowServerObserver()
    private let metalDevice = MTLCreateSystemDefaultDevice()

    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var overlays: [CGDirectDisplayID: DisplayOverlayController] = [:]

    private var cachedLayouts: [CGDirectDisplayID: DisplayLayout] = [:]
    private var lastLayoutCaptureTime: CFTimeInterval = 0
    private var lastStatsUpdateTime: CFTimeInterval = 0
    private var cachedBatteryStatus: Bool = false
    private var lastBatteryCheckTime: CFTimeInterval = 0
    private var eventMonitor: Any?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        setupStatusItemAndPopover()
        setupViewModelBindings()
        rebuildOverlays()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    public func applicationWillTerminate(_ notification: Notification) {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        for overlay in overlays.values {
            overlay.teardown()
        }
        overlays.removeAll()
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func setupStatusItemAndPopover() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "snowflake", accessibilityDescription: "Snowfall")
            button.image?.isTemplate = true
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            updateStatusItemAppearance()
        }

        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.contentViewController = NSHostingController(rootView: MenuBarPopoverView(viewModel: viewModel))
        self.popover = pop

        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                if let self, self.popover.isShown {
                    self.popover.performClose(nil)
                }
            }
        }
    }

    private func setupViewModelBindings() {
        let isAppBundle = Bundle.main.bundleURL.pathExtension == "app"
        viewModel.canToggleLaunchAtLogin = isAppBundle
        if isAppBundle {
            viewModel.launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
        viewModel.rendererName = (metalDevice != nil) ? "Metal GPU" : "Quartz"

        viewModel.onConfigChanged = { [weak self] newConfig in
            guard let self else { return }
            let multiChanged = (self.overlays.count > 1 && !newConfig.multiMonitorEnabled)
                || (self.overlays.count <= 1 && newConfig.multiMonitorEnabled && NSScreen.screens.count > 1)
            for overlay in self.overlays.values {
                overlay.engine.config = newConfig
            }
            if multiChanged {
                self.rebuildOverlays()
            }
            self.updatePowerFPS()
            self.updateStatusItemAppearance()
        }

        viewModel.onSpawnSnowman = { [weak self] in
            guard let self else { return }
            let targetScreens = self.activeScreens()
            let layouts = self.windowObserver.captureLayouts(for: targetScreens)
            if let primary = targetScreens.first,
               let did = primary.displayID,
               let overlay = self.overlays[did],
               let layout = layouts[did] {
                _ = overlay.engine.spawnSnowman(layout: layout)
            }
        }

        viewModel.onClearSnow = { [weak self] in
            guard let self else { return }
            let targetScreens = self.activeScreens()
            let layouts = self.windowObserver.captureLayouts(for: targetScreens)
            for screen in targetScreens {
                guard let did = screen.displayID, let overlay = self.overlays[did] else { continue }
                let layout = layouts[did] ?? DisplayLayout(
                    screenSize: SimPoint(x: Float(screen.frame.width), y: Float(screen.frame.height))
                )
                overlay.engine.triggerSnowplowClear(layout: layout)
            }
        }

        viewModel.onToggleLaunchAtLogin = { [weak self] enable in
            guard let self, self.viewModel.canToggleLaunchAtLogin else { return }
            do {
                if enable {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
                self.viewModel.launchAtLogin = (SMAppService.mainApp.status == .enabled)
            } catch {
                NSLog("Failed to update Launch at Login: %@", error.localizedDescription)
                self.viewModel.launchAtLogin = (SMAppService.mainApp.status == .enabled)
            }
        }

        viewModel.onQuit = {
            NSApp.terminate(nil)
        }
    }

    private func updateStatusItemAppearance() {
        statusItem?.button?.appearsDisabled = !viewModel.config.isRunning
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if let event = NSApp.currentEvent,
           event.type == .rightMouseUp || event.modifierFlags.contains(.option) {
            viewModel.config.isRunning.toggle()
            return
        }

        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @objc private func screensDidChange() {
        rebuildOverlays()
    }

    private func activeScreens() -> [NSScreen] {
        let all = NSScreen.screens
        if viewModel.config.multiMonitorEnabled {
            return all
        }
        if let main = all.first {
            return [main]
        }
        return []
    }

    private func rebuildOverlays() {
        let screens = activeScreens()
        var desiredIDs = Set<CGDirectDisplayID>()

        for screen in screens {
            guard let did = screen.displayID else { continue }
            desiredIDs.insert(did)

            if let existing = overlays[did] {
                existing.updateScreenFrame(screen)
            } else {
                let ctrl = DisplayOverlayController(
                    displayID: did,
                    screen: screen,
                    config: viewModel.config,
                    metalDevice: metalDevice
                )
                let frameProvider: (Float) -> RenderFrameData = { [weak self, weak ctrl] dt in
                    guard let self, let ctrl else { return .empty }
                    return self.stepOverlay(ctrl, dt: dt)
                }
                ctrl.metalView?.frameProvider = frameProvider
                ctrl.softwareView?.frameProvider = frameProvider
                ctrl.show()
                overlays[did] = ctrl
            }
        }

        for (did, ctrl) in overlays where !desiredIDs.contains(did) {
            ctrl.teardown()
            overlays.removeValue(forKey: did)
        }

        if let firstOverlay = overlays.values.first {
            viewModel.rendererName = firstOverlay.isUsingMetal ? "Metal GPU" : "Quartz"
        }
        updatePowerFPS()
    }

    private func updatePowerFPS() {
        let now = CACurrentMediaTime()
        if now - lastBatteryCheckTime > 4.0 {
            cachedBatteryStatus = windowObserver.isOnBatteryOrLowPower()
            lastBatteryCheckTime = now
        }
        let fps: Int
        if !viewModel.config.isRunning {
            fps = 12
        } else if viewModel.config.batterySaverEnabled && cachedBatteryStatus {
            fps = 30
        } else {
            fps = 60
        }
        for overlay in overlays.values {
            overlay.setFPS(fps)
        }
    }

    private func stepOverlay(_ ctrl: DisplayOverlayController, dt: Float) -> RenderFrameData {
        let now = CACurrentMediaTime()
        if now - lastLayoutCaptureTime >= 0.015 {
            cachedLayouts = windowObserver.captureLayouts(for: activeScreens())
            lastLayoutCaptureTime = now
        }
        if now - lastBatteryCheckTime > 5.0 {
            cachedBatteryStatus = windowObserver.isOnBatteryOrLowPower()
            lastBatteryCheckTime = now
            updatePowerFPS()
        }

        let layout = cachedLayouts[ctrl.displayID] ?? DisplayLayout(
            screenSize: SimPoint(x: Float(ctrl.screen.frame.width), y: Float(ctrl.screen.frame.height))
        )

        let globalMouse = NSEvent.mouseLocation
        let cursorPos: SimPoint? = ctrl.screen.frame.contains(globalMouse)
            ? CoordinateMapper.appKitPointToScreenLocal(globalMouse, screenFrame: ctrl.screen.frame)
            : nil
        let leftMouseDown = CGEventSource.buttonState(.combinedSessionState, button: .left)
        let optionKeyDown = NSEvent.modifierFlags.contains(.option)

        let frame = ctrl.engine.step(
            dt: dt,
            layout: layout,
            cursorPos: cursorPos,
            isLeftMouseDown: leftMouseDown,
            isOptionKeyDown: optionKeyDown,
            isOnBatteryOrLowPower: cachedBatteryStatus
        )

        ctrl.syncHitWindows(
            rects: frame.interactiveSnowmanRects,
            config: ctrl.engine.config,
            isPaused: frame.isPausedForFullscreen
        )

        // Update HUD stats periodically without hammering SwiftUI
        if ctrl.displayID == activeScreens().first?.displayID, now - lastStatsUpdateTime >= 0.25 {
            lastStatsUpdateTime = now
            var totalFlakes = 0
            var totalIcicles = 0
            var totalSnowmen = 0
            var anyFullscreen = false
            for o in overlays.values {
                totalFlakes += o.engine.particles.particles.count
                totalIcicles += o.engine.icicleGroups.values.reduce(0) { $0 + $1.icicles.count }
                totalSnowmen += o.engine.snowmanSystem.snowmen.count
            }
            anyFullscreen = frame.isPausedForFullscreen
            viewModel.activeFlakeCount = totalFlakes
            viewModel.activeIcicleCount = totalIcicles
            viewModel.activeSnowmanCount = totalSnowmen
            viewModel.isPausedForFullscreen = anyFullscreen
        }

        return frame
    }
}
