//
//  BrightnessTechnique.swift
//  BrightIntosh
//
//  Created by Niklas Rousset on 01.10.23.
//

import Foundation
import Cocoa

enum BrightnessUpdateReason: String {
    case techniqueEnabled = "technique enabled"
    case displayParametersChanged = "display parameters changed"
    case brightnessSettingChanged = "brightness setting changed"
    case integrityPoll = "integrity poll"
}

@MainActor
protocol BrightnessTechnique: AnyObject, Sendable {
    var isEnabled: Bool { get }

    func enable(screens: [NSScreen])
    func disable()
    func updateBrightness(reason: BrightnessUpdateReason)
    func screenUpdate(screens: [NSScreen])
}

final class MultiplyingOverlayTechnique: BrightnessTechnique {
    private(set) var isEnabled = false
    private var overlayWindowControllers: [CGDirectDisplayID: OverlayWindowController] = [:]
    private var hdrPollTasks: [CGDirectDisplayID: Task<Void, Never>] = [:]
    private var hdrReadyDisplayIds: Set<CGDirectDisplayID> = []
    private var hdrCooldownEndDates: [CGDirectDisplayID: Date] = [:]
    private var silentHDRCooldownDisplayIds: Set<CGDirectDisplayID> = []
    /// Consecutive HDR engage timeouts per display; reset when HDR becomes ready.
    private var hdrConsecutiveTimeoutCount: [CGDirectDisplayID: Int] = [:]
    private var isolatedHDRDisplayIds: Set<CGDirectDisplayID> = []
    private var lastFailureState: String?

    private let hdrReadyThreshold = 1.05
    private let hdrEngageTimeout: TimeInterval = 25
    private let hdrRetryCooldownSeconds = 30
    private let maxConsecutiveHDRTimeoutFailures = 3
    private let defaultPollInterval: Duration = .milliseconds(500)
    private let fastPollInterval: Duration = .milliseconds(16)
    private let fastPollDuration: TimeInterval = 30
    private let maxEdrEpsilon: CGFloat = 0.0001
    private let pendingHDRBrightnessFactor: Float = 1.12
    private let limitedPresetPotentialEdrThreshold: CGFloat = 8
    private var fastPollUntil: Date?

    private var shouldApplyPendingHDRBrightness: Bool {
        !BrightIntoshSettings.shared.waitForHDRBeforeIncreasingBrightness
    }
    
    static func brightnessFactor(screen: NSScreen, maxEdr: CGFloat) -> Float {
        let (referenceEdr, referenceBonusGamma) = getScreenRefGamma(screen)
        let edrRatio = Float(maxEdr) / referenceEdr
        guard BrightIntoshSettings.shared.fineGrainedBrightnessControl else {
            return 1 + referenceBonusGamma * min(edrRatio, 1.0)
        }
        
        let userBrightness = BrightIntoshSettings.shared.brightness
        if userBrightness > 0.995 {
            return 1 + referenceBonusGamma * edrRatio
        }
        return 1 + referenceBonusGamma * min(edrRatio, userBrightness)
    }
    
    func updateBrightness(reason: BrightnessUpdateReason) {
        guard isEnabled else { return }
        if reason == .displayParametersChanged {
            fastPollUntil = Date().addingTimeInterval(fastPollDuration)
        }
        updateOverlayBrightnessForReadyDisplays()
    }
    
    private func trackedHDRDisplayIds(additionalDisplayIds: Set<CGDirectDisplayID> = []) -> Set<CGDirectDisplayID> {
        additionalDisplayIds
            .union(Set(hdrPollTasks.keys))
            .union(hdrReadyDisplayIds)
            .union(Set(hdrCooldownEndDates.keys))
            .union(isolatedHDRDisplayIds)
    }
    
    private func startPollTasksIfNeeded(screens: [NSScreen]) {
        guard !screens.isEmpty else { return }
        let activeIds = Set(screens.compactMap { $0.displayId })
        for (id, task) in hdrPollTasks where !activeIds.contains(id) {
            task.cancel()
            hdrPollTasks.removeValue(forKey: id)
        }
        for screen in screens {
            guard let id = screen.displayId, hdrPollTasks[id] == nil else { continue }
            hdrPollTasks[id] = Task { @MainActor in
                defer { self.hdrPollTasks.removeValue(forKey: id) }
                await self.hdrLifecycle(displayId: id)
            }
        }
    }
    
    private func tearDownHDRState(displayId: CGDirectDisplayID) {
        hdrPollTasks[displayId]?.cancel()
        hdrPollTasks.removeValue(forKey: displayId)
        hdrReadyDisplayIds.remove(displayId)
        hdrCooldownEndDates.removeValue(forKey: displayId)
        silentHDRCooldownDisplayIds.remove(displayId)
        hdrConsecutiveTimeoutCount.removeValue(forKey: displayId)
        isolatedHDRDisplayIds.remove(displayId)
    }
    
    /// Stops HDR polling while preserving retry cooldown deadlines across disable/enable toggles.
    private func resetActiveHDRState() {
        hdrPollTasks.values.forEach { $0.cancel() }
        hdrPollTasks.removeAll()
        hdrReadyDisplayIds.removeAll()
    }
    
    private func handleActiveHDRCooldown(_ displayId: CGDirectDisplayID, notify: Bool) -> Bool {
        guard let remainingSeconds = hdrCooldownRemainingSeconds(for: displayId) else { return false }
        
        if shouldApplyPendingHDRBrightness {
            applyPendingHDRBrightness(displayId: displayId)
        } else {
            closeBoostWindow(displayId)
        }
        if notify, !silentHDRCooldownDisplayIds.contains(displayId) {
            NotificationCenter.default.post(
                name: .brightIntoshHDRCooldownDidBegin,
                object: nil,
                userInfo: [
                    "cooldownSeconds": remainingSeconds,
                    "displayID": NSNumber(value: displayId),
                ]
            )
        }
        return true
    }
    
    private func hdrLifecycle(displayId: CGDirectDisplayID) async {
        while !Task.isCancelled, isEnabled {
            guard screenForDisplay(displayId) != nil else {
                hdrReadyDisplayIds.remove(displayId)
                return
            }
            let ready = await waitForHDR(displayId: displayId)
            guard ready, !Task.isCancelled, isEnabled, screenForDisplay(displayId) != nil else { return }
            
            hdrReadyDisplayIds.insert(displayId)
            updateOverlayBrightnessForReadyDisplays()
            
            await monitorHDR(displayId: displayId)
        }
    }
    
    /// Poll until HDR engages, or run cooldown and retry. Returns `false` if the task should exit.
    private func waitForHDR(displayId: CGDirectDisplayID) async -> Bool {
        var notReadySince: Date?
        
        while !Task.isCancelled, isEnabled {
            if isolatedHDRDisplayIds.contains(displayId) {
                return await waitForIsolatedHDRRecovery(displayId: displayId)
            }

            if let remainingCooldownSeconds = hdrCooldownRemainingSeconds(for: displayId) {
                guard await waitOutHDRCooldown(displayId: displayId, seconds: remainingCooldownSeconds) else {
                    return false
                }
                notReadySince = nil
                continue
            }
            
            guard let screen = screenForDisplay(displayId) else {
                hdrReadyDisplayIds.remove(displayId)
                return false
            }
            if hdrReady(screen) {
                BrightnessDiagnosticHistory.record(
                    "Alternate backend display \(displayId) became HDR ready; max EDR \(String(format: "%.4f", screen.maximumExtendedDynamicRangeColorComponentValue))"
                )
                hdrConsecutiveTimeoutCount.removeValue(forKey: displayId)
                endHDRRetryCooldown(displayId, notify: false)
                return true
            }
            
            let now = Date()
            if notReadySince == nil { notReadySince = now }
            
            if let start = notReadySince, now.timeIntervalSince(start) >= hdrEngageTimeout {
                let cooldownSeconds = beginHDRRetryCooldown(displayId)
                if isolatedHDRDisplayIds.contains(displayId) {
                    return await waitForIsolatedHDRRecovery(displayId: displayId)
                }
                guard await waitOutHDRCooldown(displayId: displayId, seconds: cooldownSeconds) else {
                    return false
                }
                notReadySince = nil
                continue
            }
            
            try? await Task.sleep(for: currentPollInterval())
        }
        return false
    }

    private func waitForIsolatedHDRRecovery(
        displayId: CGDirectDisplayID
    ) async -> Bool {
        overlayWindowControllers[displayId]?.setOverlayClearColorValue(1.0)
        if let screen = screenForDisplay(displayId) {
            let potentialEdr = screen.maximumPotentialExtendedDynamicRangeColorComponentValue
            let isStillIsolated: @MainActor () -> Bool = { [weak self] in
                self?.isEnabled == true && self?.isolatedHDRDisplayIds.contains(displayId) == true &&
                    self?.screenForDisplay(displayId) != nil && CGDisplayIsAsleep(displayId) == 0
            }
            if potentialEdr < limitedPresetPotentialEdrThreshold {
                let reason = "Display \(displayId) remains HDR-unavailable in the alternate backend. " +
                    "Potential EDR \(String(format: "%.2f", potentialEdr)) suggests a display preset that limits HDR headroom."
                scheduleLimitedDisplayPresetPrompt(reason: reason, while: isStillIsolated)
            } else if !isOverlayVisibleAndRendering(displayId: displayId) {
                scheduleBrightnessFailurePrompt(
                    reason: "Display \(displayId) remains HDR-unavailable in the alternate backend.",
                    while: isStillIsolated
                )
            } else {
                BrightnessDiagnosticHistory.record(
                    "Alternate backend overlay for display \(displayId) is visible and rendering while macOS holds EDR headroom at 1.0; silently awaiting system headroom"
                )
            }
        }

        while !Task.isCancelled, isEnabled {
            guard let screen = screenForDisplay(displayId) else {
                isolatedHDRDisplayIds.remove(displayId)
                hdrConsecutiveTimeoutCount.removeValue(forKey: displayId)
                return false
            }

            if hdrReady(screen) {
                isolatedHDRDisplayIds.remove(displayId)
                hdrConsecutiveTimeoutCount.removeValue(forKey: displayId)
                BrightnessDiagnosticHistory.record(
                    "Isolated alternate-backend display \(displayId) recovered HDR; " +
                    "resuming its brightness without restarting other displays; max EDR " +
                    String(format: "%.4f", screen.maximumExtendedDynamicRangeColorComponentValue)
                )
                return true
            }

            try? await Task.sleep(for: defaultPollInterval)
        }
        return false
    }
    
    private func waitOutHDRCooldown(displayId: CGDirectDisplayID, seconds: Int) async -> Bool {
        closeBoostWindow(displayId)
        if shouldApplyPendingHDRBrightness {
            applyPendingHDRBrightness(displayId: displayId)
        }
        try? await Task.sleep(for: .seconds(seconds))
        guard !Task.isCancelled, isEnabled else { return false }
        endHDRRetryCooldown(displayId, notify: true)
        if let screen = screenForDisplay(displayId) {
            enableScreen(screen: screen)
        }
        return true
    }
    
    private func monitorHDR(displayId: CGDirectDisplayID) async {
        var lastMaxEdr: CGFloat?
        while !Task.isCancelled, isEnabled {
            guard let screen = screenForDisplay(displayId) else { break }
            if !hdrReady(screen) { break }
            
            let maxEdr = screen.maximumExtendedDynamicRangeColorComponentValue
            if lastMaxEdr.map({ abs($0 - maxEdr) > maxEdrEpsilon }) ?? true {
                lastMaxEdr = maxEdr
                setOverlayBrightness(displayId: displayId, screen: screen, maxEdr: maxEdr)
            }
            try? await Task.sleep(for: currentPollInterval())
        }
        hdrReadyDisplayIds.remove(displayId)
        if let screen = screenForDisplay(displayId) {
            BrightnessDiagnosticHistory.record(
                "Alternate backend display \(displayId) lost HDR readiness; max EDR \(String(format: "%.4f", screen.maximumExtendedDynamicRangeColorComponentValue))"
            )
            setOverlayBrightness(
                displayId: displayId,
                screen: screen,
                maxEdr: screen.maximumExtendedDynamicRangeColorComponentValue
            )
        }
        updateOverlayBrightnessForReadyDisplays()
    }
    
    private func currentPollInterval() -> Duration {
        if let fastPollUntil, Date() < fastPollUntil {
            return fastPollInterval
        }
        return defaultPollInterval
    }
    
    private func screenForDisplay(_ displayId: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { $0.displayId == displayId }
    }
    
    private func beginHDRRetryCooldown(_ displayId: CGDirectDisplayID) -> Int {
        let nextCount = (hdrConsecutiveTimeoutCount[displayId] ?? 0) + 1
        hdrConsecutiveTimeoutCount[displayId] = nextCount
        let screen = screenForDisplay(displayId)
        let maxEdr = screen?.maximumExtendedDynamicRangeColorComponentValue
        let systemCapped = screen.map {
            $0.maximumPotentialExtendedDynamicRangeColorComponentValue >= limitedPresetPotentialEdrThreshold
        } == true && isOverlayVisibleAndRendering(displayId: displayId)
        BrightnessDiagnosticHistory.record(
            "Alternate backend HDR timeout \(nextCount) for display \(displayId); max EDR \(maxEdr.map { String(format: "%.4f", $0) } ?? "unavailable")"
        )
        
        let cooldownSeconds = hdrRetryCooldownSeconds
        if nextCount >= maxConsecutiveHDRTimeoutFailures {
            isolatePersistentHDRFailure(displayId: displayId, timeoutCount: nextCount)
            return cooldownSeconds
        }

        hdrCooldownEndDates[displayId] = Date().addingTimeInterval(TimeInterval(cooldownSeconds))
        if systemCapped {
            silentHDRCooldownDisplayIds.insert(displayId)
        } else {
            silentHDRCooldownDisplayIds.remove(displayId)
            NotificationCenter.default.post(
                name: .brightIntoshHDRCooldownDidBegin,
                object: nil,
                userInfo: [
                    "cooldownSeconds": cooldownSeconds,
                    "displayID": NSNumber(value: displayId),
                ]
            )
        }

        return cooldownSeconds
    }

    private func isOverlayVisibleAndRendering(displayId: CGDirectDisplayID) -> Bool {
        guard let window = overlayWindowControllers[displayId]?.window as? OverlayWindow,
              window.isVisible,
              window.occlusionState.contains(.visible),
              let overlay = window.overlay,
              let lastCompletion = overlay.lastFrameCompletionDate,
              overlay.lastRenderingError == nil else {
            return false
        }
        return Date().timeIntervalSince(lastCompletion) <= overlay.expectedFrameCompletionInterval
    }

    private func isolatePersistentHDRFailure(displayId: CGDirectDisplayID, timeoutCount: Int) {
        guard isolatedHDRDisplayIds.insert(displayId).inserted else { return }
        let reason = "Display \(displayId) did not become HDR ready after \(timeoutCount) consecutive \(String(format: "%.1f", hdrEngageTimeout))s attempts."
        let maxEdr = screenForDisplay(displayId)?.maximumExtendedDynamicRangeColorComponentValue
        lastFailureState = """
         - Reason: \(reason)
         - Display ID: \(displayId)
         - Increased brightness setting: \(BrightIntoshSettings.shared.brightintoshActive)
         - Technique enabled: \(isEnabled)
         - Max EDR: \(maxEdr.map { String(format: "%.4f", $0) } ?? "unavailable")
         - Display event timing: \(SupportReportContext.displayEventTiming())
         - Consecutive timeout count: \(timeoutCount)
         - HDR ready: \(hdrReadyDisplayIds.contains(displayId))
         - Overlay display IDs: \(overlayWindowControllers.keys.sorted())
         - Active HDR poll display IDs: \(hdrPollTasks.keys.sorted())
        """
        endHDRRetryCooldown(displayId, notify: true)
        hdrReadyDisplayIds.remove(displayId)
        overlayWindowControllers[displayId]?.setOverlayClearColorValue(1.0)
        print("Persistent HDR failure isolated to display \(displayId): \(reason)")
        BrightnessDiagnosticHistory.record(
            "Alternate backend isolated HDR failure to display \(displayId); " +
            "other displays remain active; monitoring for automatic recovery: \(reason)"
        )
    }
    
    private func endHDRRetryCooldown(_ displayId: CGDirectDisplayID, notify: Bool) {
        hdrCooldownEndDates.removeValue(forKey: displayId)
        let wasSilent = silentHDRCooldownDisplayIds.remove(displayId) != nil
        if notify, !wasSilent {
            NotificationCenter.default.post(
                name: .brightIntoshHDRCooldownDidEnd,
                object: nil,
                userInfo: ["displayID": NSNumber(value: displayId)]
            )
        }
    }
    
    private func hdrCooldownRemainingSeconds(for displayId: CGDirectDisplayID) -> Int? {
        guard let cooldownEndDate = hdrCooldownEndDates[displayId] else { return nil }
        
        let remainingSeconds = cooldownEndDate.timeIntervalSinceNow
        guard remainingSeconds > 0 else {
            endHDRRetryCooldown(displayId, notify: true)
            return nil
        }
        
        return Int(ceil(remainingSeconds))
    }
    
    private func hdrReady(_ screen: NSScreen) -> Bool {
        Double(screen.maximumExtendedDynamicRangeColorComponentValue) > hdrReadyThreshold
    }
    
    @MainActor
    func appendHDRSupportDiagnostics(to report: inout String) {
        if let lastFailureState {
            report += "Alternate backend state at failure:\n\(lastFailureState)\n"
        }
        report += "HDR lifecycle (internal):\n"
        report += " - Technique enabled: \(isEnabled)\n"
        report += " - Premature brightness before HDR: \(shouldApplyPendingHDRBrightness)\n"
        report += " - HDR engage attempt timeout: \(String(format: "%.1f", hdrEngageTimeout))s\n"
        report += " - HDR retry cooldown duration: \(hdrRetryCooldownSeconds)s\n"
        report += " - HDR ready displays: \(hdrReadyDisplayIds.sorted())\n"
        report += " - Isolated HDR-unavailable displays: \(isolatedHDRDisplayIds.sorted())\n"
        report += " - Active HDR poll tasks: \(hdrPollTasks.keys.sorted())\n"
        
        if hdrCooldownEndDates.isEmpty {
            report += " - HDR retry cooldowns: none\n"
        } else {
            report += " - HDR retry cooldowns:\n"
            for displayId in hdrCooldownEndDates.keys.sorted() {
                let remaining = Int(ceil(hdrCooldownEndDates[displayId]!.timeIntervalSinceNow))
                let failures = hdrConsecutiveTimeoutCount[displayId] ?? 0
                report += "   · display \(displayId): \(max(0, remaining))s remaining, consecutive timeouts: \(failures)\n"
            }
        }
        
        if hdrConsecutiveTimeoutCount.isEmpty {
            report += " - Consecutive HDR timeout counts: none\n"
        } else {
            report += " - Consecutive HDR timeout counts: \(hdrConsecutiveTimeoutCount)\n"
        }
    }
    
    func enable(screens: [NSScreen]) {
        let shouldAnnounceActiveCooldowns = !isEnabled
        isEnabled = true
        BrightnessDiagnosticHistory.record(
            "Alternate backend enabled for displays \(screens.compactMap(\.displayId).sorted())"
        )
        updateScreens(screens: screens, announceActiveCooldowns: shouldAnnounceActiveCooldowns)
    }
    
    private func enableScreen(screen: NSScreen) {
        guard let displayId = screen.displayId else { return }
        guard !handleActiveHDRCooldown(displayId, notify: false) else {
            closeBoostWindow(displayId)
            return
        }
        
        let overlayFactor = isolatedHDRDisplayIds.contains(displayId)
            ? 1.0
            : overlayBrightnessFactor(screen: screen)
        
        if let existing = overlayWindowControllers[displayId] {
            existing.window?.setFrame(screen.frame, display: true)
            existing.setOverlayClearColorValue(Double(overlayFactor))
            existing.updateScreen(screen: screen)
            return
        }
        
        let controller = OverlayWindowController(
            screen: screen,
            fullsize: true,
            overlayClearColorValue: Double(overlayFactor)
        )
        overlayWindowControllers[displayId] = controller
        controller.open(rect: screen.frame)
        BrightnessDiagnosticHistory.record(
            "Created alternate backend overlay for display \(displayId); factor \(String(format: "%.4f", overlayFactor))"
        )
    }
    
    func disable() {
        BrightnessDiagnosticHistory.record(
            "Alternate backend disabled; overlays \(overlayWindowControllers.keys.sorted())"
        )
        isEnabled = false
        resetActiveHDRState()
        overlayWindowControllers.values.forEach { $0.window?.close() }
        overlayWindowControllers.removeAll()
    }
    
    func screenUpdate(screens: [NSScreen]) {
        updateScreens(screens: screens, announceActiveCooldowns: false)
    }
    
    private func updateScreens(screens: [NSScreen], announceActiveCooldowns: Bool) {
        let activeDisplayIds = Set(screens.compactMap { $0.displayId })
        let trackedDisplayIds = trackedHDRDisplayIds(additionalDisplayIds: Set(overlayWindowControllers.keys))
        
        for displayId in trackedDisplayIds where !activeDisplayIds.contains(displayId) {
            tearDownHDRState(displayId: displayId)
            closeBoostWindow(displayId)
        }
        
        for screen in screens {
            guard let displayId = screen.displayId else { continue }
            if handleActiveHDRCooldown(displayId, notify: announceActiveCooldowns) { continue }
            enableScreen(screen: screen)
        }
        
        startPollTasksIfNeeded(screens: screens)
        fastPollUntil = Date().addingTimeInterval(fastPollDuration)
    }
    
    private func closeBoostWindow(_ displayId: CGDirectDisplayID) {
        if overlayWindowControllers[displayId] != nil {
            BrightnessDiagnosticHistory.record("Removed alternate backend overlay for display \(displayId)")
        }
        overlayWindowControllers[displayId]?.window?.close()
        overlayWindowControllers.removeValue(forKey: displayId)
    }
    
    private func applyPendingHDRBrightness(displayId: CGDirectDisplayID) {
        guard !isolatedHDRDisplayIds.contains(displayId) else { return }
        overlayWindowControllers[displayId]?.setOverlayClearColorValue(Double(pendingHDRBrightnessFactor))
    }
    
    private func updateOverlayBrightnessForReadyDisplays() {
        for displayId in hdrReadyDisplayIds {
            guard let screen = screenForDisplay(displayId) else { continue }
            setOverlayBrightness(
                displayId: displayId,
                screen: screen,
                maxEdr: screen.maximumExtendedDynamicRangeColorComponentValue
            )
        }
    }
    
    private func setOverlayBrightness(displayId: CGDirectDisplayID, screen: NSScreen, maxEdr: CGFloat) {
        overlayWindowControllers[displayId]?.setOverlayClearColorValue(
            Double(Self.brightnessFactor(screen: screen, maxEdr: maxEdr))
        )
    }
    
    private func overlayBrightnessFactor(screen: NSScreen) -> Float {
        if let displayId = screen.displayId, hdrReadyDisplayIds.contains(displayId) {
            return Self.brightnessFactor(
                screen: screen,
                maxEdr: screen.maximumExtendedDynamicRangeColorComponentValue
            )
        }
        if !shouldApplyPendingHDRBrightness {
            return 1.0
        }
        return pendingHDRBrightnessFactor
    }
}
