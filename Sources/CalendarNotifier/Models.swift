import Foundation

// The parts of Google Calendar API responses the app uses.
// https://developers.google.com/workspace/calendar/api/v3/reference/events

struct GoogleReminder: Codable, Equatable {
    let method: String?
    let minutes: Int
}

struct GoogleCalendar: Codable, Equatable {
    let id: String
    let summary: String?
    let summaryOverride: String?
    let primary: Bool?
    let defaultReminders: [GoogleReminder]?

    var name: String { summaryOverride ?? summary ?? id }
}

struct GoogleEventTime: Codable, Equatable {
    let date: String?
    let dateTime: String?
}

struct GoogleAttendee: Codable, Equatable {
    let isSelf: Bool?
    let responseStatus: String?

    enum CodingKeys: String, CodingKey {
        case isSelf = "self"
        case responseStatus
    }
}

struct GoogleEvent: Codable, Equatable {
    struct Reminders: Codable, Equatable {
        let useDefault: Bool?
        let overrides: [GoogleReminder]?
    }

    let id: String
    let status: String?
    let summary: String?
    let htmlLink: String?
    let eventType: String?
    let start: GoogleEventTime?
    let reminders: Reminders?
    let attendees: [GoogleAttendee]?
    /// The event's ID in CalDAV, the same for every occurrence of a repeating event.
    var iCalUID: String? = nil
    /// For one occurrence of a repeating event, the date it was first planned on.
    var originalStartTime: GoogleEventTime? = nil
}

struct EventsPage: Codable {
    let items: [GoogleEvent]?
    let nextPageToken: String?
    let defaultReminders: [GoogleReminder]?
}

struct CalendarListPage: Codable {
    let items: [GoogleCalendar]?
    let nextPageToken: String?
}

enum AppError: Error, CustomStringConvertible {
    case signedOut
    case auth(String)
    case http(Int, String)

    var description: String {
        switch self {
        case .signedOut: return "Signed out of Google, sign in again"
        case .auth(let message): return message
        case .http(let code, let message): return "Google answered \(code): \(message)"
        }
    }
}
