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

class OverlayWindow: NSWindow {
    
    var overlay: Overlay?
    var fullsize: Bool
    var overlayClearColorValue: Double
    
    init(fullsize: Bool = false, overlayClearColorValue: Double = 1.6) {
        self.fullsize = fullsize
        self.overlayClearColorValue = overlayClearColorValue
        let rect = NSRect(x: 0, y: 0, width: 1, height: 1)
        
        
        if fullsize {
            super.init(contentRect: rect, styleMask: [.fullSizeContentView, .borderless], backing: .buffered, defer: false)
            level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        } else {
            super.init(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
            // Place the 1x1 HDR trigger at the top public window level so high-level
            // system or application windows cannot obscure it.
            let maximumWindowLevel = Int(CGWindowLevelForKey(.maximumWindow))
            let aboveShieldingLevel = Int(CGShieldingWindowLevel()) + 2
            level = NSWindow.Level(rawValue: max(maximumWindowLevel, aboveShieldingLevel))
            canHide = false
            isMovable = false
            isMovableByWindowBackground = false
            isReleasedWhenClosed = false
            alphaValue = 1
        }

        // Keep overlays eligible to appear alongside native fullscreen apps.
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

    func resetEDRRequestStep() {
        overlay?.resetEDRRequestStep()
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
    private var lastOcclusionRecoveryDate: Date?
    private let minimumOcclusionRecoveryInterval: TimeInterval = 0.25
    
    init(
        screen: NSScreen,
        fullsize: Bool = false,
        overlayClearColorValue: Double = 1.6,
        initialAnchorIndex: Int = 0
    ) {
        self.screen = screen
        self.fullsize = fullsize
        self.currentAnchorIndex = max(0, initialAnchorIndex)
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

    func resetEDRRequestStep() {
        (self.window as? OverlayWindow)?.resetEDRRequestStep()
    }

    func setHighFrequencyRendering(_ enabled: Bool) {
        (self.window as? OverlayWindow)?.setHighFrequencyRendering(enabled)
    }
    
    func reposition(screen: NSScreen) {
        let targetPosition = getIdealPosition(screen: screen)
        isRepositioning = true
        window?.setFrameOrigin(targetPosition)
        isRepositioning = false
    }
    
    func getIdealPosition(screen: NSScreen) -> CGPoint {
        let anchors = triggerAnchors(for: screen)
        let safeIndex = min(max(currentAnchorIndex, 0), anchors.count - 1)
        return anchors[safeIndex]
    }

    /// Inset edge anchors clear of rounded display corners and top-center camera housings.
    private func triggerAnchors(for screen: NSScreen) -> [CGPoint] {
        let frame = screen.frame
        guard frame.width >= 4, frame.height >= 4 else {
            return [CGPoint(x: frame.minX, y: max(frame.minY, frame.maxY - 1))]
        }

        let horizontalInset = min(64, max(24, floor(frame.width * 0.05)))
        let topY = frame.maxY - 1
        let bottomY = frame.minY
        let midY = floor(frame.midY)

        let topLeftX: CGFloat
        if let topLeftArea = screen.auxiliaryTopLeftArea,
           topLeftArea.width > horizontalInset + 4 {
            topLeftX = min(topLeftArea.maxX - 2, topLeftArea.minX + horizontalInset)
        } else {
            topLeftX = min(frame.maxX - 1, frame.minX + horizontalInset)
        }

        let topRightX: CGFloat
        if let topRightArea = screen.auxiliaryTopRightArea,
           topRightArea.width > horizontalInset + 4 {
            topRightX = max(topRightArea.minX + 1, topRightArea.maxX - horizontalInset - 1)
        } else {
            topRightX = max(frame.minX, frame.maxX - horizontalInset - 1)
        }

        let bottomInsetX = min(frame.maxX - 1, frame.minX + horizontalInset)

        return [
            CGPoint(x: floor(topLeftX), y: topY),
            CGPoint(x: floor(topRightX), y: topY),
            CGPoint(x: frame.minX, y: midY),
            CGPoint(x: frame.maxX - 1, y: midY),
            CGPoint(x: floor(bottomInsetX), y: bottomY),
        ]
    }

    @discardableResult
    func recoverFromOcclusionIfNeeded(reason: String) -> Bool {
        guard !fullsize,
              let window = self.window as? OverlayWindow,
              window.isVisible,
              !window.occlusionState.contains(.visible) else {
            return false
        }
        if let displayId = screen.displayId, CGDisplayIsAsleep(displayId) != 0 {
            return false
        }

        let now = Date()
        if let lastOcclusionRecoveryDate,
           now.timeIntervalSince(lastOcclusionRecoveryDate) < minimumOcclusionRecoveryInterval {
            return false
        }
        lastOcclusionRecoveryDate = now

        let anchors = triggerAnchors(for: screen)
        currentAnchorIndex = (currentAnchorIndex + 1) % max(1, anchors.count)
        reposition(screen: screen)
        window.orderFrontRegardless()
        window.overlay?.draw()

        BrightnessDiagnosticHistory.record(
            "Relocated occluded HDR trigger for display \(screen.displayId.map(String.init) ?? "none") " +
            "(\(reason)) to anchor \(currentAnchorIndex + 1)/\(anchors.count) at \(window.frame.origin)"
        )
        return true
    }

    var visibilityDiagnosticContext: String {
        guard let window else { return "window unavailable" }
        let currentScreen = window.screen
        let anchorsCount = triggerAnchors(for: screen).count
        let anchorDescription = fullsize ? "fullsize" : "\(currentAnchorIndex + 1)/\(anchorsCount)"
        return "window \(window.windowNumber), level \(window.level.rawValue), " +
            "shielding level \(CGShieldingWindowLevel()), anchor \(anchorDescription), " +
            "visible \(window.isVisible), occlusion-visible \(window.occlusionState.contains(.visible)), " +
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
        guard visible != lastRecordedOcclusionVisible else { return }
        let isInitialState = lastRecordedOcclusionVisible == nil
        lastRecordedOcclusionVisible = visible
        onOcclusionStateChanged?(visible)

        // Initial "not visible -> visible" after ordering in is expected and not worth recording.
        if !(isInitialState && visible) {
            let anchorsCount = triggerAnchors(for: screen).count
            BrightnessDiagnosticHistory.record(
                "HDR trigger for display \(screen.displayId.map(String.init) ?? "none") became " +
                "\(visible ? "visible" : "occluded"); anchor \(currentAnchorIndex + 1)/\(anchorsCount), foreground " +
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
