//
//  SettingsWindow.swift
//  BrightIntosh
//
//  Created by Niklas Rousset on 17.09.23.
//

import KeyboardShortcuts
import OSLog
import ServiceManagement
import SwiftUI

@MainActor
class BasicSettingsViewModel: ObservableObject {
    /*
     This View Model is used for settings that can be changed via shortcuts or another way other than the settings UI, so changes can be obeserved and showed in the UI.
     */
    private var brightIntoshActive = BrightIntoshSettings.shared.brightintoshActive
    var brightIntoshActiveToggle: Bool {
        set {
            BrightIntoshSettings.shared.setBrightintoshActive(
                newValue,
                reason: newValue ? "enabled by user" : "disabled by user"
            )
        }
        get { return brightIntoshActive }
    }
    private var brightness = BrightIntoshSettings.shared.brightness
    var brightnessSlider: Float {
        set { BrightIntoshSettings.shared.brightness = newValue }
        get { return brightness }
    }
    private var batteryAutomation = BrightIntoshSettings.shared.batteryAutomation
    var batteryAutomationToggle: Bool {
        set { BrightIntoshSettings.shared.batteryAutomation = newValue }
        get { return batteryAutomation }
    }

    private var timerAutomation = BrightIntoshSettings.shared.timerAutomation
    var timerAutomationToggle: Bool {
        set { BrightIntoshSettings.shared.timerAutomation = newValue }
        get { return timerAutomation }
    }
    
    private var timerAutomationTimeoutValue = BrightIntoshSettings.shared.timerAutomationTimeout
    var timerAutomationTimeout: Int {
        set {
            BrightIntoshSettings.shared.timerAutomation = newValue > 0
            BrightIntoshSettings.shared.timerAutomationTimeout = newValue
        }
        get { return timerAutomationToggle ? timerAutomationTimeoutValue : 0 }
    }
    
    private var powerAdapterAutomation = BrightIntoshSettings.shared.powerAdapterAutomation
    var powerAdapterAutomationToggle: Bool {
        set { BrightIntoshSettings.shared.powerAdapterAutomation = newValue }
        get { return powerAdapterAutomation }
    }

    @Published private(set) var launchAtLoginStatus = BrightIntoshSettings.shared.launchAtLoginStatus
    @Published private(set) var launchAtLoginError = BrightIntoshSettings.shared.launchAtLoginError
    var launchAtLoginToggle: Bool {
        get { launchAtLoginStatus == .enabled }
        set { BrightIntoshSettings.shared.launchAtLogin = newValue }
    }

    init() {
        BrightIntoshSettings.shared.addListener(setting: "launchAtLogin") {
            self.launchAtLoginStatus = BrightIntoshSettings.shared.launchAtLoginStatus
            self.launchAtLoginError = BrightIntoshSettings.shared.launchAtLoginError
        }
        BrightIntoshSettings.shared.addListener(setting: "brightintoshActive") {
            if BrightIntoshSettings.shared.brightintoshActive && !checkBatteryAutomationContradiction() {
                BrightIntoshSettings.shared.setBrightintoshActive(
                    false,
                    reason: "battery automation prevented activation"
                )
            }
            if self.brightIntoshActive != BrightIntoshSettings.shared.brightintoshActive {
                self.brightIntoshActive = BrightIntoshSettings.shared.brightintoshActive
                self.objectWillChange.send()
            }
        }
        BrightIntoshSettings.shared.addListener(setting: "brightness") {
            if self.brightness != BrightIntoshSettings.shared.brightness {
                self.brightness = BrightIntoshSettings.shared.brightness
                self.objectWillChange.send()
            }
        }
        BrightIntoshSettings.shared.addListener(setting: "batteryAutomation") {
            if self.batteryAutomation != BrightIntoshSettings.shared.batteryAutomation {
                self.batteryAutomation = BrightIntoshSettings.shared.batteryAutomation
                self.objectWillChange.send()
            }
        }
        BrightIntoshSettings.shared.addListener(setting: "timerAutomation") {
            if self.timerAutomation != BrightIntoshSettings.shared.timerAutomation {
                self.timerAutomation = BrightIntoshSettings.shared.timerAutomation
                self.objectWillChange.send()
            }
        }
        BrightIntoshSettings.shared.addListener(setting: "timerAutomationTimeout") {
            if self.timerAutomationTimeoutValue != BrightIntoshSettings.shared.timerAutomationTimeout {
                self.timerAutomationTimeoutValue = BrightIntoshSettings.shared.timerAutomationTimeout
                self.objectWillChange.send()
            }
        }
        BrightIntoshSettings.shared.addListener(setting: "powerAdapterAutomation") {
            if self.powerAdapterAutomation != BrightIntoshSettings.shared.powerAdapterAutomation {
                self.powerAdapterAutomation = BrightIntoshSettings.shared.powerAdapterAutomation
                self.objectWillChange.send()
            }
        }
    }
}

struct CliInstallationSheet: View {
    @Binding var isPresented: Bool
    
    var body: some View {
        VStack(alignment: .leading) {
            Text("Install the BrightIntosh CLI")
                .font(.title)
            HStack {
                Text(getCliInstallCommand())
                    .textSelection(.enabled)
                    .font(.caption)
                    .monospaced()
                Button(action: copyToClipboard) {
                    Image(systemName: "document.on.document")
                }
            }
                .frame(maxWidth: .infinity)
                .padding(10)
                .background(Color.black)
                .foregroundStyle(.white)
                .clipShape(.rect(cornerRadius: 15.0))
            Text("Help")
                .font(.title2)
            Text(getHelpText())
                .monospaced()
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color.black)
                .foregroundStyle(.white)
                .clipShape(.rect(cornerRadius: 15.0))
            HStack {
                Spacer()
                Button("Done") {
                    isPresented = false
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(maxWidth: .infinity, maxHeight:    .infinity)
            .padding()
            .navigationBarBackButtonHidden(false)
    }
    
    func copyToClipboard() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(getCliInstallCommand(), forType: .string)
    }
    
    func getCliInstallCommand() -> String {
        let bundlePath = Bundle.main.bundlePath
        return "echo \"alias brightintosh='\(bundlePath)/Contents/Resources/cli.sh'\" >> ~/.zshrc && source ~/.zshrc"
    }
}

struct SupportReportSheet: View {
    @Binding var isPresented: Bool
    @State private var includeRunningApplications = true
    @State private var report = ""
    @State private var isGenerating = false
    @State private var didCopy = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Support report")
                .font(.title2)
                .bold()
            
            Text("Review the report before sharing it. It includes device, display, and BrightIntosh diagnostics.")
                .font(.caption)
                .foregroundStyle(.secondary)
            
            Toggle("Include running applications", isOn: $includeRunningApplications)
                .onChange(of: includeRunningApplications) { _, _ in
                    Task { await regenerateReport() }
                }
            
            Group {
                if isGenerating {
                    ProgressView("Generating report…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        Text(report)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(10)
                    .background(Color.black.opacity(0.85))
                    .foregroundStyle(.white)
                    .clipShape(.rect(cornerRadius: 12))
                }
            }
            .frame(minHeight: 280, maxHeight: .infinity)
            
            HStack {
                if didCopy {
                    Text("Copied to clipboard")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Copy to clipboard") {
                    copyReport()
                }
                .disabled(report.isEmpty || isGenerating)
                Button("Done") {
                    isPresented = false
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 520, height: 480)
        .task {
            await regenerateReport()
        }
    }
    
    private func regenerateReport() async {
        isGenerating = true
        didCopy = false
        report = await generateReport(includeRunningApplications: includeRunningApplications)
        isGenerating = false
    }
    
    private func copyReport() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(report, forType: .string)
        didCopy = true
    }
}

struct AdvancedSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var useAlternateBrightnessBackend = BrightIntoshSettings.shared.useAlternateBrightnessBackend
    @State private var waitForHDRBeforeIncreasingBrightness = BrightIntoshSettings.shared.waitForHDRBeforeIncreasingBrightness
    @State private var showHDRRetryCooldownNotice = BrightIntoshSettings.shared.showHDRRetryCooldownNotice
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Advanced")
                .font(.title2)
                .bold()
            
            VStack(alignment: .leading, spacing: 12) {
                Toggle(
                    "Use alternate brightness backend",
                    isOn: $useAlternateBrightnessBackend
                )
                .onChange(of: useAlternateBrightnessBackend) { _, new in
                    BrightIntoshSettings.shared.useAlternateBrightnessBackend = new
                }
                
                if useAlternateBrightnessBackend {
                    Toggle(
                        "Wait for HDR before increasing brightness",
                        isOn: $waitForHDRBeforeIncreasingBrightness
                    )
                    .onChange(of: waitForHDRBeforeIncreasingBrightness) { _, new in
                        BrightIntoshSettings.shared.waitForHDRBeforeIncreasingBrightness = new
                    }
                }

                Toggle(
                    "Show a notice when boosted brightness needs a short delay",
                    isOn: $showHDRRetryCooldownNotice
                )
                .onChange(of: showHDRRetryCooldownNotice) { _, new in
                    BrightIntoshSettings.shared.showHDRRetryCooldownNotice = new
                }
                
                Text("These options can help when extra brightness does not behave as expected.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            
            HStack {
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 420)
    }
}

struct BasicSettings: View {
    @ObservedObject var viewModel = BasicSettingsViewModel()
    
    @State private var showInDock = BrightIntoshSettings.shared.showInDock
    @State private var hideMenuBarItem = BrightIntoshSettings.shared.hideMenuBarItem
    @State private var brightIntoshOnlyOnBuiltIn = BrightIntoshSettings.shared.brightIntoshOnlyOnBuiltIn
    @State private var disableWhenLidClosed = BrightIntoshSettings.shared.disableWhenLidClosed
    @State private var showIncompatibleAppsNotice = BrightIntoshSettings.shared.showIncompatibleAppsNotice
    @State private var fineGrainedBrightnessControl = BrightIntoshSettings.shared.fineGrainedBrightnessControl
    @State private var batteryLevelThreshold = BrightIntoshSettings.shared.batteryAutomationThreshold
    @State private var timerAutomationTimeout = BrightIntoshSettings.shared.timerAutomationTimeout

    @State private var entitledToUnrestrictedUse = false
    @Environment(\.isUnrestrictedUser) private var isUnrestrictedUser: Bool
    
    @State private var showCliPopup = false
    @State private var showSupportReportSheet = false
    @State private var showAdvancedSettingsSheet = false

    var body: some View {
        ScrollView {
            Form {
                Section(header: Text("Brightness").bold()) {
                    Toggle("Increased brightness", isOn: $viewModel.brightIntoshActiveToggle)
                    Toggle(
                        "Fine grained brightness control",
                        isOn: $fineGrainedBrightnessControl
                    )
                    .onChange(of: fineGrainedBrightnessControl) { _, new in
                        BrightIntoshSettings.shared.fineGrainedBrightnessControl = new
                    }
                    if fineGrainedBrightnessControl {
                        Slider(value: $viewModel.brightnessSlider, in: 0.0...1.0) {
                            Text("Brightness")
                        }
                        Text("Controls how far BrightIntosh shifts the brightness range up. You can still use your Mac's normal brightness keys.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if isDeviceSupported() {
                        Toggle(
                            "Don't apply increased brightness to external XDR displays",
                            isOn: $brightIntoshOnlyOnBuiltIn
                        )
                        .onChange(of: brightIntoshOnlyOnBuiltIn) { _, new in
                            BrightIntoshSettings.shared.brightIntoshOnlyOnBuiltIn = new
                        }
                    } else {
                        Label(
                            "Your device doesn't have a built-in XDR display. Increased brightness can only be enabled for external XDR displays.",
                            systemImage: "exclamationmark.triangle.fill"
                        ).foregroundColor(Color.yellow)
                    }
                }
                Section(header: Text("Timer").bold()) {
                    Picker(selection: $viewModel.timerAutomationTimeout, label: Text("Disable after")) {
                        Text("Never").tag(0)
                        ForEach(Array(stride(from: 10, to: 51, by: 10)), id: \.self) {
                            minutes in
                            Text("\(minutes) min").tag(minutes)
                        }
                        ForEach(Array(stride(from: 1, to: 5, by: 0.5)), id: \.self) { hours in
                            Text(String(format: "%.1f h", hours)).tag(Int(hours * 60))
                        }
                    }
                    .onChange(of: timerAutomationTimeout) { _, new in
                        viewModel.timerAutomationTimeout = new
                    }
                }
                Section(header: Text("Automations").bold()) {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Launch on login", isOn: $viewModel.launchAtLoginToggle)
                        if viewModel.launchAtLoginStatus == .requiresApproval {
                            Text("Allow BrightIntosh in System Settings to enable launch on login.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let error = viewModel.launchAtLoginError {
                            Text(verbatim: "\(String(localized: "Couldn't update launch on login.")) \(error)")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                        if viewModel.launchAtLoginStatus == .requiresApproval || viewModel.launchAtLoginError != nil {
                            Button("Open Login Items Settings") {
                                SMAppService.openSystemSettingsLoginItems()
                            }
                            .buttonStyle(.link)
                            .controlSize(.small)
                        }
                    }
                    Toggle("Disable when the MacBook lid is closed", isOn: $disableWhenLidClosed)
                        .onChange(of: disableWhenLidClosed) { _, new in
                            BrightIntoshSettings.shared.disableWhenLidClosed = new
                        }
                    Picker(selection: $batteryLevelThreshold, label: Text("Disable when battery level drops under")) {
                        Text("Never").tag(100)
                        ForEach(Array(stride(from: 5, to: 100, by: 5)), id: \.self) {
                            percent in
                            Text("\(percent) %").tag(percent)
                        }
                    }
                    .onChange(of: batteryLevelThreshold) { _, new in
                        BrightIntoshSettings.shared.batteryAutomation = batteryLevelThreshold != 100
                        BrightIntoshSettings.shared.batteryAutomationThreshold = new
                    }
                    Toggle(
                        "Disable when on battery, enable when plugged in",
                        isOn: $viewModel.powerAdapterAutomationToggle)
                }
                Section(header: Text("Shortcuts").bold()) {
                    KeyboardShortcuts.Recorder(
                        "Toggle increased brightness:", name: .toggleBrightIntosh,
                        onChange: { _ in BrightIntoshAppDelegate.updateBrightnessStepShortcuts() })
                    if fineGrainedBrightnessControl {
                        KeyboardShortcuts.Recorder(
                            "Increase brightness:", name: .increaseBrightness,
                            onChange: { _ in BrightIntoshAppDelegate.updateBrightnessStepShortcuts() })
                        KeyboardShortcuts.Recorder(
                            "Decrease brightness:", name: .decreaseBrightness,
                            onChange: { _ in BrightIntoshAppDelegate.updateBrightnessStepShortcuts() })
                    }
                    KeyboardShortcuts.Recorder(
                        "Open settings:", name: .openSettings,
                        onChange: { _ in BrightIntoshAppDelegate.updateBrightnessStepShortcuts() })
                }
                Section(
                    header: Text("General").bold(),
                    footer: HStack {
                        Spacer()
                        Button("Advanced...") {
                            showAdvancedSettingsSheet = true
                        }
                        .sheet(isPresented: $showAdvancedSettingsSheet) {
                            AdvancedSettingsSheet()
                        }
                    },
                    content: {
                        Toggle(
                            "Hide menu bar item",
                            isOn: $hideMenuBarItem)
                        .onChange(of: hideMenuBarItem) { _, new in
                            BrightIntoshSettings.shared.hideMenuBarItem = new
                        }
                        if hideMenuBarItem {
                            Label(
                                "To open the settings window without the menu bar item, search for \"BrightIntosh Settings\" in the the macOS \(Image(systemName: "magnifyingglass")) Spotlight search.",
                                systemImage: "exclamationmark.triangle.fill"
                            ).foregroundColor(Color.yellow)
                        }
                        Toggle(
                            "Show in dock",
                            isOn: $showInDock)
                        .onChange(of: showInDock) { _, new in
                            BrightIntoshSettings.shared.showInDock = new
                        }
                        Toggle(
                            "Show a notice when another brightness app may interfere",
                            isOn: $showIncompatibleAppsNotice
                        )
                        .onChange(of: showIncompatibleAppsNotice) { _, new in
                            BrightIntoshSettings.shared.showIncompatibleAppsNotice = new
                        }
                        Button(action: {
                            showSupportReportSheet = true
                        }) {
                            Text("Generate report…")
                        }
                        Button(action: {
                            showCliPopup = true
                        }) {
                            Text("Install BrightIntosh CLI")
                        }
                    })
#if DEBUG
                Section(header: Text("Dev").bold()) {
                    Button("Reset welcome screen (shown on next launch)") {
                        UserDefaults.standard.removeObject(forKey: "agreementAccepted")
                    }
                    Button("Revoke PROLED risk consent") {
                        BrightIntoshSettings.shared.setBrightintoshActive(
                            false, reason: "PROLED risk consent revoked"
                        )
                        UserDefaults.standard.removeObject(forKey: ProLEDRiskConsent.key)
                    }
                    Button("Show brightness failure prompt") {
                        Task {
                            await presentBrightnessFailurePrompt(reason: "Manually triggered from Debug settings.", ignoringLimits: true)
                        }
                    }
                    Button("Show display preset prompt") {
                        Task {
                            await presentLimitedDisplayPresetPrompt(reason: "Manually triggered from Debug settings.", ignoringLimits: true)
                        }
                    }
                    Button("Trial: start now") {
                        simulateTrial(startedHoursAgo: 0)
                    }
                    Button("Trial: last day") {
                        simulateTrial(startedHoursAgo: 60)
                    }
                    Button("Trial: ended") {
                        simulateTrial(startedHoursAgo: 96)
                    }
                    Button("Trial: use real date") {
                        simulateTrial(startedHoursAgo: nil)
                    }
                    Button("Show trial reminder") {
                        Task {
                            await TrialPromptCoordinator.shared.presentLastDayReminder()
                        }
                    }
                    Button("Simulate 3 good days") {
                        BrightIntoshSettings.defaults.set(3, forKey: ReviewPrompter.activeDaysKey)
                        BrightIntoshSettings.defaults.removeObject(forKey: ReviewPrompter.lastProblemDateKey)
                        BrightIntoshSettings.defaults.removeObject(forKey: ReviewPrompter.promptedVersionKey)
                    }
                    Button("Simulate brightness problem") {
                        ReviewPrompter.recordProblem()
                    }
                    Button("Reset prompt limits") {
                        for key in [
                            "limitedDisplayPresetPromptVersion", "brightnessFailurePromptVersion", "brightnessFailurePromptDate",
                            TrialPromptCoordinator.lastDayReminderShownKey, TrialPromptCoordinator.trialEndedPaywallShownKey,
                            ReviewPrompter.activeDaysKey, ReviewPrompter.lastActiveDayKey,
                            ReviewPrompter.lastProblemDateKey, ReviewPrompter.promptedVersionKey,
                            "trialExpired",
                        ] {
                            BrightIntoshSettings.defaults.removeObject(forKey: key)
                        }
                    }
                }
                .background(.clear)
#endif
            }
        }
        .formStyle(.grouped)
        .frame(
            minWidth: 0,
            maxWidth: .infinity,
            minHeight: 0,
            maxHeight: .infinity,
            alignment: .topLeading
        )
        .sheet(isPresented: $showCliPopup) {
            CliInstallationSheet(isPresented: $showCliPopup)
        }
        .sheet(isPresented: $showSupportReportSheet) {
            SupportReportSheet(isPresented: $showSupportReportSheet)
        }
        .onAppear {
            BrightIntoshSettings.shared.refreshLaunchAtLoginStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            BrightIntoshSettings.shared.refreshLaunchAtLoginStatus()
        }
    }
}

struct Acknowledgments: View {
    var body: some View {
        VStack(alignment: HorizontalAlignment.leading) {
            ScrollView {
                ForEach(acknowledgments) { ack in
                    Text(ack.title).font(.title2)
                    Text(ack.text)
                }
            }
        }.frame(
            minWidth: 0,
            maxWidth: .infinity,
            minHeight: 0,
            maxHeight: .infinity,
            alignment: .topLeading
        ).padding()
    }
}

struct VersionView: View {
    #if STORE
        var title: String = "BrightIntosh SE v\(appVersion)"
        @Environment(\.isUnrestrictedUser) private var isUnrestrictedUser: Bool
    #else
        var title: String = "BrightIntosh v\(appVersion)"
        private let isUnrestrictedUser: Bool = true
    #endif

    @State var clicks = 0

    @State var ignoreAppTransaction = BrightIntoshSettings.shared.ignoreAppTransaction

    var body: some View {
        VStack {
            Label(
                isUnrestrictedUser
                    ? title
                    : "\(title) - \(String(localized: "Free Trial"))",
                image: "LogoBordered"
            )
                .imageScale(.small)
                .onTapGesture {
                    clicks += 1
                }
            HStack {
                Button(
                    action: {
                        NSWorkspace.shared.open(BrightIntoshUrls.help)
                    },
                    label: {
                        Image(systemName: "questionmark.circle")
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 16, height: 16)
                            .padding(4.0)
                    }
                )
                .help("Help")
                Button(action: {
                    NSWorkspace.shared.open(BrightIntoshUrls.twitter)
                }) {
                    Image("X")
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 16, height: 16)
                        .padding(4.0)
                }
                .help("X / Twitter")
            }
        }
        #if STORE
            if clicks >= 5 {
                VStack {
                    Text("Test Settings").font(.title2)
                    Toggle(isOn: $ignoreAppTransaction) {
                        Text("Test: Ignore App Transaction")
                    }
                    .onChange(of: ignoreAppTransaction) {
                        BrightIntoshSettings.shared.ignoreAppTransaction = ignoreAppTransaction
                        Task {
                            _ = try? await EntitlementHandler.shared.isUnrestrictedUser()
                        }
                    }
                    Button("Hide") {
                        clicks = 0
                    }
                }
            }
        #endif
    }
}

enum SettingsTab: Hashable {
    case store, general, acknowledgments
}

struct SettingsTabs: View {
    @Environment(\.isUnrestrictedUser) private var isUnrestrictedUser: Bool
    @State private var selection: SettingsTab?

    var body: some View {
        TabView(selection: $selection) {
            #if STORE
                if !isUnrestrictedUser {
                    BrightIntoshStoreView(showTrialExpiredWarning: true).tabItem {
                        Text("Store")
                    }
                    .tag(SettingsTab?.some(.store))
                }
            #endif
            BasicSettings().tabItem {
                Text("General")
            }
            .tag(SettingsTab?.some(.general))
            Acknowledgments().tabItem {
                Text("Acknowledgments")
            }
            .tag(SettingsTab?.some(.acknowledgments))
        }
        .onAppear {
            if selection == nil {
                selection = defaultTab
            }
        }
        .onChange(of: isUnrestrictedUser) {
            if isUnrestrictedUser && selection == .store {
                selection = .general
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .brightIntoshShowPaywall)) { _ in
            if hasStoreTab {
                selection = .store
            }
        }
    }

    private var hasStoreTab: Bool {
        #if STORE
            return !isUnrestrictedUser
        #else
            return false
        #endif
    }

    private var defaultTab: SettingsTab {
        hasStoreTab ? .store : .general
    }
}

struct SettingsView: View {
    var body: some View {
        VStack {
            if #unavailable(macOS 15) {
                Text("Settings").font(.largeTitle)
            }
            SettingsTabs()
            VersionView()
        }
        .padding()
        .userStatusTask()
    }
}

struct SettingsView_Previews: PreviewProvider {
    static var previews: some View {
        SettingsView()
            .frame(width: 650, height: 590)
    }
}

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    init() {

        let settingsWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 650, height: 590),
            styleMask: [.titled, .closable, .unifiedTitleAndToolbar],
            backing: .buffered,
            defer: false
        )
        settingsWindow.title = String(localized: "BrightIntosh Settings")

        let contentView = SettingsView().frame(width: 650, height: 590)

        settingsWindow.contentView = NSHostingView(rootView: contentView)
        settingsWindow.center()

        super.init(window: settingsWindow)
        settingsWindow.delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func showWindow(_ sender: Any?) {
        window?.level = .floating
        super.showWindow(sender)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.stopModal()
    }
}

#if DEBUG
/// Moves the trial start (nil restores the real purchase date) and re-runs the access check.
@MainActor
private func simulateTrial(startedHoursAgo hours: Double?) {
    let defaults = BrightIntoshSettings.defaults
    if let hours {
        defaults.set(Date.now.addingTimeInterval(-hours * 60 * 60), forKey: TrialData.debugTrialStartKey)
    } else {
        defaults.removeObject(forKey: TrialData.debugTrialStartKey)
    }
    for key in ["trialExpired", TrialPromptCoordinator.lastDayReminderShownKey, TrialPromptCoordinator.trialEndedPaywallShownKey] {
        defaults.removeObject(forKey: key)
    }
    Task {
        try? await ValidationCoordinator.shared.validateAccess()
    }
}
#endif
