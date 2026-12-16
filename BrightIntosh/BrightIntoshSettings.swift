//
//  Settings.swift
//  BrightIntosh
//
//  Created by Niklas Rousset on 23.09.23.
//

import Foundation
import ServiceManagement

extension UserDefaults {
    @objc dynamic var active: Bool {
        return bool(forKey: "active")
    }
    
    @objc dynamic var cliBrightness: Float {
        return float(forKey: "cliBrightness")
    }

    @objc dynamic var preserveColorAccuracy: Bool {
        return bool(forKey: "preserveColorAccuracy")
    }
}

@MainActor
class BrightIntoshSettings {
    static let shared: BrightIntoshSettings = BrightIntoshSettings()
    
    public var ignoreAppTransaction = false
    public private(set) var brightintoshActiveChangeReason: String?
    
    public static let defaults = UserDefaults(suiteName: defaultsSuiteName)!
    
    public static func getUserDefault<T>(key: String, defaultValue: T) -> T {
        if let value = defaults.object(forKey: key) as? T {
            return value
        }
        return defaultValue
    }

    public var brightintoshActive: Bool = BrightIntoshSettings.getUserDefault(key: "active", defaultValue: true) {
        didSet {
            BrightIntoshSettings.defaults.setValue(brightintoshActive, forKey: "active")
            callListeners(setting: "brightintoshActive")
        }
    }

    public func setBrightintoshActive(_ active: Bool, reason: String) {
        guard active != brightintoshActive else { return }
        let previousReason = brightintoshActiveChangeReason
        brightintoshActiveChangeReason = reason
        defer { brightintoshActiveChangeReason = previousReason }
        brightintoshActive = active
    }
    
    public var brightIntoshOnlyOnBuiltIn: Bool = BrightIntoshSettings.getUserDefault(key: "brightIntoshOnlyOnBuiltIn", defaultValue: false) {
        didSet {
            BrightIntoshSettings.defaults.setValue(brightIntoshOnlyOnBuiltIn, forKey: "brightIntoshOnlyOnBuiltIn")
            callListeners(setting: "brightIntoshOnlyOnBuiltIn")
        }
    }

    public var disableWhenLidClosed: Bool = BrightIntoshSettings.getUserDefault(key: "disableWhenLidClosed", defaultValue: false) {
        didSet {
            BrightIntoshSettings.defaults.setValue(disableWhenLidClosed, forKey: "disableWhenLidClosed")
            callListeners(setting: "disableWhenLidClosed")
        }
    }
    
    /// Banner on the affected display when macOS delays HDR / boosted brightness (retry cooldown).
    public var showHDRRetryCooldownNotice: Bool = BrightIntoshSettings.getUserDefault(key: "showHDRRetryCooldownNotice", defaultValue: true) {
        didSet {
            BrightIntoshSettings.defaults.setValue(showHDRRetryCooldownNotice, forKey: "showHDRRetryCooldownNotice")
            callListeners(setting: "showHDRRetryCooldownNotice")
        }
    }
    
    /// Banner when another running app may interfere with BrightIntosh display control.
    public var showIncompatibleAppsNotice: Bool = BrightIntoshSettings.getUserDefault(key: "showIncompatibleAppsInterferenceNotice", defaultValue: true) {
        didSet {
            BrightIntoshSettings.defaults.setValue(showIncompatibleAppsNotice, forKey: "showIncompatibleAppsInterferenceNotice")
            callListeners(setting: "showIncompatibleAppsNotice")
        }
    }
    
    public var useAlternateBrightnessBackend: Bool = BrightIntoshSettings.getUserDefault(key: "useAlternateBrightnessBackend", defaultValue: false) {
        didSet {
            BrightIntoshSettings.defaults.setValue(useAlternateBrightnessBackend, forKey: "useAlternateBrightnessBackend")
            callListeners(setting: "useAlternateBrightnessBackend")
        }
    }
    
    public var waitForHDRBeforeIncreasingBrightness: Bool = BrightIntoshSettings.getUserDefault(key: "waitForHDRBeforeIncreasingBrightness", defaultValue: false) {
        didSet {
            BrightIntoshSettings.defaults.setValue(waitForHDRBeforeIncreasingBrightness, forKey: "waitForHDRBeforeIncreasingBrightness")
            callListeners(setting: "waitForHDRBeforeIncreasingBrightness")
        }
    }

    /// Hidden preference for a future color-accuracy toggle. When `true`, disables non-linear
    /// SDR midtone gamma lift while system EDR headroom is capped at 1.0.
    public var preserveColorAccuracy: Bool = BrightIntoshSettings.getUserDefault(key: "preserveColorAccuracy", defaultValue: false) {
        didSet {
            guard oldValue != preserveColorAccuracy else { return }
            BrightIntoshSettings.defaults.setValue(preserveColorAccuracy, forKey: "preserveColorAccuracy")
            callListeners(setting: "preserveColorAccuracy")
        }
    }
    
    public var fineGrainedBrightnessControl: Bool = BrightIntoshSettings.getUserDefault(key: "fineGrainedBrightnessControl", defaultValue: false) {
        didSet {
            BrightIntoshSettings.defaults.setValue(fineGrainedBrightnessControl, forKey: "fineGrainedBrightnessControl")
            callListeners(setting: "fineGrainedBrightnessControl")
        }
    }
    
    private var brightnessPersistenceTask: Task<Void, Never>?

    public var brightness: Float = BrightIntoshSettings.getUserDefault(key: "brightness", defaultValue: 1.0) {
        didSet {
            let clampedBrightness = min(max(brightness, 0), 1)
            if brightness != clampedBrightness {
                brightness = clampedBrightness
            }
            guard abs(oldValue - clampedBrightness) > 0.0001 else {
                return
            }
            scheduleBrightnessPersistence(clampedBrightness)
            callListeners(setting: "brightness")
        }
    }

    public func flushPendingBrightnessPersistence() {
        guard brightnessPersistenceTask != nil else { return }
        brightnessPersistenceTask?.cancel()
        brightnessPersistenceTask = nil
        BrightIntoshSettings.defaults.setValue(brightness, forKey: "brightness")
    }

    private func scheduleBrightnessPersistence(_ value: Float) {
        brightnessPersistenceTask?.cancel()
        brightnessPersistenceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            BrightIntoshSettings.defaults.setValue(value, forKey: "brightness")
            self?.brightnessPersistenceTask = nil
        }
    }
    
    public var hideMenuBarItem: Bool = BrightIntoshSettings.getUserDefault(key: "hideMenuBarItem", defaultValue: false) {
        didSet {
            BrightIntoshSettings.defaults.setValue(hideMenuBarItem, forKey: "hideMenuBarItem")
            callListeners(setting: "hideMenuBarItem")
        }
    }
    
    public var batteryAutomation: Bool = BrightIntoshSettings.getUserDefault(key: "batteryAutomation", defaultValue: false) {
        didSet {
            BrightIntoshSettings.defaults.setValue(batteryAutomation, forKey: "batteryAutomation")
            callListeners(setting: "batteryAutomation")
        }
    }
    
    public var batteryAutomationThreshold: Int = BrightIntoshSettings.getUserDefault(key: "batteryAutomationThreshold", defaultValue: 50) {
        didSet {
            BrightIntoshSettings.defaults.setValue(batteryAutomationThreshold, forKey: "batteryAutomationThreshold")
            callListeners(setting: "batteryAutomationThreshold")
        }
    }
    
    public var powerAdapterAutomation: Bool = BrightIntoshSettings.getUserDefault(key: "powerAdapterAutomation", defaultValue: false) {
        didSet {
            BrightIntoshSettings.defaults.setValue(powerAdapterAutomation, forKey: "powerAdapterAutomation")
            callListeners(setting: "powerAdapterAutomation")
        }
    }
    
    public var timerAutomation: Bool = BrightIntoshSettings.getUserDefault(key: "timerAutomation", defaultValue: false) {
        didSet {
            BrightIntoshSettings.defaults.setValue(timerAutomation, forKey: "timerAutomation")
            callListeners(setting: "timerAutomation")
        }
    }
    
    public var timerAutomationTimeout: Int = BrightIntoshSettings.getUserDefault(key: "timerAutomationTimeout", defaultValue: 180) {
        didSet {
            BrightIntoshSettings.defaults.setValue(timerAutomationTimeout, forKey: "timerAutomationTimeout")
            callListeners(setting: "timerAutomationTimeout")
        }
    }
    
    public var showInDock: Bool = BrightIntoshSettings.getUserDefault(key: "showInDock", defaultValue: false) {
        didSet {
            BrightIntoshSettings.defaults.setValue(showInDock, forKey: "showInDock")
            callListeners(setting: "showInDock")
        }
    }
    
    public private(set) var launchAtLoginStatus = SMAppService.mainApp.status
    public private(set) var launchAtLoginError: String?

    public var launchAtLogin: Bool {
        get { launchAtLoginStatus == .enabled }
        set { setLaunchAtLogin(newValue) }
    }

    public func refreshLaunchAtLoginStatus() {
        let status = SMAppService.mainApp.status
        if status != launchAtLoginStatus {
            launchAtLoginError = nil
        }
        launchAtLoginStatus = status
        callListeners(setting: "launchAtLogin")
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        launchAtLoginError = nil
        do {
            if enabled {
                if service.status != .enabled && service.status != .requiresApproval {
                    try service.register()
                }
            } else if service.status != .notRegistered {
                try service.unregister()
            }
        } catch {
            launchAtLoginError = error.localizedDescription
        }

        launchAtLoginStatus = service.status
        if launchAtLoginError == nil {
            if enabled && launchAtLoginStatus != .enabled && launchAtLoginStatus != .requiresApproval {
                launchAtLoginError = String(localized: "macOS did not enable launch on login. Try again or add BrightIntosh in System Settings.")
            } else if !enabled && launchAtLoginStatus != .notRegistered {
                launchAtLoginError = String(localized: "macOS did not disable launch on login. Check BrightIntosh in System Settings.")
            }
        }
        callListeners(setting: "launchAtLogin")
    }
    
    private var listeners: [String: [()->()]] = [:]
    
    var activeObserver: NSKeyValueObservation?
    var cliBrightnessObserver: NSKeyValueObservation?
    var preserveColorAccuracyObserver: NSKeyValueObservation?

    init() {
        migrateUserDefaultsToAppGroups();
        
        activeObserver = BrightIntoshSettings.defaults.observe(\.active, options: [.initial, .new], changeHandler: { (_, _) in
            Task { @MainActor in
                let active = BrightIntoshSettings.defaults.bool(forKey: "active")
                if active != self.brightintoshActive {
                    self.setBrightintoshActive(active, reason: "changed by external control")
                }
            }
        })
        cliBrightnessObserver = BrightIntoshSettings.defaults.observe(\.cliBrightness, options: [.new], changeHandler: { (defaults, change) in
            Task { @MainActor in
                if let newValue = change.newValue, self.brightness != newValue {
                    self.brightness = newValue
                }
            }
        })
        preserveColorAccuracyObserver = BrightIntoshSettings.defaults.observe(\.preserveColorAccuracy, options: [.new], changeHandler: { (_, _) in
            Task { @MainActor in
                let updated = BrightIntoshSettings.defaults.bool(forKey: "preserveColorAccuracy")
                if updated != self.preserveColorAccuracy {
                    self.preserveColorAccuracy = updated
                }
            }
        })
        
    }
    
    private func refreshState() {
        brightintoshActive = BrightIntoshSettings.getUserDefault(key: "active", defaultValue: true)
        brightIntoshOnlyOnBuiltIn = BrightIntoshSettings.getUserDefault(key: "brightIntoshOnlyOnBuiltIn", defaultValue: false)
        disableWhenLidClosed = BrightIntoshSettings.getUserDefault(key: "disableWhenLidClosed", defaultValue: false)
        showHDRRetryCooldownNotice = BrightIntoshSettings.getUserDefault(key: "showHDRRetryCooldownNotice", defaultValue: true)
        showIncompatibleAppsNotice = BrightIntoshSettings.getUserDefault(key: "showIncompatibleAppsInterferenceNotice", defaultValue: true)
        useAlternateBrightnessBackend = BrightIntoshSettings.getUserDefault(key: "useAlternateBrightnessBackend", defaultValue: false)
        waitForHDRBeforeIncreasingBrightness = BrightIntoshSettings.getUserDefault(key: "waitForHDRBeforeIncreasingBrightness", defaultValue: false)
        preserveColorAccuracy = BrightIntoshSettings.getUserDefault(key: "preserveColorAccuracy", defaultValue: false)
        fineGrainedBrightnessControl = BrightIntoshSettings.getUserDefault(key: "fineGrainedBrightnessControl", defaultValue: false)
        brightness = BrightIntoshSettings.getUserDefault(key: "brightness", defaultValue: 1.0)
        hideMenuBarItem = BrightIntoshSettings.getUserDefault(key: "hideMenuBarItem", defaultValue: false)
        batteryAutomation = BrightIntoshSettings.getUserDefault(key: "batteryAutomation", defaultValue: false)
        batteryAutomationThreshold = BrightIntoshSettings.getUserDefault(key: "batteryAutomationThreshold", defaultValue: 50)
        powerAdapterAutomation = BrightIntoshSettings.getUserDefault(key: "powerAdapterAutomation", defaultValue: false)
        timerAutomation = BrightIntoshSettings.getUserDefault(key: "timerAutomation", defaultValue: false)
        timerAutomationTimeout = BrightIntoshSettings.getUserDefault(key: "timerAutomationTimeout", defaultValue: 180)
    }
    
    public func addListener(setting: String, callback: @escaping () ->()) {
        if !listeners.keys.contains(setting) {
            listeners[setting] = []
        }
        listeners[setting]?.append(callback)
    }
    
    private func callListeners(setting: String) {
        if let setting_listeners = listeners[setting] {
            setting_listeners.forEach { callback in
                callback()
            }
        }
    }
    
    private func migrateUserDefaultsToAppGroups() {
        let userDefaults = UserDefaults.standard
        let didMigrateToAppGroups = "didMigrateToAppGroups"
        
        if !BrightIntoshSettings.defaults.bool(forKey: didMigrateToAppGroups) {
            for key in userDefaults.dictionaryRepresentation().keys {
                BrightIntoshSettings.defaults.set(userDefaults.dictionaryRepresentation()[key], forKey: key)
            }
            BrightIntoshSettings.defaults.set(true, forKey: didMigrateToAppGroups)
            refreshState();
            print("Successfully migrated defaults")
        }
    }
}
