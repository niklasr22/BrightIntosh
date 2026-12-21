//
//  GammaTechnique.swift
//  BrightIntosh
//

import Cocoa
import CoreGraphics

struct GammaTransferParameters: Equatable, CustomStringConvertible {
    var linearFactor: Float = 1.0
    var gammaExponent: Float = 1.0

    static let neutral = GammaTransferParameters(linearFactor: 1.0, gammaExponent: 1.0)

    var isNeutral: Bool {
        abs(linearFactor - 1.0) <= 0.001 && abs(gammaExponent - 1.0) <= 0.001
    }

    var description: String {
        if abs(gammaExponent - 1.0) <= 0.0005 {
            return String(format: "factor %.4f", linearFactor)
        }
        return String(format: "factor %.4f, exponent %.4f", linearFactor, gammaExponent)
    }

    func interpolated(
        to target: GammaTransferParameters,
        progress: Float
    ) -> GammaTransferParameters {
        GammaTransferParameters(
            linearFactor: linearFactor + ((target.linearFactor - linearFactor) * progress),
            gammaExponent: gammaExponent + ((target.gammaExponent - gammaExponent) * progress)
        )
    }

    func isApproximatelyEqual(
        to other: GammaTransferParameters,
        epsilon: Float
    ) -> Bool {
        abs(linearFactor - other.linearFactor) <= epsilon &&
            abs(gammaExponent - other.gammaExponent) <= epsilon
    }

    func transformSample(_ sample: CGGammaValue, channelEndpoint: CGGammaValue) -> CGGammaValue {
        guard sample > 0 else { return 0 }
        let curved: CGGammaValue
        if abs(gammaExponent - 1.0) <= 0.0005 || channelEndpoint <= 0 {
            curved = sample
        } else {
            let normalized = sample / channelEndpoint
            if normalized >= 1.0 {
                curved = sample
            } else {
                curved = channelEndpoint * powf(normalized, gammaExponent)
            }
        }
        return curved * linearFactor
    }
}

class GammaTable: CustomStringConvertible {
    static let tableSize: UInt32 = 256
    /// Gamma endpoints below this value mean the display is currently faded out.
    /// macOS fades (sleep, lock, reconfiguration) ramp through intermediate values, so a low
    /// threshold could capture a partially faded table as the baseline and leave the screen dark.
    /// The trade-off: a display deliberately dimmed below this via gamma is not boosted.
    static let fadedOutEndpointThreshold: CGGammaValue = 0.25
    /// Channel peaks above this value indicate an already-scaled transfer table rather than a neutral baseline.
    static let boostedBaselineThreshold: CGGammaValue = 1.02
    /// Midpoint-to-endpoint ratio above which a table may reflect a previously applied midtone lift.
    static let elevatedMidtoneRatioThreshold: CGGammaValue = 0.525

    var redTable: [CGGammaValue] = [CGGammaValue](repeating: 0, count: Int(tableSize))
    var greenTable: [CGGammaValue] = [CGGammaValue](repeating: 0, count: Int(tableSize))
    var blueTable: [CGGammaValue] = [CGGammaValue](repeating: 0, count: Int(tableSize))
    
    var parameters = GammaTransferParameters.neutral
    
    var description: String {
        let lastValues: String
        if let red = redTable.last,
           let green = greenTable.last,
           let blue = blueTable.last {
            lastValues = String(format: "%.4f, %.4f, %.4f", red, green, blue)
        } else {
            lastValues = "unavailable"
        }
        return "GammaTable(\(parameters), max: \(maximumValue), last RGB: \(lastValues))"
    }
    
    private init() {}
    
    static func createFromCurrentGammaTable(displayId: CGDirectDisplayID) -> GammaTable? {
        let table = GammaTable()
        var sampleCount: UInt32 = 0
        let result = CGGetDisplayTransferByTable(displayId, tableSize, &table.redTable, &table.greenTable, &table.blueTable, &sampleCount)
        guard result == CGError.success else { return nil }
        return table
    }
    
    func transformedTables(
        parameters: GammaTransferParameters = .neutral
    ) -> (red: [CGGammaValue], green: [CGGammaValue], blue: [CGGammaValue]) {
        self.parameters = parameters
        var newRedTable = redTable
        var newGreenTable = greenTable
        var newBlueTable = blueTable
        let redEndpoint = redTable.last ?? 1.0
        let greenEndpoint = greenTable.last ?? 1.0
        let blueEndpoint = blueTable.last ?? 1.0
        
        for i in 0..<newRedTable.count {
            newRedTable[i] = parameters.transformSample(newRedTable[i], channelEndpoint: redEndpoint)
            newGreenTable[i] = parameters.transformSample(newGreenTable[i], channelEndpoint: greenEndpoint)
            newBlueTable[i] = parameters.transformSample(newBlueTable[i], channelEndpoint: blueEndpoint)
        }
        return (newRedTable, newGreenTable, newBlueTable)
    }

    @discardableResult
    func setTableForScreen(
        displayId: CGDirectDisplayID,
        parameters: GammaTransferParameters = .neutral
    ) -> CGError {
        var (newRedTable, newGreenTable, newBlueTable) = transformedTables(parameters: parameters)
        return CGSetDisplayTransferByTable(displayId, GammaTable.tableSize, &newRedTable, &newGreenTable, &newBlueTable)
    }
    
    func reapplyIfValuesDrifted(
        displayId: CGDirectDisplayID,
        parameters: GammaTransferParameters,
        tolerance: CGGammaValue
    ) -> String? {
        let midIndex = Int(Self.tableSize / 2)
        guard let currentTable = Self.createFromCurrentGammaTable(displayId: displayId),
              redTable.count > midIndex,
              greenTable.count > midIndex,
              blueTable.count > midIndex,
              currentTable.redTable.count > midIndex,
              currentTable.greenTable.count > midIndex,
              currentTable.blueTable.count > midIndex,
              let redEndpoint = redTable.last,
              let greenEndpoint = greenTable.last,
              let blueEndpoint = blueTable.last,
              let currentRedValue = currentTable.redTable.last,
              let currentGreenValue = currentTable.greenTable.last,
              let currentBlueValue = currentTable.blueTable.last else {
            return nil
        }

        let expectedRedValue = parameters.transformSample(redEndpoint, channelEndpoint: redEndpoint)
        let expectedGreenValue = parameters.transformSample(greenEndpoint, channelEndpoint: greenEndpoint)
        let expectedBlueValue = parameters.transformSample(blueEndpoint, channelEndpoint: blueEndpoint)
        let expectedMidRed = parameters.transformSample(redTable[midIndex], channelEndpoint: redEndpoint)
        let expectedMidGreen = parameters.transformSample(greenTable[midIndex], channelEndpoint: greenEndpoint)
        let expectedMidBlue = parameters.transformSample(blueTable[midIndex], channelEndpoint: blueEndpoint)
        let currentMidRed = currentTable.redTable[midIndex]
        let currentMidGreen = currentTable.greenTable[midIndex]
        let currentMidBlue = currentTable.blueTable[midIndex]

        let endpointDrifted = abs(currentRedValue - expectedRedValue) > tolerance ||
            abs(currentGreenValue - expectedGreenValue) > tolerance ||
            abs(currentBlueValue - expectedBlueValue) > tolerance
        let midpointDrifted = abs(currentMidRed - expectedMidRed) > tolerance ||
            abs(currentMidGreen - expectedMidGreen) > tolerance ||
            abs(currentMidBlue - expectedMidBlue) > tolerance
        guard endpointDrifted || midpointDrifted else {
            return nil
        }

        let setResult = setTableForScreen(displayId: displayId, parameters: parameters)
        return String(
            format: "gamma drifted (%@); expected mid/end RGB (%.4f, %.4f, %.4f)/(%.4f, %.4f, %.4f), observed mid/end RGB (%.4f, %.4f, %.4f)/(%.4f, %.4f, %.4f), %@, CGSet result %d",
            endpointDrifted ? "endpoint" : "midpoint",
            expectedMidRed,
            expectedMidGreen,
            expectedMidBlue,
            expectedRedValue,
            expectedGreenValue,
            expectedBlueValue,
            currentMidRed,
            currentMidGreen,
            currentMidBlue,
            currentRedValue,
            currentGreenValue,
            currentBlueValue,
            parameters.description,
            setResult.rawValue
        )
    }

    func currentLastValuesDescription(displayId: CGDirectDisplayID) -> String {
        let midIndex = Int(Self.tableSize / 2)
        guard let currentTable = Self.createFromCurrentGammaTable(displayId: displayId),
              currentTable.redTable.count > midIndex,
              let red = currentTable.redTable.last,
              let green = currentTable.greenTable.last,
              let blue = currentTable.blueTable.last else {
            return "unavailable"
        }
        return String(
            format: "mid (%.4f, %.4f, %.4f) end (%.4f, %.4f, %.4f)",
            currentTable.redTable[midIndex],
            currentTable.greenTable[midIndex],
            currentTable.blueTable[midIndex],
            red,
            green,
            blue
        )
    }
    
    private var maximumValue: CGGammaValue {
        max(redTable.max() ?? 0, greenTable.max() ?? 0, blueTable.max() ?? 0)
    }

    /// True when every channel's endpoint is near black, i.e. this table is a fade-out state
    /// rather than a usable neutral baseline.
    var isFadedOut: Bool {
        max(redTable.last ?? 0, greenTable.last ?? 0, blueTable.last ?? 0) < Self.fadedOutEndpointThreshold
    }

    /// True when any channel exceeds unity, indicating an already-boosted transfer table.
    var isBoosted: Bool {
        maximumValue > Self.boostedBaselineThreshold
    }

    /// True when any channel's midpoint is elevated relative to its endpoint, such as after an
    /// unrestored SDR midtone lift curve.
    var hasElevatedMidtones: Bool {
        let midIndex = Int(Self.tableSize / 2)
        return Self.channelHasElevatedMidtone(redTable, midIndex: midIndex) ||
            Self.channelHasElevatedMidtone(greenTable, midIndex: midIndex) ||
            Self.channelHasElevatedMidtone(blueTable, midIndex: midIndex)
    }

    /// Returns a copy with any channel peaking above 1.0 scaled back to unit peak while preserving curve shape.
    func normalizedToUnitPeak() -> GammaTable {
        let normalized = GammaTable()
        normalized.parameters = parameters
        normalized.redTable = Self.normalizeChannel(redTable)
        normalized.greenTable = Self.normalizeChannel(greenTable)
        normalized.blueTable = Self.normalizeChannel(blueTable)
        return normalized
    }

    private static func channelHasElevatedMidtone(
        _ values: [CGGammaValue],
        midIndex: Int
    ) -> Bool {
        guard values.count > midIndex,
              let endpoint = values.last,
              endpoint >= fadedOutEndpointThreshold else {
            return false
        }
        return (values[midIndex] / endpoint) > elevatedMidtoneRatioThreshold
    }

    private static func normalizeChannel(_ values: [CGGammaValue]) -> [CGGammaValue] {
        guard let peak = values.max(), peak > 1.0 else {
            return values
        }
        return values.map { $0 / peak }
    }
}

/// Applies display gamma LUT updates on a dedicated serial background queue while coalescing
/// rapid updates (such as interactive slider drags) to the latest table per display so
/// `CGSetDisplayTransferByTable` never stalls the main UI thread.
private final class CoalescingGammaApplier: @unchecked Sendable {
    private struct Request {
        var red: [CGGammaValue]
        var green: [CGGammaValue]
        var blue: [CGGammaValue]
        let parameters: GammaTransferParameters
        let globalGeneration: UInt64
        let displayGeneration: UInt64
    }

    private let queue = DispatchQueue(
        label: "de.brightintosh.gamma-apply",
        qos: .userInteractive
    )
    private let stateLock = NSLock()
    private var pendingRequests: [CGDirectDisplayID: Request] = [:]
    private var activeDisplayIds: Set<CGDirectDisplayID> = []
    private var isDrainScheduled = false
    private var globalGeneration: UInt64 = 0
    private var displayGenerations: [CGDirectDisplayID: UInt64] = [:]

    func enqueue(
        displayId: CGDirectDisplayID,
        red: [CGGammaValue],
        green: [CGGammaValue],
        blue: [CGGammaValue],
        parameters: GammaTransferParameters,
        colorStateLock: NSLock
    ) {
        stateLock.lock()
        let currentGlobalGeneration = globalGeneration
        let currentDisplayGeneration = displayGenerations[displayId, default: 0]
        pendingRequests[displayId] = Request(
            red: red,
            green: green,
            blue: blue,
            parameters: parameters,
            globalGeneration: currentGlobalGeneration,
            displayGeneration: currentDisplayGeneration
        )
        let shouldSchedule = !isDrainScheduled
        isDrainScheduled = true
        stateLock.unlock()

        if shouldSchedule {
            queue.async { [weak self] in
                self?.drain(colorStateLock: colorStateLock)
            }
        }
    }

    func cancelAll() {
        stateLock.lock()
        globalGeneration &+= 1
        pendingRequests.removeAll()
        stateLock.unlock()
    }

    func cancel(displayId: CGDirectDisplayID) {
        stateLock.lock()
        displayGenerations[displayId, default: 0] &+= 1
        pendingRequests.removeValue(forKey: displayId)
        stateLock.unlock()
    }

    func hasPendingOrActive(displayId: CGDirectDisplayID) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return pendingRequests[displayId] != nil || activeDisplayIds.contains(displayId)
    }

    private func drain(colorStateLock: NSLock) {
        while true {
            stateLock.lock()
            guard let (displayId, request) = pendingRequests.first else {
                isDrainScheduled = false
                stateLock.unlock()
                return
            }
            pendingRequests.removeValue(forKey: displayId)
            activeDisplayIds.insert(displayId)
            stateLock.unlock()

            var red = request.red
            var green = request.green
            var blue = request.blue
            var result: CGError = .success
            var didApply = false

            colorStateLock.lock()
            stateLock.lock()
            let stillValid =
                request.globalGeneration == globalGeneration &&
                request.displayGeneration == displayGenerations[displayId, default: 0]
            stateLock.unlock()

            if stillValid {
                result = CGSetDisplayTransferByTable(
                    displayId,
                    GammaTable.tableSize,
                    &red,
                    &green,
                    &blue
                )
                didApply = true
            }
            colorStateLock.unlock()

            stateLock.lock()
            activeDisplayIds.remove(displayId)
            stateLock.unlock()

            if didApply, result != .success {
                let parameters = request.parameters
                let errorCode = result.rawValue
                Task { @MainActor in
                    BrightnessDiagnosticHistory.record(
                        "CGSetDisplayTransferByTable failed for display \(displayId), \(parameters), error \(errorCode)"
                    )
                }
            }
        }
    }
}

@MainActor
final class GammaTechnique: BrightnessTechnique {
    private(set) var isEnabled = false

    private enum HDRRecoveryState {
        case waitingForDisplayWake
        case confirmingLoss(until: Date, retainingGamma: Bool)
        case waitingForHDR(startedAt: Date, until: Date, nextStepAt: Date)
        case resettingTrigger(reopenAt: Date, silent: Bool)
        case awaitingSystemHeadroom(nextProbeAt: Date)
        case monitoringUnavailable(nextRetryAt: Date)
    }

    private enum HDRAvailability {
        case unavailable
        case retainingCurrentGamma
        case ready(newlyEngaged: Bool)
    }

    private final class DisplayRecoveryState {
        var hdrState: HDRRecoveryState?
        var isHDRReady = false
        var isRecoveringFromOutage = false
        var consecutiveGammaRecoveries = 0
        var gammaConflictSince: Date?
        var gammaConflictParameters: GammaTransferParameters?
        var lastHDREngagementObservationDate: Date?
        var hdrReadySince: Date?
        var hasResetTriggerDuringOutage = false
        var preferredAnchorIndex = 0
        var unavailableRetryCount = 0
        var lastRecoveryStepResetDate: Date?
        var preserveEscalatedEDRStep = false

        func resetHDR(to state: HDRRecoveryState? = nil, ready: Bool = false) {
            hdrState = state
            isHDRReady = ready
            isRecoveringFromOutage = false
            hdrReadySince = nil
            lastHDREngagementObservationDate = nil
            hasResetTriggerDuringOutage = false
            unavailableRetryCount = 0
            if ready {
                preferredAnchorIndex = 0
            }
            clearGammaConflict()
        }

        func clearGammaConflict() {
            consecutiveGammaRecoveries = 0
            gammaConflictSince = nil
            gammaConflictParameters = nil
        }
    }

    private final class FadeState {
        var appliedParameters = GammaTransferParameters.neutral
        var targetParameters: GammaTransferParameters?
        var task: Task<Void, Never>?
        var upwardAdjustmentTask: Task<Void, Never>?
        var pendingUpwardParameters: GammaTransferParameters?
        var supersededUpwardProposals = 0
        /// Latest time a deferred upward adjustment may be postponed to, so a display
        /// whose EDR never settles still receives its upward gamma.
        var upwardAdjustmentDeadline: Date?
        var lastRecordedApplicationDate: Date?
        var deferredDiagnosticTask: Task<Void, Never>?
    }

    private struct GammaApplicationContext {
        let reason: BrightnessUpdateReason
        let inputEdr: CGFloat
    }

    private var overlayWindowControllers: [CGDirectDisplayID: OverlayWindowController] = [:]
    private var gammaTables: [CGDirectDisplayID: GammaTable] = [:]
    private var fadeStates: [CGDirectDisplayID: FadeState] = [:]
    private var displayRecoveryStates: [CGDirectDisplayID: DisplayRecoveryState] = [:]
    private var gammaCaptureFailures: [CGDirectDisplayID: String] = [:]
    private var gammaConflictDisplayIds: Set<CGDirectDisplayID> = []
    /// Displays whose current gamma table was faded out when we tried to capture a baseline.
    private var deferredGammaCaptureDisplayIds: Set<CGDirectDisplayID> = []
    /// Displays whose live gamma table is currently faded out; integrity repairs pause for them.
    private var fadedOutDisplayIds: Set<CGDirectDisplayID> = []
    /// Timestamp of the latest system display-parameter notification per display, used to repair
    /// system ColorSync LUT reloads without counting them as third-party gamma conflicts.
    private var lastSystemParameterChangeDates: [CGDirectDisplayID: Date] = [:]
    private var lastFailureState: String?
    private var hdrRecoverySummaries: [CGDirectDisplayID: (onset: String, beforeRecreation: String?, latest: String)] = [:]
    private var integrityPollTask: Task<Void, Never>?
    private var activeSpaceObserver: NSObjectProtocol?
    private var gammaConflictChecksAllowedAfter = Date.distantPast
    private var nextGammaIntegrityCheck = Date.distantPast
    private var recordedActiveMidtoneCurve = false
    nonisolated private static let colorStateLock = NSLock()
    nonisolated private static let gammaApplier = CoalescingGammaApplier()
    /// Marker persisted while an SDR midtone curve is live so startup baseline capture only
    /// restores ColorSync if the previous run terminated without restoring the curve.
    private static let activeMidtoneCurveDefaultsKey = "brightIntoshActiveMidtoneCurve"
    /// Fraction of a display's reference extra brightness retained at `maximumEdr` (low native SDR brightness)
    /// so enabling extra brightness always produces a visible lift.
    private static let minimumHighEdrBoostFraction: Float = 0.28
    /// Maximum power-curve exponent reduction (`1.0 -> 0.84`) used for highlight-preserving SDR
    /// midtone lift while system EDR headroom is capped at 1.0.
    private static let sdrFallbackMaxExponentReduction: Float = 0.16
    /// Gentler power-curve exponent reduction (`1.0 -> 0.91`) for built-in OLED displays to
    /// limit sustained average pixel luminance while system headroom is capped.
    private static let proledSdrFallbackMaxExponentReduction: Float = 0.09
    private let gammaFadeDuration: TimeInterval = 0.2
    private let gammaFadeFrameInterval: Duration = .milliseconds(16)
    private let gammaFactorEpsilon: Float = 0.001
    private let upwardGammaStabilizationDelay: Duration = .milliseconds(1500)
    private let maximumUpwardGammaDeferral: TimeInterval = 5
    private let integrityPollInterval: Duration = .seconds(2)
    private let maximumIntegrityPollGap: TimeInterval = 10
    private let integrityPollResumeDelay: TimeInterval = 5
    private let gammaTableTolerance: CGGammaValue = 0.003
    private let gammaConflictGraceDuration: TimeInterval = 15
    private let systemParameterGammaGraceDuration: TimeInterval = 3
    private let hdrReadyThreshold: CGFloat = 1.05
    private let hdrLossConfirmationDuration: TimeInterval = 1.5
    private let hdrTransientLossGraceDuration: TimeInterval = 5
    private let hdrRecoveryStabilizationDuration: TimeInterval = 2
    /// Window after resetting an escalated HDR request back to step 0 during which an HDR loss
    /// disables further post-recovery resets for the current display session.
    private let recoveryStepResetRelapseWindow: TimeInterval = 15
    private let hdrEngagementTimeout: TimeInterval = 10
    private let hdrRequestStepInterval: TimeInterval = 2.5
    /// Brief grace window on initial HDR engagement so normal launches do not flash a midtone
    /// curve while macOS processes the first trigger frame.
    private let initialSdrFallbackDelay: TimeInterval = 1.5
    /// Brief pause before reopening a broken or occluded trigger on a new anchor.
    private let hdrTriggerResetPauseDuration: TimeInterval = 3
    private let systemHeadroomProbeInterval: TimeInterval = 30
    private let unavailableTriggerRetryInterval: TimeInterval = 30
    private let maximumUnavailableTriggerRetryInterval: TimeInterval = 300
    private let maxConsecutiveGammaRecoveryAttempts = 3
    private let gammaConflictConfirmationDuration: TimeInterval = 6

    nonisolated static func restoreSystemColorState() {
        gammaApplier.cancelAll()
        colorStateLock.lock()
        defer { colorStateLock.unlock() }
        CGDisplayRestoreColorSyncSettings()
    }

    func enable(screens: [NSScreen]) {
        guard !screens.isEmpty else {
            cleanup(reason: "no compatible displays")
            return
        }

        if !isEnabled {
            gammaConflictDisplayIds.removeAll()
            // Retry capture and re-arm reporting for failures that persist after a restart.
            gammaCaptureFailures.removeAll()
            if gammaTables.isEmpty,
               UserDefaults.standard.bool(forKey: Self.activeMidtoneCurveDefaultsKey) {
                UserDefaults.standard.set(false, forKey: Self.activeMidtoneCurveDefaultsKey)
                recordedActiveMidtoneCurve = false
                let hasUnrestoredMidtoneCurve = screens.contains { screen in
                    guard let displayId = screen.displayId,
                          let table = GammaTable.createFromCurrentGammaTable(displayId: displayId),
                          !table.isFadedOut else {
                        return false
                    }
                    return table.hasElevatedMidtones
                }
                if hasUnrestoredMidtoneCurve {
                    BrightnessDiagnosticHistory.record(
                        "Observed unrestored midtone curve from a previous session; restoring ColorSync transfer state before capturing baselines"
                    )
                    Self.restoreSystemColorState()
                }
            }
        }
        isEnabled = true
        registerActiveSpaceObserverIfNeeded()
        gammaConflictChecksAllowedAfter = Date().addingTimeInterval(gammaConflictGraceDuration)
        BrightnessDiagnosticHistory.record(
            "Gamma technique enabled for displays \(screens.compactMap(\.displayId).sorted())"
        )
        updateScreens(screens, brightnessUpdateReason: .techniqueEnabled)
        print("Enabled gamma technique")
    }

    private func enableScreen(screen: NSScreen) {
        guard let displayId = screen.displayId else {
            return
        }
        guard !gammaConflictDisplayIds.contains(displayId) else { return }

        if gammaTables[displayId] == nil {
            guard var gammaTable = GammaTable.createFromCurrentGammaTable(displayId: displayId) else {
                handleGammaCaptureFailure(displayId: displayId)
                return
            }
            // Never adopt a faded-out table as the neutral baseline: boosting it keeps the screen
            // dark and restoring it later would black out the display. Retry once the fade ends.
            guard !gammaTable.isFadedOut else {
                if deferredGammaCaptureDisplayIds.insert(displayId).inserted {
                    BrightnessDiagnosticHistory.record(
                        "Deferring gamma capture for display \(displayId): current table is faded out " +
                        "(\(gammaTable)); retrying until it returns"
                    )
                }
                return
            }
            if gammaTable.isBoosted {
                BrightnessDiagnosticHistory.record(
                    "Observed boosted gamma table before baseline capture for display \(displayId) " +
                    "(\(gammaTable)); normalizing captured baseline to unit peak"
                )
                gammaTable = gammaTable.normalizedToUnitPeak()
            }
            if deferredGammaCaptureDisplayIds.remove(displayId) != nil {
                BrightnessDiagnosticHistory.record(
                    "Display \(displayId) gamma returned from a fade; capturing its baseline"
                )
            }
            gammaTables[displayId] = gammaTable
            if gammaCaptureFailures.removeValue(forKey: displayId) != nil {
                BrightnessDiagnosticHistory.record(
                    "Display \(displayId) recovered gamma-table access; resuming its brightness independently"
                )
            }
            BrightnessDiagnosticHistory.record(
                "Captured gamma table for display \(displayId): \(gammaTable)"
            )
        }

        let recoveryState = displayRecoveryState(for: displayId)
        if CGDisplayIsAsleep(displayId) != 0 {
            recoveryState.preserveEscalatedEDRStep = false
            recoveryState.lastRecoveryStepResetDate = nil
            recoveryState.resetHDR(to: .waitingForDisplayWake)
            notifyHDRCooldownEnded(displayId: displayId)
            BrightnessDiagnosticHistory.record(
                "Deferring HDR engagement for sleeping display \(displayId)"
            )
            return
        }

        recoveryState.resetHDR()
        _ = beginHDREngagement(screen: screen, displayId: displayId)
    }

    private func beginHDREngagement(
        screen: NSScreen,
        displayId: CGDirectDisplayID
    ) -> HDRAvailability {
        let now = Date()
        let preTriggerEdr = screen.maximumExtendedDynamicRangeColorComponentValue
        let triggerWasCreated: Bool
        if let existing = overlayWindowControllers[displayId] {
            existing.setHighFrequencyRendering(true)
            existing.resetEDRRequestStep()
            existing.updateScreen(screen: screen)
            _ = existing.recoverFromOcclusionIfNeeded(reason: "HDR engagement update")
            triggerWasCreated = false
        } else {
            let recoveryState = displayRecoveryState(for: displayId)
            let overlayWindowController = OverlayWindowController(
                screen: screen,
                initialAnchorIndex: recoveryState.preferredAnchorIndex
            )
            overlayWindowController.onOcclusionStateChanged = { [weak self] visible in
                guard let self, self.isEnabled, visible else { return }
                self.recoverChangedDisplayState()
            }
            overlayWindowControllers[displayId] = overlayWindowController
            let rect = NSRect(
                x: screen.frame.origin.x,
                y: screen.frame.origin.y,
                width: 1,
                height: 1
            )
            overlayWindowController.open(rect: rect)
            triggerWasCreated = true
        }
        let recoveryState = displayRecoveryState(for: displayId)
        recoveryState.lastHDREngagementObservationDate = nil
        recoveryState.hdrState = .waitingForHDR(
            startedAt: now,
            until: now.addingTimeInterval(hdrEngagementTimeout),
            nextStepAt: now.addingTimeInterval(hdrRequestStepInterval)
        )
        let immediateEdr = screenForDisplay(displayId)?
            .maximumExtendedDynamicRangeColorComponentValue
        BrightnessDiagnosticHistory.record(
            "\(triggerWasCreated ? "Created" : "Updated") HDR trigger for display \(displayId); " +
            "pre-trigger max EDR \(String(format: "%.4f", preTriggerEdr)), " +
            "immediate max EDR \(immediateEdr.map { String(format: "%.4f", $0) } ?? "unavailable")"
        )

        guard hdrIsReady(screen) else {
            recoveryState.isHDRReady = false
            recoveryState.hdrReadySince = nil
            if !recoveryState.isRecoveringFromOutage {
                recordHDRRecovery(screen: screen, displayId: displayId, message: "Waiting for initial HDR engagement", newOutage: true)
            }
            return .unavailable
        }

        if recoveryState.isRecoveringFromOutage {
            recoveryState.isHDRReady = false
            recoveryState.hdrReadySince = now
            BrightnessDiagnosticHistory.record(
                "HDR trigger produced a recovery candidate for display \(displayId); " +
                hdrDiagnosticContext(screen: screen, displayId: displayId)
            )
            return .unavailable
        }

        overlayWindowControllers[displayId]?.setHighFrequencyRendering(false)
        recoveryState.resetHDR(ready: true)
        return .ready(newlyEngaged: true)
    }

    private func closeHDROverlay(displayId: CGDirectDisplayID) {
        overlayWindowControllers[displayId]?.window?.close()
        overlayWindowControllers.removeValue(forKey: displayId)
    }

    private func hdrIsReady(_ screen: NSScreen) -> Bool {
        screen.maximumExtendedDynamicRangeColorComponentValue > hdrReadyThreshold
    }

    private func displayRecoveryState(
        for displayId: CGDirectDisplayID
    ) -> DisplayRecoveryState {
        if let state = displayRecoveryStates[displayId] {
            return state
        }
        let state = DisplayRecoveryState()
        displayRecoveryStates[displayId] = state
        return state
    }

    func disable() {
        cleanup(reason: "disabled")
    }

    func updateBrightness(reason: BrightnessUpdateReason) {
        guard isEnabled else {
            return
        }

        let screensById: [CGDirectDisplayID: NSScreen] = Dictionary(
            uniqueKeysWithValues: NSScreen.screens.compactMap { screen in
                screen.displayId.map { ($0, screen) }
            }
        )
        for displayId in gammaTables.keys {
            guard isEnabled else { return }
            guard let screen = screensById[displayId],
                  let gammaTable = gammaTables[displayId] else {
                continue
            }
            updateDisplayBrightness(
                screen: screen,
                displayId: displayId,
                gammaTable: gammaTable,
                reason: reason
            )
        }
    }

    func screenUpdate(screens: [NSScreen]) {
        updateScreens(screens, brightnessUpdateReason: .displayParametersChanged)
    }

    private func updateScreens(
        _ screens: [NSScreen],
        brightnessUpdateReason: BrightnessUpdateReason
    ) {
        let activeDisplayIds = Set(screens.compactMap(\.displayId))
        let trackedDisplayIds = Set(gammaTables.keys)
            .union(displayRecoveryStates.keys)
            .union(gammaCaptureFailures.keys)
            .union(gammaConflictDisplayIds)
            .union(deferredGammaCaptureDisplayIds)
        let removedDisplayIds = trackedDisplayIds.filter {
            !activeDisplayIds.contains($0)
        }

        for displayId in removedDisplayIds {
            removeDisplay(displayId)
        }

        let now = Date()
        for screen in screens {
            guard isEnabled else { break }
            guard let displayId = screen.displayId else {
                continue
            }
            if brightnessUpdateReason == .displayParametersChanged {
                lastSystemParameterChangeDates[displayId] = now
            }

            if let controller = overlayWindowControllers[displayId] {
                controller.updateScreen(screen: screen)
                _ = controller.recoverFromOcclusionIfNeeded(reason: "screen update")
            } else {
                enableScreen(screen: screen)
            }
        }

        updateBrightness(reason: brightnessUpdateReason)
        startIntegrityPollIfNeeded()
    }

    private var userBrightness: Float {
        BrightIntoshSettings.shared.fineGrainedBrightnessControl
            ? BrightIntoshSettings.shared.brightness
            : 1.0
    }

    private var preserveColorAccuracy: Bool {
        BrightIntoshSettings.shared.preserveColorAccuracy
    }

    private static func maxSdrFallbackExponentReduction(for screen: NSScreen) -> Float {
        isBuiltInProledDisplay(screen)
            ? proledSdrFallbackMaxExponentReduction
            : sdrFallbackMaxExponentReduction
    }

    private static func sdrFallbackParameters(
        userBrightness: Float,
        preserveColorAccuracy: Bool,
        maxExponentReduction: Float = sdrFallbackMaxExponentReduction
    ) -> GammaTransferParameters {
        let clampedUserBrightness = min(max(userBrightness, 0.0), 1.0)
        guard !preserveColorAccuracy, clampedUserBrightness > 0.0001 else {
            return .neutral
        }
        let exponent = 1.0 - (maxExponentReduction * clampedUserBrightness)
        return GammaTransferParameters(linearFactor: 1.0, gammaExponent: exponent)
    }

    private static func transferParameters(
        userBrightness: Float,
        maxScreenBrightness: Float,
        referenceEdr: Float,
        currentEdr: CGFloat,
        preserveColorAccuracy: Bool,
        maxExponentReduction: Float = sdrFallbackMaxExponentReduction
    ) -> GammaTransferParameters {
        let maximumEdr: Float = 16.0
        let edr = Float(currentEdr)
        let clampedUserBrightness = min(max(userBrightness, 0.0), 1.0)
        guard maximumEdr > referenceEdr, clampedUserBrightness > 0.0001 else {
            return .neutral
        }

        let fullExtraBrightness: Float
        if edr <= referenceEdr {
            fullExtraBrightness = maxScreenBrightness
        } else {
            let highHeadroomProgress = min(
                max((edr - referenceEdr) / (maximumEdr - referenceEdr), 0.0),
                1.0
            )
            let highHeadroomScale = 1.0 -
                ((1.0 - minimumHighEdrBoostFraction) * highHeadroomProgress)
            fullExtraBrightness = maxScreenBrightness * highHeadroomScale
        }

        let desiredLinearFactor = 1.0 + (fullExtraBrightness * clampedUserBrightness)
        let linearFactor = min(desiredLinearFactor, max(1.0, edr))

        let gammaExponent: Float
        if preserveColorAccuracy || linearFactor >= desiredLinearFactor - 0.0005 {
            gammaExponent = 1.0
        } else {
            // Only blend in the highlight-preserving midtone lift when real linear headroom
            // cannot fulfill the full target boost, tapering smoothly to 1.0 as headroom rises.
            let desiredExtra = max(0.0001, desiredLinearFactor - 1.0)
            let fulfilledFraction = min(max((linearFactor - 1.0) / desiredExtra, 0.0), 1.0)
            let exponentReduction = maxExponentReduction *
                clampedUserBrightness *
                (1.0 - fulfilledFraction)
            gammaExponent = 1.0 - exponentReduction
        }

        return GammaTransferParameters(
            linearFactor: linearFactor,
            gammaExponent: gammaExponent
        )
    }

    private func cleanup(reason: String) {
        print("Resetting gamma state: \(reason)")
        BrightnessDiagnosticHistory.record(
            "Cleaning up gamma technique: \(reason); overlays \(overlayWindowControllers.keys.sorted()), gamma displays \(gammaTables.keys.sorted())"
        )
        isEnabled = false
        unregisterActiveSpaceObserver()
        integrityPollTask?.cancel()
        integrityPollTask = nil
        for state in fadeStates.values {
            state.task?.cancel()
            state.upwardAdjustmentTask?.cancel()
            state.deferredDiagnosticTask?.cancel()
        }
        fadeStates.removeAll()
        deferredGammaCaptureDisplayIds.removeAll()
        fadedOutDisplayIds.removeAll()
        lastSystemParameterChangeDates.removeAll()

        for displayId in displayRecoveryStates.keys {
            notifyHDRCooldownEnded(displayId: displayId)
        }
        displayRecoveryStates.removeAll()

        Self.restoreSystemColorState()
        restoreCapturedGammaTables(reason: reason)

        for controller in overlayWindowControllers.values {
            controller.window?.close()
        }
        overlayWindowControllers.removeAll()
        gammaTables.removeAll()

        setRecordedActiveMidtoneCurve(false)
        Self.restoreSystemColorState()
    }

    private func registerActiveSpaceObserverIfNeeded() {
        guard activeSpaceObserver == nil else { return }
        activeSpaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleActiveSpaceDidChange()
            }
        }
    }

    private func unregisterActiveSpaceObserver() {
        if let activeSpaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activeSpaceObserver)
            self.activeSpaceObserver = nil
        }
    }

    private func handleActiveSpaceDidChange() {
        guard isEnabled else { return }
        for controller in overlayWindowControllers.values {
            controller.orderFrontOnActiveSpace()
        }
        let hasPendingRecovery = displayRecoveryStates.values.contains { $0.hdrState != nil }
        if hasPendingRecovery {
            recoverChangedDisplayState()
        }
    }

    private func removeDisplay(_ displayId: CGDirectDisplayID) {
        BrightnessDiagnosticHistory.record("Removing display \(displayId) from gamma technique")
        fadeStates[displayId]?.task?.cancel()
        fadeStates[displayId]?.upwardAdjustmentTask?.cancel()
        fadeStates[displayId]?.deferredDiagnosticTask?.cancel()
        fadeStates.removeValue(forKey: displayId)
        displayRecoveryStates.removeValue(forKey: displayId)
        gammaCaptureFailures.removeValue(forKey: displayId)
        gammaConflictDisplayIds.remove(displayId)
        deferredGammaCaptureDisplayIds.remove(displayId)
        fadedOutDisplayIds.remove(displayId)
        lastSystemParameterChangeDates.removeValue(forKey: displayId)
        notifyHDRCooldownEnded(displayId: displayId)
        closeHDROverlay(displayId: displayId)
        if let gammaTable = gammaTables[displayId] {
            applyGammaTable(gammaTable, displayId: displayId)
        }
        gammaTables.removeValue(forKey: displayId)
        refreshRecordedMidtoneCurveMarker()
    }

    private func fadeGammaParameters(
        displayId: CGDirectDisplayID,
        gammaTable: GammaTable,
        targetParameters: GammaTransferParameters,
        context: GammaApplicationContext
    ) {
        let state = fadeState(for: displayId)
        let targetChanged = state.targetParameters.map {
            !$0.isApproximatelyEqual(to: targetParameters, epsilon: gammaFactorEpsilon)
        } ?? true
        if !targetChanged {
            if state.task != nil {
                return
            }
            if state.appliedParameters.isApproximatelyEqual(to: targetParameters, epsilon: gammaFactorEpsilon) {
                if context.reason == .displayParametersChanged,
                   !targetParameters.isNeutral,
                   !Self.gammaApplier.hasPendingOrActive(displayId: displayId),
                   !gammaIsFadedOut(displayId: displayId),
                   let driftDetails = reapplyGammaTableIfNeeded(
                       gammaTable,
                       displayId: displayId,
                       parameters: targetParameters
                   ) {
                    displayRecoveryState(for: displayId).clearGammaConflict()
                    BrightnessDiagnosticHistory.record(
                        "Reapplied gamma immediately after display parameter change for display \(displayId): \(driftDetails)"
                    )
                }
                return
            }
        }

        let startParameters = state.appliedParameters
        state.targetParameters = targetParameters
        state.task?.cancel()

        // Interactive slider drags and continuous system brightness updates fire rapidly;
        // restarting a 200ms smoothstep fade on every event stalls movement and causes jumps.
        let applyDirectly =
            context.reason == .brightnessSettingChanged ||
            context.reason == .displayParametersChanged ||
            startParameters.isApproximatelyEqual(to: targetParameters, epsilon: gammaFactorEpsilon)

        if applyDirectly {
            applyGammaTable(
                gammaTable,
                displayId: displayId,
                parameters: targetParameters,
                asynchronous: true
            )
            state.appliedParameters = targetParameters
            state.task = nil
            if context.reason == .brightnessSettingChanged {
                refreshRecordedMidtoneCurveMarker()
                scheduleDeferredGammaDiagnostic(
                    gammaTable,
                    displayId: displayId,
                    parameters: targetParameters,
                    context: context
                )
            } else {
                state.deferredDiagnosticTask?.cancel()
                state.deferredDiagnosticTask = nil
                recordCompletedGammaApplication(
                    gammaTable,
                    displayId: displayId,
                    parameters: targetParameters,
                    context: context,
                    throttleInterval: context.reason == .displayParametersChanged ? 0.5 : 0
                )
            }
            return
        }

        state.task = Task { @MainActor in
            let startDate = Date()

            while !Task.isCancelled {
                let elapsed = Date().timeIntervalSince(startDate)
                let progress = min(1.0, elapsed / self.gammaFadeDuration)
                let easedProgress = Float(progress * progress * (3.0 - 2.0 * progress))
                let nextParameters = startParameters.interpolated(
                    to: targetParameters,
                    progress: easedProgress
                )

                self.applyGammaTable(
                    gammaTable,
                    displayId: displayId,
                    parameters: nextParameters,
                    asynchronous: true
                )
                state.appliedParameters = nextParameters

                if progress >= 1.0 {
                    break
                }

                try? await Task.sleep(for: self.gammaFadeFrameInterval)
            }

            guard !Task.isCancelled else {
                return
            }

            self.applyGammaTable(gammaTable, displayId: displayId, parameters: targetParameters)
            state.appliedParameters = targetParameters
            state.targetParameters = targetParameters
            state.task = nil
            self.recordCompletedGammaApplication(
                gammaTable,
                displayId: displayId,
                parameters: targetParameters,
                context: context
            )
        }
    }

    private func fadeState(for displayId: CGDirectDisplayID) -> FadeState {
        if let state = fadeStates[displayId] {
            return state
        }

        let state = FadeState()
        fadeStates[displayId] = state
        return state
    }

    private func restoreCapturedGammaTables(reason: String) {
        for (displayId, gammaTable) in gammaTables {
            print("Restoring gamma table for display \(displayId) before \(reason)")
            applyGammaTable(gammaTable, displayId: displayId)
        }
    }

    private func setRecordedActiveMidtoneCurve(_ active: Bool) {
        guard recordedActiveMidtoneCurve != active else { return }
        recordedActiveMidtoneCurve = active
        UserDefaults.standard.set(active, forKey: Self.activeMidtoneCurveDefaultsKey)
    }

    private func refreshRecordedMidtoneCurveMarker() {
        let anyActiveMidtoneCurve = fadeStates.values.contains {
            $0.appliedParameters.gammaExponent < 0.999
        }
        setRecordedActiveMidtoneCurve(anyActiveMidtoneCurve)
    }

    private func applyGammaTable(
        _ gammaTable: GammaTable,
        displayId: CGDirectDisplayID,
        parameters: GammaTransferParameters = .neutral,
        asynchronous: Bool = false
    ) {
        if parameters.gammaExponent < 0.999 {
            setRecordedActiveMidtoneCurve(true)
        }
        if asynchronous {
            let (red, green, blue) = gammaTable.transformedTables(parameters: parameters)
            Self.gammaApplier.enqueue(
                displayId: displayId,
                red: red,
                green: green,
                blue: blue,
                parameters: parameters,
                colorStateLock: Self.colorStateLock
            )
            return
        }
        Self.gammaApplier.cancel(displayId: displayId)
        Self.colorStateLock.lock()
        defer { Self.colorStateLock.unlock() }
        let result = gammaTable.setTableForScreen(displayId: displayId, parameters: parameters)
        if result != .success {
            BrightnessDiagnosticHistory.record(
                "CGSetDisplayTransferByTable failed for display \(displayId), \(parameters), error \(result.rawValue)"
            )
        }
    }

    private func scheduleDeferredGammaDiagnostic(
        _ gammaTable: GammaTable,
        displayId: CGDirectDisplayID,
        parameters: GammaTransferParameters,
        context: GammaApplicationContext
    ) {
        let state = fadeState(for: displayId)
        state.deferredDiagnosticTask?.cancel()
        state.deferredDiagnosticTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, !Task.isCancelled, self.isEnabled else { return }
            state.deferredDiagnosticTask = nil
            self.recordCompletedGammaApplication(
                gammaTable,
                displayId: displayId,
                parameters: parameters,
                context: context
            )
        }
    }

    private func recordCompletedGammaApplication(
        _ gammaTable: GammaTable,
        displayId: CGDirectDisplayID,
        parameters: GammaTransferParameters,
        context: GammaApplicationContext,
        throttleInterval: TimeInterval = 0
    ) {
        refreshRecordedMidtoneCurveMarker()
        let now = Date()
        let state = fadeState(for: displayId)
        if throttleInterval > 0,
           let lastDate = state.lastRecordedApplicationDate,
           now.timeIntervalSince(lastDate) < throttleInterval {
            return
        }
        state.lastRecordedApplicationDate = now
        let readback = gammaTable.currentLastValuesDescription(displayId: displayId)
        let inputEdrDescription = String(format: "%.4f", context.inputEdr)
        let completionEdr = screenForDisplay(displayId).map {
            String(format: "%.4f", $0.maximumExtendedDynamicRangeColorComponentValue)
        } ?? "unavailable"
        BrightnessDiagnosticHistory.record(
            "Applied final gamma for display \(displayId); " +
            "\(parameters), reason \(context.reason.rawValue), " +
            "input max EDR \(inputEdrDescription), completion max EDR \(completionEdr), " +
            "readback RGB \(readback)"
        )
    }

    private func nonHDRTargetParameters(
        for screen: NSScreen,
        displayId: CGDirectDisplayID? = nil
    ) -> GammaTransferParameters {
        guard !preserveColorAccuracy,
              screen.maximumPotentialExtendedDynamicRangeColorComponentValue >= limitedPresetPotentialEdrThreshold else {
            return .neutral
        }
        if let displayId,
           let recoveryState = displayRecoveryStates[displayId],
           !recoveryState.isRecoveringFromOutage,
           case let .waitingForHDR(startedAt, _, _) = recoveryState.hdrState,
           Date().timeIntervalSince(startedAt) < initialSdrFallbackDelay {
            return .neutral
        }
        return Self.sdrFallbackParameters(
            userBrightness: userBrightness,
            preserveColorAccuracy: false,
            maxExponentReduction: Self.maxSdrFallbackExponentReduction(for: screen)
        )
    }

    private func applyNonHDRTargetBrightness(
        screen: NSScreen,
        displayId: CGDirectDisplayID,
        gammaTable: GammaTable,
        reason: BrightnessUpdateReason
    ) {
        let state = fadeState(for: displayId)
        cancelUpwardGammaAdjustment(displayId: displayId)
        let targetParameters = nonHDRTargetParameters(for: screen, displayId: displayId)
        if targetParameters.isNeutral {
            restoreNeutralGamma(displayId: displayId, gammaTable: gammaTable)
            return
        }

        // Never fade linear gain > 1.0 while display EDR headroom is already at 1.0;
        // drop linear gain to 1.0 immediately and fade only the highlight-preserving curve.
        if state.appliedParameters.linearFactor > 1.0 + gammaFactorEpsilon {
            let clampedStart = GammaTransferParameters(
                linearFactor: 1.0,
                gammaExponent: state.appliedParameters.gammaExponent
            )
            state.task?.cancel()
            state.task = nil
            state.appliedParameters = clampedStart
            applyGammaTable(gammaTable, displayId: displayId, parameters: clampedStart)
        }

        fadeGammaParameters(
            displayId: displayId,
            gammaTable: gammaTable,
            targetParameters: targetParameters,
            context: GammaApplicationContext(
                reason: reason,
                inputEdr: screen.maximumExtendedDynamicRangeColorComponentValue
            )
        )
    }

    private func applyBoostedBrightness(
        screen: NSScreen,
        displayId: CGDirectDisplayID,
        gammaTable: GammaTable,
        reason: BrightnessUpdateReason,
        applyImmediately: Bool = false
    ) {
        let currentEdr = screen.maximumExtendedDynamicRangeColorComponentValue
        let (referenceEdr, maxScreenBrightness) = getScreenRefGamma(screen)
        let parameters = Self.transferParameters(
            userBrightness: userBrightness,
            maxScreenBrightness: maxScreenBrightness,
            referenceEdr: referenceEdr,
            currentEdr: currentEdr,
            preserveColorAccuracy: preserveColorAccuracy,
            maxExponentReduction: Self.maxSdrFallbackExponentReduction(for: screen)
        )

        let state = fadeState(for: displayId)
        let currentLinearFactor = max(
            state.appliedParameters.linearFactor,
            state.targetParameters?.linearFactor ?? state.appliedParameters.linearFactor
        )
        let headroomConstrained = Float(currentEdr) < parameters.linearFactor + 0.15
        let shouldStabilizeUpwardAdjustment =
            !applyImmediately &&
            headroomConstrained &&
            (reason == .displayParametersChanged || reason == .integrityPoll)

        if shouldStabilizeUpwardAdjustment,
           parameters.linearFactor > currentLinearFactor + gammaFactorEpsilon {
            scheduleUpwardGammaAdjustment(
                displayId: displayId,
                initialParameters: state.targetParameters ?? state.appliedParameters,
                proposedParameters: parameters,
                inputEdr: currentEdr,
                reason: reason
            )
            return
        }

        if applyImmediately {
            BrightnessDiagnosticHistory.record(
                "Applying gamma immediately after HDR engagement for display \(displayId)"
            )
        }
        cancelUpwardGammaAdjustment(displayId: displayId)
        fadeGammaParameters(
            displayId: displayId,
            gammaTable: gammaTable,
            targetParameters: parameters,
            context: GammaApplicationContext(reason: reason, inputEdr: currentEdr)
        )
    }

    private func scheduleUpwardGammaAdjustment(
        displayId: CGDirectDisplayID,
        initialParameters: GammaTransferParameters,
        proposedParameters: GammaTransferParameters,
        inputEdr: CGFloat,
        reason: BrightnessUpdateReason
    ) {
        let state = fadeState(for: displayId)
        if state.upwardAdjustmentTask != nil,
           let pendingParameters = state.pendingUpwardParameters,
           pendingParameters.isApproximatelyEqual(to: proposedParameters, epsilon: gammaFactorEpsilon) {
            return
        }
        // EDR ramps emit dozens of parameter changes within a few hundred milliseconds.
        // Log only the first deferral of a burst so the bounded history keeps useful context.
        let isFirstDeferralOfBurst = state.upwardAdjustmentTask == nil
        state.upwardAdjustmentTask?.cancel()
        state.pendingUpwardParameters = proposedParameters
        if state.upwardAdjustmentDeadline == nil {
            state.upwardAdjustmentDeadline = Date().addingTimeInterval(maximumUpwardGammaDeferral)
        }
        let remainingDeferral = max(0, state.upwardAdjustmentDeadline?.timeIntervalSinceNow ?? 0)
        let deferral = min(upwardGammaStabilizationDelay, .milliseconds(Int(remainingDeferral * 1000)))
        if isFirstDeferralOfBurst {
            state.supersededUpwardProposals = 0
            BrightnessDiagnosticHistory.record(
                "Deferring upward gamma for display \(displayId) until EDR stabilizes; " +
                "\(initialParameters) -> \(proposedParameters), max EDR " +
                "\(String(format: "%.4f", inputEdr)), reason \(reason.rawValue)"
            )
        } else {
            state.supersededUpwardProposals += 1
        }

        state.upwardAdjustmentTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: deferral)
            guard !Task.isCancelled, self.isEnabled else {
                return
            }
            state.upwardAdjustmentTask = nil
            state.pendingUpwardParameters = nil
            let deadlineReached = state.upwardAdjustmentDeadline.map { Date() >= $0 } ?? true

            guard let screen = self.screenForDisplay(displayId),
                  let gammaTable = self.gammaTables[displayId] else {
                return
            }
            switch self.updateHDRAvailability(
                screen: screen,
                displayId: displayId,
                gammaTable: gammaTable
            ) {
            case .ready:
                break
            case .retainingCurrentGamma:
                return
            case .unavailable:
                if CGDisplayIsAsleep(displayId) == 0 {
                    self.applyNonHDRTargetBrightness(
                        screen: screen,
                        displayId: displayId,
                        gammaTable: gammaTable,
                        reason: reason
                    )
                }
                return
            }

            let currentEdr = screen.maximumExtendedDynamicRangeColorComponentValue
            let (referenceEdr, maxScreenBrightness) = getScreenRefGamma(screen)
            let stabilizedParameters = Self.transferParameters(
                userBrightness: self.userBrightness,
                maxScreenBrightness: maxScreenBrightness,
                referenceEdr: referenceEdr,
                currentEdr: currentEdr,
                preserveColorAccuracy: self.preserveColorAccuracy,
                maxExponentReduction: Self.maxSdrFallbackExponentReduction(for: screen)
            )
            guard deadlineReached || stabilizedParameters.isApproximatelyEqual(
                to: proposedParameters,
                epsilon: self.gammaFactorEpsilon
            ) else {
                self.applyBoostedBrightness(
                    screen: screen, displayId: displayId, gammaTable: gammaTable, reason: reason
                )
                return
            }
            let currentLinearFactor = max(
                state.appliedParameters.linearFactor,
                state.targetParameters?.linearFactor ?? state.appliedParameters.linearFactor
            )
            state.upwardAdjustmentDeadline = nil
            if stabilizedParameters.linearFactor < currentLinearFactor - self.gammaFactorEpsilon {
                self.fadeGammaParameters(
                    displayId: displayId,
                    gammaTable: gammaTable,
                    targetParameters: stabilizedParameters,
                    context: GammaApplicationContext(
                        reason: reason,
                        inputEdr: currentEdr
                    )
                )
                return
            }
            guard stabilizedParameters.linearFactor > currentLinearFactor + self.gammaFactorEpsilon else {
                return
            }

            BrightnessDiagnosticHistory.record(
                "Applying stabilized upward gamma for display \(displayId); " +
                "\(state.appliedParameters) -> \(stabilizedParameters), max EDR " +
                "\(String(format: "%.4f", currentEdr)) after \(state.supersededUpwardProposals) " +
                "superseded proposals"
            )
            self.fadeGammaParameters(
                displayId: displayId,
                gammaTable: gammaTable,
                targetParameters: stabilizedParameters,
                context: GammaApplicationContext(
                    reason: reason,
                    inputEdr: currentEdr
                )
            )
        }
    }

    private func cancelUpwardGammaAdjustment(displayId: CGDirectDisplayID) {
        guard let state = fadeStates[displayId] else { return }
        state.upwardAdjustmentTask?.cancel()
        state.upwardAdjustmentTask = nil
        state.pendingUpwardParameters = nil
        state.upwardAdjustmentDeadline = nil
    }

    private func updateDisplayBrightness(
        screen: NSScreen,
        displayId: CGDirectDisplayID,
        gammaTable: GammaTable,
        reason: BrightnessUpdateReason
    ) {
        if reason == .displayParametersChanged {
            lastSystemParameterChangeDates[displayId] = Date()
        }
        switch updateHDRAvailability(
            screen: screen,
            displayId: displayId,
            gammaTable: gammaTable
        ) {
        case let .ready(newlyEngaged):
            applyBoostedBrightness(
                screen: screen,
                displayId: displayId,
                gammaTable: gammaTable,
                reason: reason,
                applyImmediately: newlyEngaged
            )
        case .retainingCurrentGamma:
            break
        case .unavailable:
            if CGDisplayIsAsleep(displayId) == 0 {
                applyNonHDRTargetBrightness(
                    screen: screen,
                    displayId: displayId,
                    gammaTable: gammaTable,
                    reason: reason
                )
            }
        }
    }

    private func startIntegrityPollIfNeeded() {
        guard isEnabled, integrityPollTask == nil else {
            return
        }

        let pollScheduledAt = Date()
        integrityPollTask = Task { @MainActor in
            defer { self.integrityPollTask = nil }

            BrightnessDiagnosticHistory.record("Gamma integrity polling started")
            let pollStartedAt = Date()
            let startupDelay = pollStartedAt.timeIntervalSince(pollScheduledAt)
            if startupDelay > self.maximumIntegrityPollGap {
                self.deferRecoveryAfterLongPollGap(
                    elapsed: startupDelay,
                    now: pollStartedAt
                )
            }
            var previousPollDate = pollStartedAt

            while !Task.isCancelled, self.isEnabled {
                try? await Task.sleep(for: self.currentIntegrityPollInterval)
                guard !Task.isCancelled, self.isEnabled else {
                    return
                }
                let now = Date()
                let elapsed = now.timeIntervalSince(previousPollDate)
                previousPollDate = now
                if elapsed > self.maximumIntegrityPollGap {
                    self.deferRecoveryAfterLongPollGap(elapsed: elapsed, now: now)
                    continue
                }
                self.recoverChangedDisplayState()
            }
        }
    }

    private var currentIntegrityPollInterval: Duration {
        let needsFastRecoveryPolling = displayRecoveryStates.values.contains { state in
            if state.hdrReadySince != nil { return true }
            switch state.hdrState {
            case .confirmingLoss, .waitingForHDR:
                return true
            case .waitingForDisplayWake, .resettingTrigger, .awaitingSystemHeadroom, .monitoringUnavailable, nil:
                return false
            }
        }
        return needsFastRecoveryPolling ? .milliseconds(250) : integrityPollInterval
    }

    private func deferRecoveryAfterLongPollGap(elapsed: TimeInterval, now: Date) {
        let earliestRetryDate = now.addingTimeInterval(integrityPollResumeDelay)
        BrightnessDiagnosticHistory.record(
            "Gamma integrity polling resumed after \(String(format: "%.1f", elapsed))s; deferring HDR recovery for \(Int(integrityPollResumeDelay))s"
        )

        for (displayId, gammaTable) in gammaTables {
            guard let screen = screenForDisplay(displayId) else {
                continue
            }
            let recoveryState = displayRecoveryState(for: displayId)

            recoveryState.hdrReadySince = nil
            if CGDisplayIsAsleep(displayId) != 0 {
                _ = updateHDRAvailability(screen: screen, displayId: displayId, gammaTable: gammaTable)
                continue
            }

            guard !hdrIsReady(screen) else { continue }
            applyNonHDRTargetBrightness(
                screen: screen,
                displayId: displayId,
                gammaTable: gammaTable,
                reason: .integrityPoll
            )
            recoveryState.isHDRReady = false
            beginHDRRecovery(
                screen: screen,
                displayId: displayId,
                reason: "integrity polling resumed after a long gap",
                initialDelay: earliestRetryDate.timeIntervalSince(now)
            )
        }
    }

    private func recoverChangedDisplayState() {
        retryFailedGammaCaptures()
        let now = Date()
        let checkGamma = now >= nextGammaIntegrityCheck
        if checkGamma { nextGammaIntegrityCheck = now.addingTimeInterval(2) }

        for (displayId, gammaTable) in gammaTables {
            guard isEnabled else { return }
            let recoveryState = displayRecoveryState(for: displayId)
            guard let screen = screenForDisplay(displayId) else {
                recoveryState.clearGammaConflict()
                recoveryState.isHDRReady = false
                continue
            }

            switch updateHDRAvailability(
                screen: screen,
                displayId: displayId,
                gammaTable: gammaTable
            ) {
            case let .ready(newlyEngaged):
                applyBoostedBrightness(
                    screen: screen,
                    displayId: displayId,
                    gammaTable: gammaTable,
                    reason: .integrityPoll,
                    applyImmediately: newlyEngaged
                )
            case .retainingCurrentGamma:
                break
            case .unavailable:
                guard CGDisplayIsAsleep(displayId) == 0 else {
                    recoveryState.clearGammaConflict()
                    continue
                }
                applyNonHDRTargetBrightness(
                    screen: screen,
                    displayId: displayId,
                    gammaTable: gammaTable,
                    reason: .integrityPoll
                )
            }

            // HDR recovery can poll faster without accelerating gamma conflict detection.
            guard checkGamma else { continue }
            // Don't re-apply the boosted table while the display is faded out.
            guard !gammaIsFadedOut(displayId: displayId) else {
                recoveryState.clearGammaConflict()
                continue
            }
            if let state = fadeStates[displayId],
               state.task == nil,
               state.upwardAdjustmentTask == nil,
               !Self.gammaApplier.hasPendingOrActive(displayId: displayId),
               let targetParameters = state.targetParameters,
               state.appliedParameters.isApproximatelyEqual(
                   to: targetParameters,
                   epsilon: gammaFactorEpsilon
               ),
               // Without an active boost or midtone curve there is nothing to protect.
               !targetParameters.isNeutral,
               let gammaRecoveryDetails = reapplyGammaTableIfNeeded(
                   gammaTable,
                   displayId: displayId,
                   parameters: targetParameters
               ) {
                // Repair immediately during startup or system display-parameter reloads without
                // counting benign ColorSync resets as third-party gamma conflicts.
                let withinSystemParameterGrace = lastSystemParameterChangeDates[displayId].map {
                    now.timeIntervalSince($0) <= systemParameterGammaGraceDuration
                } ?? false
                guard now >= gammaConflictChecksAllowedAfter, !withinSystemParameterGrace else {
                    recoveryState.clearGammaConflict()
                    let graceDescription = now < gammaConflictChecksAllowedAfter
                        ? "startup grace"
                        : "display parameter grace"
                    BrightnessDiagnosticHistory.record(
                        "Repaired gamma during \(graceDescription) for display \(displayId): \(gammaRecoveryDetails)"
                    )
                    continue
                }
                if recoveryState.gammaConflictParameters.map({
                    !$0.isApproximatelyEqual(to: targetParameters, epsilon: gammaFactorEpsilon)
                }) ?? true {
                    recoveryState.clearGammaConflict()
                    recoveryState.gammaConflictParameters = targetParameters
                    recoveryState.gammaConflictSince = now
                }
                recoveryState.consecutiveGammaRecoveries += 1
                let recoveryCount = recoveryState.consecutiveGammaRecoveries
                let conflictDuration = now.timeIntervalSince(recoveryState.gammaConflictSince ?? now)
                BrightnessDiagnosticHistory.record(
                    "Gamma recovery \(recoveryCount) over \(String(format: "%.1f", conflictDuration))s for display \(displayId): \(gammaRecoveryDetails)"
                )
                print("Gamma table was reset for display \(displayId); reapplied \(targetParameters)")
                if recoveryCount >= maxConsecutiveGammaRecoveryAttempts,
                   conflictDuration >= gammaConflictConfirmationDuration {
                    handlePersistentGammaConflict(
                        displayId: displayId,
                        recoveryDetails: gammaRecoveryDetails
                    )
                    continue
                }
            } else if recoveryState.consecutiveGammaRecoveries > 0 {
                let previousCount = recoveryState.consecutiveGammaRecoveries
                recoveryState.clearGammaConflict()
                BrightnessDiagnosticHistory.record(
                    "Display \(displayId) gamma conflict sequence cleared after \(previousCount) recoveries"
                )
            }
        }
    }

    private func gammaIsFadedOut(displayId: CGDirectDisplayID) -> Bool {
        let fadedOut = GammaTable.createFromCurrentGammaTable(displayId: displayId)?.isFadedOut ?? false
        if fadedOut, fadedOutDisplayIds.insert(displayId).inserted {
            BrightnessDiagnosticHistory.record(
                "Display \(displayId) gamma is faded out by the system or another app; " +
                "pausing gamma repairs until it returns"
            )
        } else if !fadedOut, fadedOutDisplayIds.remove(displayId) != nil {
            BrightnessDiagnosticHistory.record(
                "Display \(displayId) gamma returned from a fade; resuming gamma repairs"
            )
        }
        return fadedOut
    }

    private func retryFailedGammaCaptures() {
        for displayId in Array(gammaCaptureFailures.keys) + Array(deferredGammaCaptureDisplayIds) {
            guard isEnabled, let screen = screenForDisplay(displayId) else {
                continue
            }
            enableScreen(screen: screen)
        }
    }

    private func updateHDRAvailability(
        screen: NSScreen,
        displayId: CGDirectDisplayID,
        gammaTable: GammaTable
    ) -> HDRAvailability {
        let now = Date()
        let recoveryState = displayRecoveryState(for: displayId)

        if CGDisplayIsAsleep(displayId) != 0 {
            restoreNeutralGamma(displayId: displayId, gammaTable: gammaTable)
            closeHDROverlay(displayId: displayId)
            if case .waitingForDisplayWake = recoveryState.hdrState {
                return .unavailable
            }
            recoveryState.preserveEscalatedEDRStep = false
            recoveryState.lastRecoveryStepResetDate = nil
            recoveryState.resetHDR(to: .waitingForDisplayWake)
            notifyHDRCooldownEnded(displayId: displayId)
            BrightnessDiagnosticHistory.record(
                "Display \(displayId) is asleep; deferring HDR recovery"
            )
            return .unavailable
        }

        if case .waitingForDisplayWake = recoveryState.hdrState {
            recoveryState.resetHDR()
            BrightnessDiagnosticHistory.record(
                "Display \(displayId) is awake; starting HDR engagement"
            )
            return beginHDREngagement(screen: screen, displayId: displayId)
        }

        if let hdrState = recoveryState.hdrState {
            if hdrIsReady(screen) {
                return stabilizedHDRRecoveryAvailability(
                    screen: screen,
                    displayId: displayId,
                    recoveryState: recoveryState,
                    now: now
                )
            }

            recoveryState.hdrReadySince = nil

            if case let .confirmingLoss(until, retainingGamma: true) = hdrState {
                if now < until, hdrTriggerIsVisibleAndRendering(displayId: displayId, now: now) {
                    // Hold current transfer state while macOS settles a brief HDR headroom dip.
                    return .retainingCurrentGamma
                }
                if now < until {
                    recoveryState.hdrState = .confirmingLoss(
                        until: min(until, now.addingTimeInterval(hdrLossConfirmationDuration)),
                        retainingGamma: false
                    )
                    recordHDRRecovery(
                        screen: screen,
                        displayId: displayId,
                        message: "HDR trigger became unavailable during grace; falling back to non-HDR gamma state"
                    )
                    return .unavailable
                }
            }

            switch hdrState {
            case .waitingForDisplayWake:
                return .unavailable

            case let .confirmingLoss(until, _):
                _ = overlayWindowControllers[displayId]?.recoverFromOcclusionIfNeeded(reason: "confirming HDR loss")
                guard now >= until else { return .unavailable }
                beginHDRRecovery(screen: screen, displayId: displayId, reason: "HDR loss confirmed")
                return .unavailable

            case let .waitingForHDR(startedAt, until, nextStepAt):
                _ = overlayWindowControllers[displayId]?.recoverFromOcclusionIfNeeded(reason: "waiting for HDR")
                if now >= nextStepAt, now < until {
                    let step = overlayWindowControllers[displayId]?.advanceEDRRequestStep() ?? 0
                    recoveryState.hdrState = .waitingForHDR(
                        startedAt: startedAt,
                        until: until,
                        nextStepAt: now.addingTimeInterval(hdrRequestStepInterval)
                    )
                    recordHDRRecoveryObservationIfNeeded(
                        screen: screen,
                        displayId: displayId,
                        recoveryState: recoveryState,
                        message: "Advanced HDR trigger request to step \(step + 1); " +
                            "\(max(0, Int(ceil(until.timeIntervalSince(now)))))s remaining"
                    )
                    return .unavailable
                }

                recordHDRRecoveryObservationIfNeeded(
                    screen: screen,
                    displayId: displayId,
                    recoveryState: recoveryState,
                    message: "HDR engagement has not completed; " +
                        "\(max(0, Int(ceil(until.timeIntervalSince(now)))))s remaining"
                )
                guard now >= until else { return .unavailable }

                let potentialEdr = screen.maximumPotentialExtendedDynamicRangeColorComponentValue
                let presetLimitsHeadroom = potentialEdr < limitedPresetPotentialEdrThreshold
                let triggerHealthy = hdrTriggerIsVisibleAndRendering(displayId: displayId, now: now)

                if presetLimitsHeadroom {
                    monitorUnavailableHDR(
                        screen: screen,
                        displayId: displayId,
                        presetLimitsHeadroom: true
                    )
                } else if triggerHealthy {
                    // Keep the healthy trigger rendering on screen so HDR engages immediately
                    // as soon as macOS releases headroom instead of closing it for a cooldown.
                    awaitSystemHeadroom(
                        screen: screen,
                        displayId: displayId,
                        now: now
                    )
                } else if !recoveryState.hasResetTriggerDuringOutage {
                    beginTriggerResetPause(
                        screen: screen,
                        displayId: displayId,
                        now: now,
                        silent: false
                    )
                } else {
                    monitorUnavailableHDR(
                        screen: screen,
                        displayId: displayId,
                        presetLimitsHeadroom: false
                    )
                }
                return .unavailable

            case let .resettingTrigger(reopenAt, silent):
                guard now >= reopenAt else { return .unavailable }
                if !silent {
                    notifyHDRCooldownEnded(displayId: displayId)
                }
                BrightnessDiagnosticHistory.record(
                    "Reopening HDR trigger after reset pause for display \(displayId)"
                )
                recoveryState.hdrState = nil
                return beginHDREngagement(screen: screen, displayId: displayId)

            case let .awaitingSystemHeadroom(nextProbeAt):
                _ = overlayWindowControllers[displayId]?.recoverFromOcclusionIfNeeded(
                    reason: "awaiting system headroom"
                )
                guard now >= nextProbeAt else { return .unavailable }
                let step = overlayWindowControllers[displayId]?.advanceEDRRequestStep() ?? 0
                recoveryState.hdrState = .awaitingSystemHeadroom(
                    nextProbeAt: now.addingTimeInterval(systemHeadroomProbeInterval)
                )
                recordHDRRecoveryObservationIfNeeded(
                    screen: screen,
                    displayId: displayId,
                    recoveryState: recoveryState,
                    message: "Probed system EDR headroom at step \(step + 1)",
                    minimumInterval: systemHeadroomProbeInterval
                )
                return .unavailable

            case let .monitoringUnavailable(nextRetryAt):
                _ = overlayWindowControllers[displayId]?.recoverFromOcclusionIfNeeded(
                    reason: "monitoring unavailable HDR"
                )
                guard now >= nextRetryAt else { return .unavailable }
                if screen.maximumPotentialExtendedDynamicRangeColorComponentValue < limitedPresetPotentialEdrThreshold {
                    let step = overlayWindowControllers[displayId]?.advanceEDRRequestStep() ?? 0
                    recoveryState.hdrState = .monitoringUnavailable(
                        nextRetryAt: now.addingTimeInterval(unavailableTriggerRetryInterval)
                    )
                    recordHDRRecoveryObservationIfNeeded(
                        screen: screen,
                        displayId: displayId,
                        recoveryState: recoveryState,
                        message: "Probed limited-preset HDR availability at step \(step + 1)",
                        minimumInterval: unavailableTriggerRetryInterval
                    )
                } else {
                    let retryDelay = min(
                        maximumUnavailableTriggerRetryInterval,
                        unavailableTriggerRetryInterval * pow(2.0, Double(min(recoveryState.unavailableRetryCount, 4)))
                    )
                    recoveryState.unavailableRetryCount += 1
                    recoveryState.preferredAnchorIndex += 1
                    closeHDROverlay(displayId: displayId)
                    recoveryState.hdrState = nil
                    _ = beginHDREngagement(screen: screen, displayId: displayId)
                    overlayWindowControllers[displayId]?.setHighFrequencyRendering(false)
                    recoveryState.hdrState = .monitoringUnavailable(
                        nextRetryAt: now.addingTimeInterval(retryDelay)
                    )
                    recordHDRRecoveryObservationIfNeeded(
                        screen: screen,
                        displayId: displayId,
                        recoveryState: recoveryState,
                        message: "Recreated HDR trigger during periodic availability retry (next retry in \(Int(retryDelay))s)",
                        minimumInterval: retryDelay
                    )
                }
                return .unavailable
            }
        }

        guard hdrIsReady(screen) else {
            if let resetDate = recoveryState.lastRecoveryStepResetDate {
                recoveryState.lastRecoveryStepResetDate = nil
                if now.timeIntervalSince(resetDate) <= recoveryStepResetRelapseWindow {
                    recoveryState.preserveEscalatedEDRStep = true
                    BrightnessDiagnosticHistory.record(
                        "HDR dropped shortly after resetting request step on display \(displayId); keeping escalated step on next recovery"
                    )
                }
            }
            _ = overlayWindowControllers[displayId]?.recoverFromOcclusionIfNeeded(reason: "HDR readiness drop")
            let currentApplied = fadeStates[displayId]?.appliedParameters ?? .neutral
            let retainingGamma = recoveryState.isHDRReady &&
                !currentApplied.isNeutral &&
                hdrTriggerIsVisibleAndRendering(displayId: displayId, now: now)
            let confirmationDuration = retainingGamma
                ? hdrTransientLossGraceDuration
                : hdrLossConfirmationDuration
            if retainingGamma {
                let state = fadeState(for: displayId)
                state.task?.cancel()
                state.task = nil
                state.targetParameters = nil
                cancelUpwardGammaAdjustment(displayId: displayId)
            } else {
                applyNonHDRTargetBrightness(
                    screen: screen,
                    displayId: displayId,
                    gammaTable: gammaTable,
                    reason: .integrityPoll
                )
            }
            recoveryState.resetHDR(to: .confirmingLoss(
                until: now.addingTimeInterval(confirmationDuration),
                retainingGamma: retainingGamma
            ))
            recoveryState.isRecoveringFromOutage = true
            recordHDRRecovery(
                screen: screen,
                displayId: displayId,
                message: "Possible HDR loss; confirming for \(confirmationDuration)s with " +
                    "\(retainingGamma ? "retained" : "non-HDR") gamma and retained trigger",
                newOutage: true
            )
            return retainingGamma ? .retainingCurrentGamma : .unavailable
        }

        let becameReady = !recoveryState.isHDRReady
        recoveryState.isHDRReady = true
        resetEDRRequestStepAfterReady(
            displayId: displayId,
            recoveryState: recoveryState,
            now: now
        )
        overlayWindowControllers[displayId]?.setHighFrequencyRendering(false)
        if becameReady {
            BrightnessDiagnosticHistory.record(
                "Display \(displayId) became HDR ready; max EDR \(String(format: "%.4f", screen.maximumExtendedDynamicRangeColorComponentValue))"
            )
        }
        return .ready(newlyEngaged: becameReady)
    }

    private func resetEDRRequestStepAfterReady(
        displayId: CGDirectDisplayID,
        recoveryState: DisplayRecoveryState,
        now: Date
    ) {
        guard !recoveryState.preserveEscalatedEDRStep else { return }
        if overlayWindowControllers[displayId]?.resetEDRRequestStep() == true {
            recoveryState.lastRecoveryStepResetDate = now
        }
    }

    private func hdrTriggerIsVisibleAndRendering(displayId: CGDirectDisplayID, now: Date) -> Bool {
        guard let window = overlayWindowControllers[displayId]?.window as? OverlayWindow,
              window.isVisible,
              window.occlusionState.contains(.visible),
              let overlay = window.overlay,
              let lastCompletion = overlay.lastFrameCompletionDate,
              overlay.lastRenderingError == nil else { return false }
        return now.timeIntervalSince(lastCompletion) <= overlay.expectedFrameCompletionInterval
    }

    private func stabilizedHDRRecoveryAvailability(
        screen: NSScreen,
        displayId: CGDirectDisplayID,
        recoveryState: DisplayRecoveryState,
        now: Date
    ) -> HDRAvailability {
        if !recoveryState.isRecoveringFromOutage {
            resetEDRRequestStepAfterReady(
                displayId: displayId,
                recoveryState: recoveryState,
                now: now
            )
            overlayWindowControllers[displayId]?.setHighFrequencyRendering(false)
            recoveryState.resetHDR(ready: true)
            notifyHDRCooldownEnded(displayId: displayId)
            return .ready(newlyEngaged: true)
        }

        let pendingAvailability: HDRAvailability
        if case .confirmingLoss(_, retainingGamma: true) = recoveryState.hdrState {
            pendingAvailability = .retainingCurrentGamma
        } else {
            pendingAvailability = .unavailable
        }

        guard let readySince = recoveryState.hdrReadySince else {
            recoveryState.hdrReadySince = now
            BrightnessDiagnosticHistory.record(
                "Observed HDR recovery candidate for display \(displayId); " +
                "waiting \(String(format: "%.1f", hdrRecoveryStabilizationDuration))s for stability; " +
                hdrDiagnosticContext(screen: screen, displayId: displayId)
            )
            return pendingAvailability
        }

        guard now.timeIntervalSince(readySince) >= hdrRecoveryStabilizationDuration else {
            return pendingAvailability
        }

        recordHDRRecovery(screen: screen, displayId: displayId, message: "Stable HDR recovered; resuming brightness")
        resetEDRRequestStepAfterReady(
            displayId: displayId,
            recoveryState: recoveryState,
            now: now
        )
        overlayWindowControllers[displayId]?.setHighFrequencyRendering(false)
        recoveryState.resetHDR(ready: true)
        notifyHDRCooldownEnded(displayId: displayId)
        return .ready(newlyEngaged: true)
    }

    private func beginHDRRecovery(
        screen: NSScreen,
        displayId: CGDirectDisplayID,
        reason: String,
        initialDelay: TimeInterval = 0
    ) {
        let now = Date()
        let recoveryState = displayRecoveryState(for: displayId)
        let newOutage = recoveryState.hdrState == nil
        recoveryState.isHDRReady = false
        recoveryState.isRecoveringFromOutage = true
        recoveryState.hdrReadySince = nil
        recoveryState.lastHDREngagementObservationDate = nil

        if let controller = overlayWindowControllers[displayId] {
            controller.setHighFrequencyRendering(true)
            _ = controller.recoverFromOcclusionIfNeeded(reason: reason)
            if initialDelay <= 0 {
                _ = controller.advanceEDRRequestStep()
            }
        } else if initialDelay <= 0 {
            _ = beginHDREngagement(screen: screen, displayId: displayId)
            return
        }

        let effectiveDelay = max(0, initialDelay)
        recoveryState.hdrState = .waitingForHDR(
            startedAt: now,
            until: now.addingTimeInterval(effectiveDelay + hdrEngagementTimeout),
            nextStepAt: now.addingTimeInterval(
                effectiveDelay > 0 ? effectiveDelay : hdrRequestStepInterval
            )
        )
        recordHDRRecovery(
            screen: screen,
            displayId: displayId,
            message: "\(reason); non-HDR gamma (\(nonHDRTargetParameters(for: screen, displayId: displayId))), stepping HDR trigger request for \(Int(ceil(hdrEngagementTimeout)))s",
            newOutage: newOutage
        )
    }

    private func beginTriggerResetPause(
        screen: NSScreen,
        displayId: CGDirectDisplayID,
        now: Date,
        silent: Bool
    ) {
        let recoveryState = displayRecoveryState(for: displayId)
        let contextBeforeReset = hdrDiagnosticContext(screen: screen, displayId: displayId)
        hdrRecoverySummaries[displayId]?.beforeRecreation = "\(now): \(contextBeforeReset)"
        recoveryState.hasResetTriggerDuringOutage = true
        recoveryState.isRecoveringFromOutage = true
        if !silent {
            recoveryState.preferredAnchorIndex += 1
        }
        closeHDROverlay(displayId: displayId)

        let pauseSeconds = max(1, Int(ceil(hdrTriggerResetPauseDuration)))
        recoveryState.hdrState = .resettingTrigger(
            reopenAt: now.addingTimeInterval(hdrTriggerResetPauseDuration),
            silent: silent
        )
        if !silent {
            notifyHDRCooldownBegan(displayId: displayId, cooldownSeconds: pauseSeconds)
        }
        recordHDRRecovery(
            screen: screen,
            displayId: displayId,
            message: "Pausing HDR trigger for \(pauseSeconds)s before reopening on another anchor"
        )
    }

    private func awaitSystemHeadroom(
        screen: NSScreen,
        displayId: CGDirectDisplayID,
        now: Date
    ) {
        let state = displayRecoveryState(for: displayId)
        if case .awaitingSystemHeadroom = state.hdrState { return }
        overlayWindowControllers[displayId]?.setHighFrequencyRendering(false)
        notifyHDRCooldownEnded(displayId: displayId)
        state.hdrState = .awaitingSystemHeadroom(
            nextProbeAt: now.addingTimeInterval(systemHeadroomProbeInterval)
        )
        recordHDRRecovery(
            screen: screen,
            displayId: displayId,
            message: "HDR trigger is visible and rendering while macOS holds EDR headroom at 1.0; silently awaiting system headroom"
        )
    }

    private func monitorUnavailableHDR(
        screen: NSScreen,
        displayId: CGDirectDisplayID,
        presetLimitsHeadroom: Bool
    ) {
        let now = Date()
        let state = displayRecoveryState(for: displayId)
        if case .monitoringUnavailable = state.hdrState { return }
        overlayWindowControllers[displayId]?.setHighFrequencyRendering(false)
        state.hdrState = .monitoringUnavailable(
            nextRetryAt: now.addingTimeInterval(unavailableTriggerRetryInterval)
        )
        notifyHDRCooldownEnded(displayId: displayId)
        let potentialEdr = screen.maximumPotentialExtendedDynamicRangeColorComponentValue
        let reason = "Display \(displayId) has not recovered HDR after resetting and recreating its trigger." +
            (presetLimitsHeadroom
                ? " Potential EDR \(String(format: "%.2f", potentialEdr)) suggests a display preset that limits HDR headroom."
                : "")
        recordHDRRecovery(screen: screen, displayId: displayId, message: reason + " Monitoring for recovery.")
        let isStillFailing: @MainActor () -> Bool = { [weak self, weak state] in
            guard let self, let state, self.isEnabled,
                  self.displayRecoveryStates[displayId] === state,
                  CGDisplayIsAsleep(displayId) == 0,
                  case .monitoringUnavailable = state.hdrState else { return false }
            return true
        }
        if presetLimitsHeadroom {
            scheduleLimitedDisplayPresetPrompt(reason: reason, while: isStillFailing)
        } else {
            scheduleBrightnessFailurePrompt(reason: reason, while: isStillFailing)
        }
    }

    private func recordHDRRecovery(screen: NSScreen, displayId: CGDirectDisplayID, message: String, newOutage: Bool = false) {
        let context = hdrDiagnosticContext(screen: screen, displayId: displayId)
        let entry = "\(Date()): \(message); \(context)"
        if newOutage || hdrRecoverySummaries[displayId] == nil {
            hdrRecoverySummaries[displayId] = (entry, nil, entry)
        } else {
            hdrRecoverySummaries[displayId]?.latest = entry
        }
        BrightnessDiagnosticHistory.record("Display \(displayId): \(message); \(context)")
    }

    private func recordHDRRecoveryObservationIfNeeded(
        screen: NSScreen,
        displayId: CGDirectDisplayID,
        recoveryState: DisplayRecoveryState,
        message: String,
        minimumInterval: TimeInterval = 2
    ) {
        let now = Date()
        if recoveryState.lastHDREngagementObservationDate.map({
            now.timeIntervalSince($0) < minimumInterval
        }) ?? false {
            return
        }
        recoveryState.lastHDREngagementObservationDate = now
        BrightnessDiagnosticHistory.record(
            "\(message) for display \(displayId); " +
            hdrDiagnosticContext(screen: screen, displayId: displayId)
        )
    }

    private func hdrDiagnosticContext(
        screen: NSScreen,
        displayId: CGDirectDisplayID
    ) -> String {
        let currentEdr = screen.maximumExtendedDynamicRangeColorComponentValue
        let potentialEdr = screen.maximumPotentialExtendedDynamicRangeColorComponentValue
        let referenceEdr = screen.maximumReferenceExtendedDynamicRangeColorComponentValue
        let foregroundApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "unavailable"
        let presentationOptions = NSApplication.shared.currentSystemPresentationOptions
        let isFullScreen = presentationOptions.contains(.fullScreen)

        let overlayDescription: String
        if let window = overlayWindowControllers[displayId]?.window {
            let rendering = (window as? OverlayWindow)?.overlay?.renderingDiagnostics ?? "rendering unavailable"
            let visibility = overlayWindowControllers[displayId]?.visibilityDiagnosticContext ?? "visibility unavailable"
            overlayDescription = "\(visibility), \(rendering)"
        } else {
            overlayDescription = "none"
        }

        return String(
            format: "current/potential/reference EDR %.4f/%.4f/%.4f, foreground %@, fullscreen %@, overlay %@",
            currentEdr,
            potentialEdr,
            referenceEdr,
            foregroundApp,
            isFullScreen ? "true" : "false",
            overlayDescription
        )
    }

    private func notifyHDRCooldownBegan(
        displayId: CGDirectDisplayID,
        cooldownSeconds: Int
    ) {
        NotificationCenter.default.post(
            name: .brightIntoshHDRCooldownDidBegin,
            object: nil,
            userInfo: [
                "cooldownSeconds": cooldownSeconds,
                "displayID": NSNumber(value: displayId),
            ]
        )
    }

    private func notifyHDRCooldownEnded(displayId: CGDirectDisplayID) {
        NotificationCenter.default.post(
            name: .brightIntoshHDRCooldownDidEnd,
            object: nil,
            userInfo: ["displayID": NSNumber(value: displayId)]
        )
    }

    private func restoreNeutralGamma(
        displayId: CGDirectDisplayID,
        gammaTable: GammaTable
    ) {
        let state = fadeState(for: displayId)
        cancelUpwardGammaAdjustment(displayId: displayId)
        let needsRestore = state.task != nil ||
            state.targetParameters != nil ||
            !state.appliedParameters.isNeutral
        guard needsRestore else { return }

        state.task?.cancel()
        state.task = nil
        state.targetParameters = nil
        state.appliedParameters = .neutral
        applyGammaTable(gammaTable, displayId: displayId)
        refreshRecordedMidtoneCurveMarker()
    }

    private func reapplyGammaTableIfNeeded(
        _ gammaTable: GammaTable,
        displayId: CGDirectDisplayID,
        parameters: GammaTransferParameters
    ) -> String? {
        Self.colorStateLock.lock()
        defer { Self.colorStateLock.unlock() }
        return gammaTable.reapplyIfValuesDrifted(
            displayId: displayId,
            parameters: parameters,
            tolerance: gammaTableTolerance
        )
    }

    private func screenForDisplay(_ displayId: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { $0.displayId == displayId }
    }

    private func handlePersistentGammaConflict(
        displayId: CGDirectDisplayID,
        recoveryDetails: String
    ) {
        guard gammaConflictDisplayIds.insert(displayId).inserted else { return }
        let reason = "Display \(displayId) repeatedly reset the gamma table after BrightIntosh applied it."
        captureFailureState(
            displayId: displayId,
            reason: reason,
            recoveryDetails: [recoveryDetails]
        )
        if let gammaTable = gammaTables[displayId] {
            applyGammaTable(gammaTable, displayId: displayId)
        }
        fadeStates[displayId]?.task?.cancel()
        fadeStates[displayId]?.upwardAdjustmentTask?.cancel()
        fadeStates[displayId]?.deferredDiagnosticTask?.cancel()
        fadeStates.removeValue(forKey: displayId)
        displayRecoveryStates.removeValue(forKey: displayId)
        gammaTables.removeValue(forKey: displayId)
        notifyHDRCooldownEnded(displayId: displayId)
        closeHDROverlay(displayId: displayId)
        print("Persistent gamma conflict isolated to display \(displayId): \(reason)")
        BrightnessDiagnosticHistory.record(
            "Gamma conflict isolated to display \(displayId); other displays remain active: \(reason)"
        )
        scheduleBrightnessFailurePrompt(reason: reason) { [weak self] in
            self?.isEnabled == true && self?.gammaConflictDisplayIds.contains(displayId) == true &&
                self?.screenForDisplay(displayId) != nil && CGDisplayIsAsleep(displayId) == 0
        }
    }

    private func handleGammaCaptureFailure(displayId: CGDirectDisplayID) {
        let reason = "CGGetDisplayTransferByTable failed for display \(displayId)."
        guard gammaCaptureFailures[displayId] == nil else { return }
        gammaCaptureFailures[displayId] = reason
        fadeStates[displayId]?.task?.cancel()
        fadeStates[displayId]?.upwardAdjustmentTask?.cancel()
        fadeStates[displayId]?.deferredDiagnosticTask?.cancel()
        fadeStates.removeValue(forKey: displayId)
        displayRecoveryStates.removeValue(forKey: displayId)
        notifyHDRCooldownEnded(displayId: displayId)
        closeHDROverlay(displayId: displayId)
        print("Gamma capture failure isolated to display \(displayId): \(reason)")
        BrightnessDiagnosticHistory.record(
            "Gamma capture failure isolated to display \(displayId); " +
            "other displays remain active and this display will be retried: \(reason)"
        )
        scheduleBrightnessFailurePrompt(reason: reason) { [weak self] in
            self?.isEnabled == true && self?.gammaCaptureFailures[displayId] != nil &&
                self?.screenForDisplay(displayId) != nil && CGDisplayIsAsleep(displayId) == 0
        }
    }

    private func captureFailureState(
        displayId: CGDirectDisplayID,
        reason: String,
        recoveryDetails: [String]
    ) {
        let maxEdr = screenForDisplay(displayId)?.maximumExtendedDynamicRangeColorComponentValue
        let fadeState = fadeStates[displayId]
        let recoveryState = displayRecoveryStates[displayId]
        lastFailureState = """
         - Reason: \(reason)
         - Display ID: \(displayId)
         - Increased brightness setting: \(BrightIntoshSettings.shared.brightintoshActive)
         - Technique enabled: \(isEnabled)
         - Max EDR: \(maxEdr.map { String(format: "%.4f", $0) } ?? "unavailable")
         - Display event timing: \(SupportReportContext.displayEventTiming())
         - Recovery details: \(recoveryDetails.joined(separator: "; "))
         - Consecutive gamma recovery count: \(recoveryState?.consecutiveGammaRecoveries ?? 0)
         - Gamma table: \(gammaTables[displayId].map(String.init(describing:)) ?? "none")
         - Fade applied parameters: \(fadeState.map { String(describing: $0.appliedParameters) } ?? "none")
         - Fade target parameters: \(fadeState?.targetParameters.map(String.init(describing:)) ?? "none")
         - Fade active: \(fadeState?.task != nil)
         - HDR ready: \(recoveryState?.isHDRReady ?? false)
         - Overlay display IDs: \(overlayWindowControllers.keys.sorted())
        """
    }

    func appendSupportDiagnostics(to report: inout String) {
        let hdrReadyDisplayIds = displayRecoveryStates.compactMap { displayId, state in
            state.isHDRReady ? displayId : nil
        }.sorted()
        let consecutiveGammaRecoveries = displayRecoveryStates.reduce(into: [CGDirectDisplayID: Int]()) {
            if $1.value.consecutiveGammaRecoveries > 0 {
                $0[$1.key] = $1.value.consecutiveGammaRecoveries
            }
        }
        let activeHDRRecoveryStates = displayRecoveryStates.compactMap { displayId, state in
            state.hdrState.map { (displayId, $0) }
        }.sorted { $0.0 < $1.0 }
        let pendingUpwardGammaDisplayIds = fadeStates.compactMap { displayId, state in
            state.upwardAdjustmentTask != nil ? displayId : nil
        }.sorted()
        let overlayRenderingDiagnostics = overlayWindowControllers.map { displayId, controller in
            let rendering = (controller.window as? OverlayWindow)?.overlay?.renderingDiagnostics
                ?? "rendering unavailable"
            return "\(displayId): \(rendering)"
        }.sorted()

        if let lastFailureState {
            report += "Gamma state at failure:\n\(lastFailureState)\n"
        }
        report += "Gamma technique:\n"
        report += " - Technique enabled: \(isEnabled)\n"
        report += " - Overlay display IDs: \(overlayWindowControllers.keys.sorted())\n"
        report += " - Gamma tables: \(gammaTables)\n"
        report += " - Fading display IDs: \(fadeStates.keys.sorted())\n"
        report += " - Pending upward gamma display IDs: \(pendingUpwardGammaDisplayIds)\n"
        report += " - HDR-ready display IDs: \(hdrReadyDisplayIds)\n"
        for displayId in hdrRecoverySummaries.keys.sorted() {
            guard let summary = hdrRecoverySummaries[displayId] else { continue }
            report += " - Last HDR outage on display \(displayId):\n   Onset: \(summary.onset)\n   Before recreation: \(summary.beforeRecreation ?? "not recreated")\n   Latest: \(summary.latest)\n"
        }
        report += " - Overlay rendering: \(overlayRenderingDiagnostics)\n"
        if activeHDRRecoveryStates.isEmpty {
            report += " - HDR recovery states: none\n"
        } else {
            report += " - HDR recovery states:\n"
            for (displayId, state) in activeHDRRecoveryStates {
                report += "   · display \(displayId): \(hdrRecoveryDescription(state))\n"
            }
        }
        report += " - HDR loss confirmation: \(String(format: "%.1f", hdrLossConfirmationDuration))s\n"
        report += " - HDR transient loss grace with visible rendering trigger: \(String(format: "%.1f", hdrTransientLossGraceDuration))s\n"
        report += " - HDR recovery stabilization: \(String(format: "%.1f", hdrRecoveryStabilizationDuration))s\n"
        report += " - HDR trigger reset pause: \(Int(hdrTriggerResetPauseDuration))s\n"
        report += " - Consecutive gamma recovery counts: \(consecutiveGammaRecoveries)\n"
        report += " - Gamma capture failures: \(gammaCaptureFailures)\n"
        report += " - Gamma-conflict isolated displays: \(gammaConflictDisplayIds.sorted())\n"
        report += " - Gamma capture deferred (faded-out table): \(deferredGammaCaptureDisplayIds.sorted())\n"
        report += " - Gamma repairs paused (display faded out): \(fadedOutDisplayIds.sorted())\n"
        report += " - Gamma-conflict grace remaining: \(max(0, Int(ceil(gammaConflictChecksAllowedAfter.timeIntervalSinceNow))))s\n"
        report += " - Integrity poll active: \(integrityPollTask != nil)\n"
    }

    private func hdrRecoveryDescription(_ state: HDRRecoveryState) -> String {
        switch state {
        case .waitingForDisplayWake:
            return "waiting for display wake"
        case let .confirmingLoss(until, retainingGamma):
            return "confirming HDR loss with \(retainingGamma ? "retained" : "non-HDR") gamma, " +
                "\(max(0, Int(ceil(until.timeIntervalSinceNow))))s remaining"
        case let .waitingForHDR(_, until, _):
            return "waiting for HDR with stepped headroom requests, \(max(0, Int(ceil(until.timeIntervalSinceNow))))s remaining"
        case let .resettingTrigger(reopenAt, silent):
            return "pausing trigger before reopening (\(silent ? "silent" : "notified")), " +
                "\(max(0, Int(ceil(reopenAt.timeIntervalSinceNow))))s remaining"
        case let .awaitingSystemHeadroom(nextProbeAt):
            return "silently awaiting system EDR headroom, next probe in " +
                "\(max(0, Int(ceil(nextProbeAt.timeIntervalSinceNow))))s"
        case let .monitoringUnavailable(nextRetryAt):
            return "monitoring unavailable HDR without disabling brightness, next retry in " +
                "\(max(0, Int(ceil(nextRetryAt.timeIntervalSinceNow))))s"
        }
    }
}
