//
//  AppDelegate.swift
//  BrightIntosh
//
//  Created by Niklas Rousset on 12.07.23.
//

import Cocoa
import KeyboardShortcuts
import ServiceManagement
import StoreKit
import CoreSpotlight
import SwiftUI
import WidgetKit

@MainActor
class BrightIntoshAppDelegate: NSObject {
    
    private lazy var settingsWindowController = SettingsWindowController()
    
    private var statusBarMenu: StatusBarMenu?
    private var brightnessManager: (any BrightnessManaging)?
    private var automationManager: AutomationManager?
    private var incompatibleAppsMonitor: IncompatibleAppsMonitor?
    private var hdrCooldownNoticeMonitor: HDRCooldownNoticeMonitor?
    private var supportedDevice: Bool = false

    @objc func increaseBrightness() {
        adjustBrightness(by: 0.05)
    }

    @objc func decreaseBrightness() {
        adjustBrightness(by: -0.05)
    }

    private func adjustBrightness(by amount: Float) {
        guard BrightIntoshSettings.shared.fineGrainedBrightnessControl else {
            return
        }
        let brightness = BrightIntoshSettings.shared.brightness + amount
        BrightIntoshSettings.shared.brightness = min(max(brightness, 0), 1)
    }
    
    func addKeyListeners() {
        KeyboardShortcuts.onKeyUp(for: .toggleBrightIntosh) {
            self.toggleBrightIntosh()
        }
        KeyboardShortcuts.onKeyUp(for: .increaseBrightness) {
            self.increaseBrightness()
        }
        KeyboardShortcuts.onKeyUp(for: .decreaseBrightness) {
            self.decreaseBrightness()
        }
        KeyboardShortcuts.onKeyUp(for: .openSettings, action: {
            self.showSettingsWindow()
        })

        Self.updateBrightnessStepShortcuts()
        BrightIntoshSettings.shared.addListener(setting: "fineGrainedBrightnessControl") {
            Self.updateBrightnessStepShortcuts()
        }
    }

    /// The increase/decrease brightness shortcuts only have an effect with fine-grained
    /// brightness control, so only hold their global hotkeys while it is enabled.
    /// If another action already uses the same key combination, they are unassigned.
    static func updateBrightnessStepShortcuts() {
        let stepNames: [KeyboardShortcuts.Name] = [.increaseBrightness, .decreaseBrightness]
        let otherNames: [KeyboardShortcuts.Name] = [.toggleBrightIntosh, .openSettings]

        let takenShortcuts = otherNames.compactMap { KeyboardShortcuts.getShortcut(for: $0) }
        for name in stepNames {
            if let shortcut = KeyboardShortcuts.getShortcut(for: name), takenShortcuts.contains(shortcut) {
                KeyboardShortcuts.setShortcut(nil, for: name)
            }
        }

        if BrightIntoshSettings.shared.fineGrainedBrightnessControl {
            KeyboardShortcuts.enable(stepNames)
        } else {
            KeyboardShortcuts.disable(stepNames)
        }
        // Unassigning a shortcut releases its key combination, even if another action uses it.
        KeyboardShortcuts.enable(otherNames)
    }
    
    @objc func toggleBrightIntosh() {
        Task { @MainActor in
            if !BrightIntoshSettings.shared.brightintoshActive && !checkBatteryAutomationContradiction() {
                return
            }
            
            let active = !BrightIntoshSettings.shared.brightintoshActive
            BrightIntoshSettings.shared.setBrightintoshActive(
                active,
                reason: active ? "enabled by user" : "disabled by user"
            )
            if active && BrightIntoshSettings.shared.brightintoshActive {
                ReviewPrompter.requestReviewIfAppropriate()
            }
        }
    }
    
    func welcomeWindow() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let controller = WelcomeWindowController(supportedDevice: supportedDevice)
        NSApp.runModal(for: controller.window!)
    }
    
    func showSettingsWindow() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        self.settingsWindowController.showWindow(nil)
    }

    
    func addSettingsToIndex() {
        let attributeSet = CSSearchableItemAttributeSet(contentType: UTType.application)
        attributeSet.title = NSLocalizedString("BrightIntosh Settings", comment: "")
        attributeSet.contentDescription = "Open the settings of BrightIntosh"
        attributeSet.thumbnailData = URL(string: "https://brightintosh.de/brightintosh_sm.png")!.dataRepresentation
        attributeSet.alternateNames = ["BrightIntosh Settings", "BrightIntosh", "Settings", "brightness"]

        let item = CSSearchableItem(uniqueIdentifier: "de.brightintosh.app.settings", domainIdentifier: "de.brightintosh.app", attributeSet: attributeSet)
        
        Task {
            do {
                try await CSSearchableIndex.default().indexSearchableItems([item])
            } catch {
                print("Error indexing settings")
            }
        }
    }
}

extension BrightIntoshAppDelegate: NSApplicationDelegate {

    func applicationProtectedDataWillBecomeUnavailable(_ notification: Notification) {
        brightnessManager?.protectedDataWillBecomeUnavailable()
    }

    func applicationProtectedDataDidBecomeAvailable(_ notification: Notification) {
        brightnessManager?.protectedDataDidBecomeAvailable()
    }
    
    func application(
        _ application: NSApplication,
        continue userActivity: NSUserActivity,
        restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void
    ) -> Bool {
        if userActivity.activityType == CSSearchableItemActionType,
           let uniqueIdentifier = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String {
            if uniqueIdentifier == "de.brightintosh.app.settings" {
                self.showSettingsWindow()
                return true
            }
        }
        return false
    }
    
    func applicationDidFinishLaunching(_ aNotification: Notification) {
        if cliBase() {
            exit(0);
        }
        if terminateIfAnotherInstanceIsRunning() {
            return
        }
        self.applyActivationPolicy()
        
        supportedDevice = isSetupSupported()

        if UserDefaults.standard.object(forKey: "agreementAccepted") == nil || !UserDefaults.standard.bool(forKey: "agreementAccepted") {
            welcomeWindow()
        }
        
        if !supportedDevice {
            BrightIntoshSettings.shared.brightIntoshOnlyOnBuiltIn = false
        }
        
        brightnessManager = BrightnessManager()
        SupportReportContext.brightnessManager = brightnessManager
        automationManager = AutomationManager()
        incompatibleAppsMonitor = IncompatibleAppsMonitor()
        hdrCooldownNoticeMonitor = HDRCooldownNoticeMonitor()
        NotificationCenter.default.addObserver(forName: .brightIntoshShowPaywall, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.showSettingsWindow()
            }
        }
        
        statusBarMenu = StatusBarMenu(automationManager: automationManager!, settingsWindowController: settingsWindowController, toggleBrightIntosh: toggleBrightIntosh)
        
        // Register global hotkeys
        addKeyListeners()
        
        BrightIntoshSettings.shared.addListener(setting: "brightintoshActive") {
#if swift(>=6.2)
            if #available(macOS 26.0, *) {
                ControlCenter.shared.reloadControls(ofKind: brightintoshActiveControlKind)
            }
#endif
            print("Brightness: \(BrightIntoshSettings.shared.brightintoshActive ? "ON" : "OFF")")
            if BrightIntoshSettings.shared.brightintoshActive {
                ReviewPrompter.recordUsage()
            }
            /* Show Settings Store Window, when user is not authorized */
            guard !Authorizer.shared.isAllowed() else { return }
            Task { @MainActor in
                NotificationCenter.default.post(name: .brightIntoshShowPaywall, object: nil)
            }
        }
        
        BrightIntoshSettings.shared.addListener(setting: "showInDock", callback: {
            self.applyActivationPolicy()
        });
        
        if BrightIntoshSettings.shared.brightintoshActive {
            ReviewPrompter.recordUsage()
        }
        
        Task {
            addSettingsToIndex()
        }
        
        ProcessInfo.processInfo.disableSuddenTermination()
    }
    
    func applyActivationPolicy() {
        if BrightIntoshSettings.shared.showInDock {
            NSApp.setActivationPolicy(.regular)
        } else {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private func terminateIfAnotherInstanceIsRunning() -> Bool {
        guard let bundleIdentifier = Bundle.main.bundleIdentifier else {
            return false
        }
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let otherInstances = NSRunningApplication
            .runningApplications(withBundleIdentifier: bundleIdentifier)
            .filter { $0.processIdentifier != currentPID && !$0.isTerminated }
        guard let existingInstance = otherInstances.first else {
            return false
        }
        existingInstance.activate()
        NSApp.terminate(nil)
        return true
    }
    
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        self.showSettingsWindow()
        return false
    }
    
    @objc func openSettings() {
        self.showSettingsWindow()
    }
    
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu(title: "BrightIntosh")
        
        let settingsItem = NSMenuItem(title: String(localized: "Settings"), action: #selector(openSettings), keyEquivalent: "")
        settingsItem.image = NSImage(systemSymbolName: "gear", accessibilityDescription: String(localized: "Settings"))
        menu.addItem(settingsItem)
        
        return menu
    }
}

@main
struct AppWithMenuBarExtra: App {
    @NSApplicationDelegateAdaptor private var appDelegate: BrightIntoshAppDelegate
    @Environment(\.openSettings) private var openSettings

    var body: some Scene {}
}
