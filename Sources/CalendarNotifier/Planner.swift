import Foundation

/// One notification to schedule: an event's popup reminder, at the moment Google would show it.
struct PlannedAlert: Equatable {
    let identifier: String
    let fireDate: Date
    let title: String
    let body: String
    let link: String?
    let calendarID: String
}

/// Turns Google events into notifications. Pure logic, no network and no macOS APIs, so it's tested on its own.
enum Planner {
    /// Google allows reminders up to 4 weeks before an event.
    static let horizon: TimeInterval = 28 * 24 * 3600
    static let alertPrefix = "alert|"

    static func alerts(
        events: [GoogleEvent],
        calendarDefaults: [GoogleReminder],
        account: String,
        calendarID: String,
        now: Date,
        timeZone: TimeZone,
        locale: Locale = .current,
        allDayReminders: [String: [Int]] = [:]
    ) -> [PlannedAlert] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = locale

        var result: [PlannedAlert] = []
        for event in events {
            if event.status == "cancelled" || event.eventType == "workingLocation" { continue }
            if event.attendees?.contains(where: {
                $0.isSelf == true && $0.responseStatus == "declined"
            }) == true {
                continue
            }
            guard let (start, allDay) = startDate(of: event, calendar: calendar) else { continue }

            let extra = allDay ? (allDayReminders[event.id] ?? []) : []
            for minutes in reminderMinutes(
                for: event, allDay: allDay, calendarDefaults: calendarDefaults, extra: extra)
            {
                let fire = start.addingTimeInterval(-Double(minutes) * 60)
                guard fire > now, fire <= now.addingTimeInterval(horizon) else { continue }
                let title = (event.summary ?? "").isEmpty ? "(No title)" : event.summary!
                result.append(
                    PlannedAlert(
                        identifier:
                            "\(alertPrefix)\(account)|\(calendarID)|\(event.id)|\(Int(fire.timeIntervalSince1970))",
                        fireDate: fire,
                        title: title,
                        body: describe(
                            start: start, allDay: allDay, fire: fire, calendar: calendar),
                        link: event.htmlLink,
                        calendarID: calendarID
                    ))
            }
        }
        return result.sorted { $0.fireDate < $1.fireDate }
    }

    /// Popup reminders only: email reminders are Google's job.
    /// Google's API gives a calendar's default reminders for timed events only, not its all-day default,
    /// and leaves out an all-day event's "on the day" reminders. `extra` brings those in from CalDAV.
    /// Negative values: on an all-day event they're "on the day at 8 AM" (-480), so they count.
    /// On a timed event they're leftovers from Apple Calendar snoozes, after the event started, and are skipped.
    static func reminderMinutes(
        for event: GoogleEvent, allDay: Bool, calendarDefaults: [GoogleReminder], extra: [Int] = []
    ) -> [Int] {
        let source: [GoogleReminder]
        if event.reminders == nil || event.reminders?.useDefault == true {
            source = allDay ? [] : calendarDefaults
        } else {
            source = event.reminders?.overrides ?? []
        }
        let minutes =
            source
            .filter { ($0.method ?? "popup") == "popup" }
            .map(\.minutes) + extra
        return Array(Set(minutes.filter { $0 >= 0 || (allDay && $0 > -1440) })).sorted()
    }

    /// All-day events start at midnight where the Mac is, like they do in Google Calendar.
    static func startDate(of event: GoogleEvent, calendar: Calendar) -> (Date, Bool)? {
        if let value = event.start?.dateTime, let date = parseDateTime(value) {
            return (date, false)
        }
        if let value = event.start?.date {
            let parts = value.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3,
                let date = calendar.date(
                    from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
            else { return nil }
            return (date, true)
        }
        return nil
    }

    static func parseDateTime(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value)
    }

    /// The notification text, relative to when it shows up: "Tomorrow, all day", "In 10 minutes, at 9:00 AM".
    static func describe(start: Date, allDay: Bool, fire: Date, calendar: Calendar) -> String {
        let dayGap =
            calendar.dateComponents(
                [.day], from: calendar.startOfDay(for: fire), to: calendar.startOfDay(for: start)
            ).day ?? 0
        let day: String
        switch dayGap {
        case 0: day = "Today"
        case 1: day = "Tomorrow"
        default: day = format(start, template: "EEEEMMMMd", calendar: calendar)
        }
        if allDay { return "\(day), all day" }

        let time = format(start, template: "jmm", calendar: calendar)
        let minutes = Int((start.timeIntervalSince(fire) / 60).rounded())
        if minutes == 0 { return "Starts now, at \(time)" }
        if dayGap == 0 && minutes < 60 {
            return "In \(minutes) minute\(minutes == 1 ? "" : "s"), at \(time)"
        }
        return "\(day) at \(time)"
    }

    static func format(_ date: Date, template: String, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = calendar.locale
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }
}
