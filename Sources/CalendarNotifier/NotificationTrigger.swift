import Foundation
import UserNotifications

enum NotificationTrigger {
    /// Fires at this exact moment. The time zone is part of the date, so the trigger stays right
    /// across sleep, and the next sync moves it if the Mac changes time zone.
    static func at(_ date: Date, timeZone: TimeZone = .current) -> UNCalendarNotificationTrigger {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: date)
        components.calendar = calendar
        components.timeZone = timeZone
        return UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
    }
}
