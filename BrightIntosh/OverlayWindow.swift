//
//  OverlayWindow.swift
//  BrightIntosh
//
//  Created by Niklas Rousset on 13.07.23.
//

import Cocoa
import OSLog

let overlayLogger = Logger(
    subsystem: "Overlay Window",
    category: "Core"
)

class OverlayWindow: NSPanel {
    
    var overlay: Overlay?
    var fullsize: Bool
    var overlayClearColorValue: Double

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    
    init(fullsize: Bool = false, overlayClearColorValue: Double = 1.6) {
        self.fullsize = fullsize
        self.overlayClearColorValue = overlayClearColorValue
        let rect = NSRect(x: 0, y: 0, width: 1, height: 1)
        
        
        if fullsize {
            super.init(
                contentRect: rect,
                styleMask: [.fullSizeContentView, .borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        } else {
            super.init(
                contentRect: rect,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            // Capturing some applications can reorder their windows at the shielding level.
            // Keep the HDR trigger just above shielding so it remains unobscured.
            level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 1)
            canHide = false
            isMovable = false
            isMovableByWindowBackground = false
            isReleasedWhenClosed = false
            alphaValue = 1
        }

        // Keep overlays eligible to appear alongside native fullscreen apps and across Spaces.
        // Do not set `isFloatingPanel = true`, which would overwrite the explicit window level above.
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.stationary, .canJoinAllSpaces, .ignoresCycle, .canJoinAllApplications, .fullScreenAuxiliary]
        
        animationBehavior = .none
        isOpaque = false
        hasShadow = false
        backgroundColor = NSColor.clear
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
    }
    
    func addMetalOverlay(screen: NSScreen, onFirstFrameRendered: (() -> Void)? = nil) {
        installMetalOverlay(screen: screen, onFirstFrameRendered: onFirstFrameRendered)
    }
    
    func screenUpdate(screen: NSScreen) {
        overlay?.screenUpdate(screen: screen)
    }
    
    func setOverlayClearColorValue(_ value: Double) {
        overlayClearColorValue = value
        overlay?.setClearColorValue(value)
    }

    @discardableResult
    func advanceEDRRequestStep() -> Int {
        overlay?.advanceEDRRequestStep() ?? 0
    }

    @discardableResult
    func resetEDRRequestStep() -> Bool {
        overlay?.resetEDRRequestStep() ?? false
    }

    func setHighFrequencyRendering(_ enabled: Bool) {
        overlay?.setHighFrequencyRendering(enabled)
    }
    
    private func installMetalOverlay(screen: NSScreen, onFirstFrameRendered: (() -> Void)?) {
        overlay = Overlay(
            frame: NSRect(origin: .zero, size: frame.size),
            multiplyCompositing: self.fullsize,
            clearColorValue: overlayClearColorValue
        )
        overlay?.onFirstFrameRendered = onFirstFrameRendered
        overlay?.screenUpdate(screen: screen)
        overlay?.autoresizingMask = [.width, .height]
        contentView = overlay
    }
}

final class OverlayWindowController: NSWindowController, NSWindowDelegate {
    
    let fullsize: Bool
    public private(set) var screen: NSScreen
    var onOcclusionStateChanged: ((Bool) -> Void)?

    private var currentAnchorIndex: Int
    private var isRepositioning = false
    private var openedAt: Date?
    private var lastOcclusionRecoveryDate: Date?
    private var consecutiveOcclusionRelocations = 0
    private var didLogAllAnchorsOccluded = false
    private let initialOcclusionGraceInterval: TimeInterval = 0.5
    private let minimumOcclusionRecoveryInterval: TimeInterval = 1.5
    private let allAnchorsOccludedRetryInterval: TimeInterval = 30
    
    init(
        screen: NSScreen,
        fullsize: Bool = false,
        overlayClearColorValue: Double = 1.6,
        initialAnchorIndex: Int = 0
    ) {
        self.screen = screen
        self.fullsize = fullsize
        let anchorCount = Self.triggerAnchors(for: screen).count
        self.currentAnchorIndex = anchorCount > 0 ? (max(0, initialAnchorIndex) % anchorCount) : 0
        let overlayWindow = OverlayWindow(fullsize: fullsize, overlayClearColorValue: overlayClearColorValue)
        overlayWindow.title = "BrightIntosh Overlay \(String(describing: screen.displayId))"
        
        super.init(window: overlayWindow)
        overlayWindow.delegate = self
    }
    
    func open(rect: NSRect) {
        guard let window = self.window as? OverlayWindow else {
            return
        }
        isRepositioning = true
        window.setFrame(rect, display: true)
        isRepositioning = false
        
        if !fullsize {
            reposition(screen: screen)
        }
        
        if fullsize {
            window.alphaValue = 0
        }
        
        window.addMetalOverlay(screen: screen) { [weak window] in
            window?.alphaValue = 1
        }
        window.displayIfNeeded()
        openedAt = Date()
        window.orderFrontRegardless()
        window.overlay?.draw()
        
        if fullsize {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak window] in
                window?.alphaValue = 1
            }
        }
    }
    
    func updateScreen(screen: NSScreen) {
        self.screen = screen
        
        guard let window = self.window as? OverlayWindow else {
            return
        }
                
        window.screenUpdate(screen: screen)
        window.orderFrontRegardless()
        
        if !fullsize {
            reposition(screen: screen)
        }
    }
    
    func setOverlayClearColorValue(_ value: Double) {
        guard let window = self.window as? OverlayWindow else {
            return
        }
        window.setOverlayClearColorValue(value)
    }

    @discardableResult
    func advanceEDRRequestStep() -> Int {
        guard let window = self.window as? OverlayWindow else { return 0 }
        window.orderFrontRegardless()
        return window.advanceEDRRequestStep()
    }

    @discardableResult
    func resetEDRRequestStep() -> Bool {
        (self.window as? OverlayWindow)?.resetEDRRequestStep() ?? false
    }

    func setHighFrequencyRendering(_ enabled: Bool) {
        (self.window as? OverlayWindow)?.setHighFrequencyRendering(enabled)
    }

    func orderFrontOnActiveSpace() {
        guard let window = self.window as? OverlayWindow, window.isVisible else { return }
        if !fullsize {
            reposition(screen: screen)
        }
        window.orderFrontRegardless()
        window.overlay?.draw()
    }
    
    func reposition(screen: NSScreen) {
        let targetPosition = getIdealPosition(screen: screen)
        isRepositioning = true
        window?.setFrameOrigin(targetPosition)
        isRepositioning = false
    }
    
    func getIdealPosition(screen: NSScreen) -> CGPoint {
        let anchors = Self.triggerAnchors(for: screen)
        let safeIndex = anchors.isEmpty ? 0 : (max(0, currentAnchorIndex) % anchors.count)
        return anchors[safeIndex]
    }

    /// Corner anchors tucked just inside rounded display corners so the 1x1 trigger stays
    /// unobtrusive while remaining clear of display corner masks and top-center camera housings.
    private static func triggerAnchors(for screen: NSScreen) -> [CGPoint] {
        let frame = screen.frame
        guard frame.width >= 12, frame.height >= 12 else {
            return [CGPoint(x: frame.minX, y: max(frame.minY, frame.maxY - 1))]
        }

        let hasRoundedTopCorners =
            screen.safeAreaInsets.top > 0 ||
            screen.auxiliaryTopLeftArea != nil ||
            screen.auxiliaryTopRightArea != nil
        let topCornerInset: CGFloat = hasRoundedTopCorners ? 5 : 0

        let topLeft = CGPoint(
            x: frame.minX + topCornerInset,
            y: frame.maxY - 1 - topCornerInset
        )
        let topRight = CGPoint(
            x: frame.maxX - 1 - topCornerInset,
            y: frame.maxY - 1 - topCornerInset
        )
        let bottomLeft = CGPoint(x: frame.minX, y: frame.minY)
        let bottomRight = CGPoint(x: frame.maxX - 1, y: frame.minY)
        let leftEdgeMid = CGPoint(x: frame.minX, y: floor(frame.midY))

        return [topLeft, topRight, bottomLeft, bottomRight, leftEdgeMid]
    }

    @discardableResult
    func recoverFromOcclusionIfNeeded(reason: String) -> Bool {
        guard !fullsize,
              let window = self.window as? OverlayWindow,
              window.isVisible else {
            return false
        }
        if window.occlusionState.contains(.visible) {
            consecutiveOcclusionRelocations = 0
            didLogAllAnchorsOccluded = false
            return false
        }
        if let displayId = screen.displayId, CGDisplayIsAsleep(displayId) != 0 {
            return false
        }

        let anchors = Self.triggerAnchors(for: screen)
        let now = Date()
        if let openedAt, now.timeIntervalSince(openedAt) < initialOcclusionGraceInterval {
            return false
        }
        let requiredInterval = consecutiveOcclusionRelocations >= anchors.count
            ? allAnchorsOccludedRetryInterval
            : minimumOcclusionRecoveryInterval
        if let lastOcclusionRecoveryDate,
           now.timeIntervalSince(lastOcclusionRecoveryDate) < requiredInterval {
            return false
        }
        lastOcclusionRecoveryDate = now

        currentAnchorIndex = (currentAnchorIndex + 1) % max(1, anchors.count)
        consecutiveOcclusionRelocations += 1
        reposition(screen: screen)
        window.orderFrontRegardless()
        window.overlay?.draw()

        if consecutiveOcclusionRelocations <= anchors.count {
            let backoffNote = consecutiveOcclusionRelocations == anchors.count
                ? "; all anchors occluded, backing off to \(Int(allAnchorsOccludedRetryInterval))s retries"
                : ""
            BrightnessDiagnosticHistory.record(
                "Relocated occluded HDR trigger for display \(screen.displayId.map(String.init) ?? "none") " +
                "(\(reason)) to anchor \(currentAnchorIndex + 1)/\(anchors.count) at \(window.frame.origin)\(backoffNote)"
            )
            if consecutiveOcclusionRelocations == anchors.count {
                didLogAllAnchorsOccluded = true
            }
        } else if !didLogAllAnchorsOccluded {
            didLogAllAnchorsOccluded = true
            BrightnessDiagnosticHistory.record(
                "All HDR trigger anchors remain occluded for display \(screen.displayId.map(String.init) ?? "none"); " +
                "retrying every \(Int(allAnchorsOccludedRetryInterval))s"
            )
        }
        return true
    }

    var visibilityDiagnosticContext: String {
        guard let window else { return "window unavailable" }
        let currentScreen = window.screen
        let anchorsCount = Self.triggerAnchors(for: screen).count
        let normalizedAnchor = anchorsCount > 0 ? (max(0, currentAnchorIndex) % anchorsCount) + 1 : 0
        let anchorDescription = fullsize ? "fullsize" : "\(normalizedAnchor)/\(anchorsCount)"
        return "window \(window.windowNumber), level \(window.level.rawValue), " +
            "shielding level \(CGShieldingWindowLevel()), anchor \(anchorDescription), " +
            "visible \(window.isVisible), onActiveSpace \(window.isOnActiveSpace), " +
            "occlusion-visible \(window.occlusionState.contains(.visible)), " +
            "frame \(window.frame), actual display \(currentScreen?.displayId.map(String.init) ?? "none"), " +
            "actual screen frame \(currentScreen.map { String(describing: $0.frame) } ?? "none"), " +
            "target display \(screen.displayId.map(String.init) ?? "none"), target screen frame \(screen.frame)"
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private var lastRecordedOcclusionVisible: Bool?

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard !fullsize, let window else { return }
        let visible = window.occlusionState.contains(.visible)
        if visible {
            consecutiveOcclusionRelocations = 0
            didLogAllAnchorsOccluded = false
        }
        guard visible != lastRecordedOcclusionVisible else { return }
        let isInitialState = lastRecordedOcclusionVisible == nil
        lastRecordedOcclusionVisible = visible
        onOcclusionStateChanged?(visible)

        // Initial "not visible -> visible" after ordering in is expected and not worth recording.
        if !(isInitialState && visible) {
            let anchorsCount = Self.triggerAnchors(for: screen).count
            let normalizedAnchor = anchorsCount > 0 ? (max(0, currentAnchorIndex) % anchorsCount) + 1 : 0
            BrightnessDiagnosticHistory.record(
                "HDR trigger for display \(screen.displayId.map(String.init) ?? "none") became " +
                "\(visible ? "visible" : "occluded"); anchor \(normalizedAnchor)/\(anchorsCount), " +
                "onActiveSpace \(window.isOnActiveSpace), foreground " +
                "\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "unavailable"), " +
                "max EDR \(String(format: "%.4f", screen.maximumExtendedDynamicRangeColorComponentValue)), " +
                "window \(window.windowNumber), frame \(window.frame), on display " +
                "\(window.screen?.displayId.map(String.init) ?? "none")"
            )
        }

        if !visible {
            _ = recoverFromOcclusionIfNeeded(reason: "occlusion notification")
        }
    }

    func windowDidMove(_ notification: Notification) {
        guard !fullsize, !isRepositioning else { return }
        
        if let window = window, let currentScreen = window.screen {
            overlayLogger.info("Window moved to (\(window.frame.origin.x), \(window.frame.origin.y)), current screen: \(currentScreen.localizedName), expected screen: \(self.screen.localizedName)")
            if window.frame.origin != getIdealPosition(screen: self.screen) {
                reposition(screen: self.screen)
            }
        }
    }
}
