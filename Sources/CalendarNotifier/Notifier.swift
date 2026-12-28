import AppKit
import UserNotifications

/// Schedules the planned notifications with macOS and handles snooze and clicks.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let categoryID = "event"
    static let snoozePrefix = "snooze|"
    static let statusID = "status|sync"
    /// macOS keeps at most 64 pending notifications per app. Leave room for snoozes.
    static let maxPending = 60
    static let snoozeMinutes = [5, 10, 15]

    private let center = UNUserNotificationCenter.current()

    func setUp() {
        center.delegate = self
        let actions = Self.snoozeMinutes.map {
            UNNotificationAction(identifier: "snooze-\($0)", title: "Snooze \($0) min", options: [])
        }
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.categoryID, actions: actions, intentIdentifiers: [], options: [])
        ])
        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            Log.info(
                "Notification permission: \(granted ? "allowed" : "not allowed") \(error.map { "\($0)" } ?? "")"
            )
        }
    }

    /// Makes macOS's pending list match `alerts`: adds new ones, drops ones no longer wanted.
    /// Alerts of accounts in `keeping` are left alone, so a failed sync doesn't wipe that account's notifications.
    func schedule(_ alerts: [PlannedAlert], keeping: Set<String>) async {
        let pending = await center.pendingNotificationRequests()
        let snoozed = pending.filter { $0.identifier.hasPrefix(Self.snoozePrefix) }.count
        let existing = pending.filter { $0.identifier.hasPrefix(Planner.alertPrefix) }
        let kept = existing.filter { keeping.contains(Self.account(of: $0.identifier)) }
        let budget = max(0, Self.maxPending - snoozed - kept.count)
        let wanted = Array(alerts.sorted { $0.fireDate < $1.fireDate }.prefix(budget))
        let wantedIDs = Set(wanted.map(\.identifier))

        let stale =
            existing
            .filter {
                !keeping.contains(Self.account(of: $0.identifier))
                    && !wantedIDs.contains($0.identifier)
            }
            .map(\.identifier)
        if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }

        let existingByID = Dictionary(
            existing.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })
        var added = 0
        for alert in wanted {
            let content = content(for: alert)
            if let old = existingByID[alert.identifier],
                old.content.title == alert.title, old.content.body == alert.body,
                old.content.userInfo["sound"] as? String == content.userInfo["sound"] as? String
            {
                continue
            }
            let request = UNNotificationRequest(
                identifier: alert.identifier, content: content,
                trigger: NotificationTrigger.at(alert.fireDate))
            do {
                try await center.add(request)
                added += 1
            } catch {
                Log.error("Couldn't schedule a notification: \(error)")
            }
        }
        Log.info(
            "Scheduled: \(wanted.count) wanted, \(added) added, \(stale.count) removed, \(kept.count) kept, \(snoozed) snoozed"
        )
    }

    /// Alerts the app has handed to macOS, soonest first.
    func pendingAlerts() async -> [(date: Date, title: String)] {
        await center.pendingNotificationRequests()
            .filter {
                $0.identifier.hasPrefix(Planner.alertPrefix)
                    || $0.identifier.hasPrefix(Self.snoozePrefix)
            }
            .compactMap { request in
                let trigger = request.trigger
                let date =
                    (trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
                    ?? (trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
                return date.map { ($0, request.content.title) }
            }
            .sorted { $0.date < $1.date }
    }

    /// Gives the pending notifications the sounds now chosen in Settings, without waiting for a sync.
    /// A request added with the identifier of a pending one replaces it, at the same time.
    func refreshSounds() async {
        var changed = 0
        for request in await center.pendingNotificationRequests()
        where request.identifier.hasPrefix(Planner.alertPrefix) {
            let choice = Sounds.effective(
                account: Self.account(of: request.identifier),
                calendarID: request.content.threadIdentifier)
            guard request.content.userInfo["sound"] as? String != choice.id,
                let content = request.content.mutableCopy() as? UNMutableNotificationContent
            else { continue }
            content.sound = Sounds.notificationSound(choice)
            content.userInfo["sound"] = choice.id
            do {
                try await center.add(
                    UNNotificationRequest(
                        identifier: request.identifier, content: content, trigger: request.trigger))
                changed += 1
            } catch {
                Log.error("Couldn't change a notification's sound: \(error)")
            }
        }
        Log.info("Sounds: \(changed) pending notification(s) changed")
    }

    func removeAlerts(ofAccount account: String) {
        center.getPendingNotificationRequests { [center] requests in
            let ids = requests.map(\.identifier).filter { Self.account(of: $0) == account }
            center.removePendingNotificationRequests(withIdentifiers: ids)
        }
    }

    func postStatus(_ message: String) {
        let content = UNMutableNotificationContent()
        content.title = "Calendar Notifier"
        content.body = message
        content.sound = .default
        center.add(UNNotificationRequest(identifier: Self.statusID, content: content, trigger: nil))
    }

    func clearStatus() {
        center.removeDeliveredNotifications(withIdentifiers: [Self.statusID])
    }

    static func account(of identifier: String) -> String {
        let parts = identifier.split(separator: "|", omittingEmptySubsequences: false)
        return parts.count > 1 && identifier.hasPrefix(Planner.alertPrefix) ? String(parts[1]) : ""
    }

    private func content(for alert: PlannedAlert) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        let sound = Sounds.effective(
            account: Self.account(of: alert.identifier), calendarID: alert.calendarID)
        content.sound = Sounds.notificationSound(sound)
        content.categoryIdentifier = Self.categoryID
        content.threadIdentifier = alert.calendarID
        content.userInfo = ["sound": sound.id]
        if let link = alert.link { content.userInfo["link"] = link }
        return content
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler:
            @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let content = response.notification.request.content
        if response.actionIdentifier.hasPrefix("snooze-"),
            let minutes = Int(response.actionIdentifier.dropFirst("snooze-".count)),
            let copy = content.mutableCopy() as? UNMutableNotificationContent
        {
            // A snooze only ever lives on this Mac. Nothing is sent to Google.
            let trigger = UNTimeIntervalNotificationTrigger(
                timeInterval: TimeInterval(minutes * 60), repeats: false)
            center.add(
                UNNotificationRequest(
                    identifier: Self.snoozePrefix + UUID().uuidString, content: copy,
                    trigger: trigger))
            Log.info("Snoozed for \(minutes) min")
        } else if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
            let link = content.userInfo["link"] as? String, let url = URL(string: link)
        {
            DispatchQueue.main.async { NSWorkspace.shared.open(url) }
        }
        completionHandler()
    }
}
