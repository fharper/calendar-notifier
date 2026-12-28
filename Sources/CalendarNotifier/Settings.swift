import Foundation
import os

/// A signed-in Google account, its calendars, and which of them get notifications.
struct AccountRecord: Codable, Equatable {
    let email: String
    var calendars: [GoogleCalendar]
    var selected: [String]
}

/// Accounts and calendar choices, kept in the app's defaults. Tokens live in the Keychain, not here.
enum Settings {
    private static let accountsKey = "accounts"
    private static let launchedKey = "launchedBefore"
    private static let defaultSoundKey = "defaultSound"
    private static let calendarSoundsKey = "calendarSounds"

    /// The sound of every calendar without its own, as a SoundChoice id. macOS's default until one is picked.
    static var defaultSound: String {
        get { UserDefaults.standard.string(forKey: defaultSoundKey) ?? SoundChoice.macOSDefault.id }
        set { UserDefaults.standard.set(newValue, forKey: defaultSoundKey) }
    }

    /// Calendars with their own sound, keyed by Sounds.key(account:calendarID:).
    static var calendarSounds: [String: String] {
        get {
            UserDefaults.standard.dictionary(forKey: calendarSoundsKey) as? [String: String] ?? [:]
        }
        set { UserDefaults.standard.set(newValue, forKey: calendarSoundsKey) }
    }

    static var accounts: [AccountRecord] {
        get {
            guard let data = UserDefaults.standard.data(forKey: accountsKey),
                let decoded = try? JSONDecoder().decode([AccountRecord].self, from: data)
            else { return [] }
            return decoded
        }
        set {
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: accountsKey)
        }
    }

    /// True only the very first time the app runs.
    static func isFirstLaunch() -> Bool {
        let first = !UserDefaults.standard.bool(forKey: launchedKey)
        UserDefaults.standard.set(true, forKey: launchedKey)
        return first
    }
}

enum Log {
    private static let logger = Logger(subsystem: "dev.fred.calendar-notifier", category: "app")
    static func info(_ message: String) { logger.info("\(message, privacy: .public)") }
    static func error(_ message: String) { logger.error("\(message, privacy: .public)") }

    /// Why something failed, in the app's own words. Google's text and network errors can hold
    /// an email address (a main calendar's ID is its account's email), so they stay out of the log.
    static func reason(_ error: Error) -> String {
        switch error {
        case AppError.http(let code, _): return "Google answered \(code)"
        case let error as AppError: return error.description
        case let error as URLError: return error.localizedDescription
        default: return String(describing: type(of: error))
        }
    }
}
