//
//  Trial.swift
//  BrightIntosh
//
//  Created by Niklas Rousset on 06.09.24.
//

import Foundation
import StoreKit

enum TrialError: Error {
    case error
    case noActualTimeError
}

extension Date {
    static func getActualTime() async -> Date {
#if STORE
        do {
            let (data, _) = try await URLSession.shared.data(from: BrightIntoshUrls.time)
            if let timestampString = String(data: data, encoding: .utf8),
                let timestamp = TimeInterval(timestampString) {
                let date = Date(timeIntervalSince1970: timestamp)
                print("Received date \(date)")
                return date
            } else {
                throw TrialError.noActualTimeError
            }
        } catch {
            return Date.now
        }
#else
        return Date.now
#endif
    }
}

public struct TrialData: Sendable {
    let purchaseDate: Date
    let currentDate: Date
    
    func getRemainingDays() -> Int {
        if let expirationDate = getExpirationDate(), currentDate < expirationDate {
            let days = Calendar.current.dateComponents([.day], from: currentDate, to: expirationDate).day ?? 0
            let boundary = Calendar.current.date(byAdding: .day, value: days, to: currentDate) ?? currentDate
            return max(1, days + (boundary < expirationDate ? 1 : 0))
        }
        return 0
    }
    
    private func getExpirationDate() -> Date? {
        return Calendar.current.date(byAdding: .day, value: 3, to: purchaseDate)
    }
    
    func stillEntitled() -> Bool {
        if let expirationDate = getExpirationDate() {
            return currentDate < expirationDate
        }
        return false
    }
    
#if DEBUG
    /// Debug-only trial start date that replaces the app transaction's purchase date.
    static let debugTrialStartKey = "debugTrialStart"
#endif
    
    static func getTrialData() async throws -> TrialData {
#if DEBUG
        if let debugStart = UserDefaults(suiteName: defaultsSuiteName)?.object(forKey: debugTrialStartKey) as? Date {
            return TrialData(purchaseDate: debugStart, currentDate: Date.now)
        }
#endif
        do {
            let shared = try await AppTransaction.shared
            if case .verified(let appTransaction) = shared {
                let originalDate = appTransaction.originalPurchaseDate
                let currentDate = await Date.getActualTime()
                return TrialData(purchaseDate: originalDate, currentDate: currentDate)
            }
        } catch {
            throw TrialError.error
        }
        throw TrialError.error
    }
}

@MainActor
public class TrialHandler: ObservableObject {
    public static let shared = TrialHandler()
    
    @Published var status: AuthorizationStatus = .pending
    /// Whole days left in the trial (rounded up), or nil when no trial is running.
    /// Updated before `status`, so subscribers to `$status` can read it.
    private(set) var remainingDays: Int?
    /// True once the trial is known to have run out (not when the trial data couldn't be loaded).
    private(set) var trialEnded = false
    
    private func loadTrialStatus() async -> AuthorizationStatus {
        guard !BrightIntoshSettings.getUserDefault(key: "trialExpired", defaultValue: false) else {
            remainingDays = nil
            trialEnded = true
            return .unauthorized
        }
        do {
            let trialData = try await TrialData.getTrialData()
            let stillEntitledToTrial = trialData.stillEntitled()
            if !stillEntitledToTrial {
                BrightIntoshSettings.defaults.set(true, forKey: "trialExpired")
            }
            remainingDays = stillEntitledToTrial ? trialData.getRemainingDays() : nil
            trialEnded = !stillEntitledToTrial
            return stillEntitledToTrial ? .authorized : .unauthorized
        } catch {
            remainingDays = nil
            return .unauthorized
        }
    }
    
    func updateTrialState() async -> AuthorizationStatus {
        status = await loadTrialStatus()
        return status
    }
}

extension Notification.Name {
    /// Asks the app to bring up the store (the settings window opens on the Store tab for trial users).
    static let brightIntoshShowPaywall = Notification.Name("de.brightintosh.showPaywall")
}

/// One-time trial prompts: a reminder when less than a day of the trial is left,
/// and the paywall once the trial has run out.
@MainActor
final class TrialPromptCoordinator {
    static let shared = TrialPromptCoordinator()
    
    static let lastDayReminderShownKey = "trialLastDayReminderShown"
    static let trialEndedPaywallShownKey = "trialEndedPaywallShown"
    private var isPresentingReminder = false
    
    func evaluate(purchaseStatus: AuthorizationStatus, trialStatus: AuthorizationStatus) {
#if STORE
        // Only act once we know the user hasn't bought the app.
        guard purchaseStatus == .unauthorized else { return }
        let defaults = BrightIntoshSettings.defaults
        
        if trialStatus == .unauthorized, TrialHandler.shared.trialEnded {
            guard !defaults.bool(forKey: Self.trialEndedPaywallShownKey) else { return }
            defaults.set(true, forKey: Self.trialEndedPaywallShownKey)
            NotificationCenter.default.post(name: .brightIntoshShowPaywall, object: nil)
            return
        }
        
        if trialStatus == .authorized,
           TrialHandler.shared.remainingDays == 1,
           !defaults.bool(forKey: Self.lastDayReminderShownKey) {
            defaults.set(true, forKey: Self.lastDayReminderShownKey)
            Task { await presentLastDayReminder() }
        }
#endif
    }
    
    func presentLastDayReminder() async {
        guard !isPresentingReminder else { return }
        isPresentingReminder = true
        defer { isPresentingReminder = false }
        if await presentTrialLastDayReminder() {
            NotificationCenter.default.post(name: .brightIntoshShowPaywall, object: nil)
        }
    }
}

/// Asks paying users for an App Store rating, but only once BrightIntosh has worked without
/// problems for a while: a few days of use since the last problem and a quiet week before asking.
@MainActor
enum ReviewPrompter {
    static let activeDaysKey = "reviewActiveDayCount"
    static let lastActiveDayKey = "reviewLastActiveDay"
    static let lastProblemDateKey = "reviewLastProblemDate"
    static let promptedVersionKey = "reviewPromptedVersion"
    private static let requiredActiveDays = 3
    private static let requiredDaysWithoutProblems = 7
    
    /// Counts each calendar day on which increased brightness was on.
    static func recordUsage() {
#if STORE
        let defaults = BrightIntoshSettings.defaults
        let today = Calendar.current.startOfDay(for: Date.now)
        if let lastDay = defaults.object(forKey: lastActiveDayKey) as? Date, lastDay >= today {
            return
        }
        defaults.set(today, forKey: lastActiveDayKey)
        defaults.set(defaults.integer(forKey: activeDaysKey) + 1, forKey: activeDaysKey)
#endif
    }
    
    /// Call when the user ran into a problem (brightness failures, HDR cooldowns, incompatible apps,
    /// a limiting display preset). Restarts the count of good days before a review may be requested.
    static func recordProblem() {
#if STORE
        let defaults = BrightIntoshSettings.defaults
        defaults.set(Date.now, forKey: lastProblemDateKey)
        // Keep the last active day, so the day of the problem doesn't count as a good one.
        defaults.set(0, forKey: activeDaysKey)
#endif
    }
    
    private static func hadRecentProblem(since date: Date) -> Bool {
        guard let lastProblem = BrightIntoshSettings.defaults.object(forKey: lastProblemDateKey) as? Date else {
            return false
        }
        return lastProblem > date
    }
    
    /// Call right after the user turned increased brightness on. Asks at most once per app version;
    /// macOS also caps how often the dialog actually appears.
    static func requestReviewIfAppropriate() {
#if STORE
        let defaults = BrightIntoshSettings.defaults
        let quietPeriodStart = Date.now.addingTimeInterval(-Double(requiredDaysWithoutProblems) * 24 * 60 * 60)
        guard Authorizer.shared.status == .authorizedUnlimited,
              defaults.integer(forKey: activeDaysKey) >= requiredActiveDays,
              !hadRecentProblem(since: quietPeriodStart),
              defaults.string(forKey: promptedVersionKey) != appVersion else { return }
        let requestDate = Date.now
        Task { @MainActor in
            // Let the brightness change settle, and only ask if it actually worked.
            try? await Task.sleep(for: .seconds(3))
            guard BrightIntoshSettings.shared.brightintoshActive,
                  !hadRecentProblem(since: requestDate),
                  defaults.string(forKey: promptedVersionKey) != appVersion else { return }
            defaults.set(appVersion, forKey: promptedVersionKey)
            SKStoreReviewController.requestReview()
        }
#endif
    }
}
