import AppKit
import ServiceManagement

/// Menubar app: syncs the chosen Google calendars every 5 minutes and keeps macOS notifications in step.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static let syncInterval: TimeInterval = 300
    /// How long syncing can keep failing before the app says so with a notification.
    static let failureGrace: TimeInterval = 3600

    private let notifier = Notifier()
    private let settingsWindow = SettingsWindow()
    private var statusItem: NSStatusItem!
    private var timer: Timer?
    private var syncing = false
    private var syncAgain = false
    private var signingIn = false
    private var accessTokens: [String: (token: String, expiry: Date)] = [:]
    private var lastSuccess: Date?
    private var failingSince: Date?
    private var lastError: String?
    private var alerted = false
    private var upcoming: [(date: Date, title: String)] = []

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Set before launch finishes, so a click on a notification that launched the app still arrives.
        notifier.setUp()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(
            systemSymbolName: "bell", accessibilityDescription: "Calendar Notifier")
        statusItem.button?.image?.isTemplate = true
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        let firstLaunch = Settings.isFirstLaunch()
        if firstLaunch && SMAppService.mainApp.status != .enabled {
            try? SMAppService.mainApp.register()
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(syncNow), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(syncNow), name: .NSSystemTimeZoneDidChange, object: nil)
        timer = Timer.scheduledTimer(withTimeInterval: Self.syncInterval, repeats: true) {
            [weak self] _ in
            Task { @MainActor in self?.syncNow() }
        }
        settingsWindow.model.onChange = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                await self.notifier.refreshSounds()
                self.upcoming = await self.notifier.pendingAlerts()
            }
        }

        syncNow()
    }

    // MARK: - Sync

    @objc func syncNow() {
        guard !syncing else {
            syncAgain = true
            return
        }
        syncing = true
        Task { @MainActor in
            await runSync()
            syncing = false
            if syncAgain {
                syncAgain = false
                syncNow()
            }
        }
    }

    private func runSync() async {
        let accounts = Settings.accounts
        guard !accounts.isEmpty else {
            await notifier.schedule([], keeping: [])
            upcoming = await notifier.pendingAlerts()
            // No account left: an old sync problem no longer applies.
            lastError = nil
            failingSince = nil
            lastSuccess = nil
            if alerted {
                alerted = false
                notifier.clearStatus()
            }
            return
        }

        var alerts: [PlannedAlert] = []
        var failed: Set<String> = []
        var problems: [String] = []
        var signedOut: [String] = []
        var refreshed: [String: [GoogleCalendar]] = [:]

        for account in accounts {
            do {
                let api = GoogleAPI(accessToken: try await accessToken(for: account.email))
                let calendars = try await api.calendars()
                refreshed[account.email] = calendars
                let now = Date()
                for calendar in calendars where account.selected.contains(calendar.id) {
                    let result = try await api.events(
                        calendarID: calendar.id, from: now,
                        to: now.addingTimeInterval(Planner.horizon + 86_400))
                    // The Calendar API leaves out "on the day" reminders of all-day events; CalDAV has them.
                    // If CalDAV fails, the Calendar API's reminders are still scheduled.
                    var allDayReminders: [String: [Int]] = [:]
                    let allDayCount = result.events.filter { $0.start?.date != nil }.count
                    if allDayCount > 0 {
                        do {
                            let objects = try await CalDAV(accessToken: api.accessToken)
                                .calendarObjects(
                                    calendarID: calendar.id,
                                    from: now.addingTimeInterval(-2 * 86_400),
                                    to: now.addingTimeInterval(Planner.horizon + 2 * 86_400))
                            let icalEvents = objects.flatMap(ICal.events(in:))
                            allDayReminders = ICal.allDayReminders(
                                events: result.events, icalEvents: icalEvents)
                            let skipped = icalEvents.reduce(0) { $0 + $1.skippedAlarms }
                            Log.info(
                                "CalDAV: \(allDayReminders.count) of \(allDayCount) all-day events found, \(skipped) alarm(s) at a fixed time skipped"
                            )
                        } catch {
                            Log.error("CalDAV failed for a calendar: \(Log.reason(error))")
                            problems.append(
                                "\(account.email), \(calendar.name): all-day reminders: \(error)")
                        }
                    }
                    alerts += Planner.alerts(
                        events: result.events,
                        calendarDefaults: result.defaults.isEmpty
                            ? (calendar.defaultReminders ?? []) : result.defaults,
                        account: account.email, calendarID: calendar.id,
                        now: Date(), timeZone: .current, allDayReminders: allDayReminders)
                }
            } catch AppError.signedOut {
                Log.error("Sync failed for an account: signed out")
                failed.insert(account.email)
                signedOut.append(account.email)
                accessTokens[account.email] = nil
            } catch {
                Log.error("Sync failed for an account: \(Log.reason(error))")
                failed.insert(account.email)
                problems.append("\(account.email): \(error)")
            }
        }

        // Write back only the refreshed calendar lists, so a choice made during the sync isn't lost.
        var stored = Settings.accounts
        for index in stored.indices {
            if let calendars = refreshed[stored[index].email] {
                stored[index].calendars = calendars
            }
        }
        Settings.accounts = stored

        await notifier.schedule(alerts, keeping: failed)
        upcoming = await notifier.pendingAlerts()

        if !signedOut.isEmpty {
            recordFailure(
                "Signed out: \(signedOut.joined(separator: ", ")). Click the bell, then Add Google Account.",
                urgent: true)
        } else if !problems.isEmpty {
            recordFailure(problems.joined(separator: "\n"), urgent: false)
        } else {
            lastSuccess = Date()
            lastError = nil
            failingSince = nil
            if alerted {
                alerted = false
                notifier.clearStatus()
                notifier.postStatus("Syncing with Google works again.")
            }
        }
        Log.info("Sync done: \(alerts.count) alerts planned")
    }

    private func accessToken(for email: String) async throws -> String {
        if let cached = accessTokens[email], cached.expiry > Date().addingTimeInterval(60) {
            return cached.token
        }
        guard let refreshToken = TokenStore.load(for: email) else { throw AppError.signedOut }
        let fresh = try await GoogleAuth.refresh(refreshToken: refreshToken)
        accessTokens[email] = (
            fresh.token, Date().addingTimeInterval(TimeInterval(fresh.expiresIn))
        )
        return fresh.token
    }

    /// Notifications already scheduled keep firing. This only tells Fred that new changes aren't coming in.
    private func recordFailure(_ message: String, urgent: Bool) {
        lastError = message
        let since = failingSince ?? Date()
        failingSince = since
        guard !alerted, urgent || Date().timeIntervalSince(since) >= Self.failureGrace else {
            return
        }
        alerted = true
        let time = DateFormatter.localizedString(from: since, dateStyle: .none, timeStyle: .short)
        notifier.postStatus(
            urgent
                ? message
                : "Can't sync with Google since \(time). Notifications already scheduled still show up. \(message)"
        )
    }

    // MARK: - Accounts and calendars

    @objc func addAccount() {
        guard !signingIn else { return }
        signingIn = true
        Task { @MainActor in
            defer { signingIn = false }
            do {
                let result = try await GoogleAuth.signIn()
                guard TokenStore.save(result.refreshToken, for: result.email) else {
                    throw AppError.auth("Couldn't save the sign-in in the Keychain")
                }
                accessTokens[result.email] = (
                    result.accessToken, Date().addingTimeInterval(TimeInterval(result.expiresIn))
                )
                var accounts = Settings.accounts
                if !accounts.contains(where: { $0.email == result.email }) {
                    let calendars = try await GoogleAPI(accessToken: result.accessToken).calendars()
                    // Start with the account's main calendar on; the others are one click away in the menu.
                    let primary = calendars.filter { $0.primary == true }.map(\.id)
                    accounts.append(
                        AccountRecord(email: result.email, calendars: calendars, selected: primary))
                    Settings.accounts = accounts
                }
                Log.info("Signed in to a Google account")
                syncNow()
            } catch {
                Log.error("Sign-in failed: \(Log.reason(error))")
                showMessage("Couldn't add the Google account", "\(error)")
            }
        }
    }

    @objc func toggleCalendar(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2 else { return }
        var accounts = Settings.accounts
        guard let index = accounts.firstIndex(where: { $0.email == pair[0] }) else { return }
        if let at = accounts[index].selected.firstIndex(of: pair[1]) {
            accounts[index].selected.remove(at: at)
        } else {
            accounts[index].selected.append(pair[1])
        }
        Settings.accounts = accounts
        syncNow()
    }

    @objc func removeAccount(_ sender: NSMenuItem) {
        guard let email = sender.representedObject as? String else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Remove \(email)?"
        alert.informativeText =
            "Its notifications stop and its sign-in is deleted from this Mac. Nothing changes on Google."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Settings.accounts = Settings.accounts.filter { $0.email != email }
        TokenStore.delete(for: email)
        accessTokens[email] = nil
        notifier.removeAlerts(ofAccount: email)
        syncNow()
    }

    @objc func toggleLoginItem() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            showMessage("Couldn't change Open at Login", "\(error)")
        }
    }

    @objc func showProblem() { showMessage("Sync problem", lastError ?? "") }

    @objc func openSettings() { settingsWindow.show() }

    private func showMessage(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let status: String
        if lastError != nil {
            let since = failingSince.map {
                DateFormatter.localizedString(from: $0, dateStyle: .none, timeStyle: .short)
            }
            status = since.map { "Sync problem since \($0)" } ?? "Sync problem"
        } else if let lastSuccess {
            status =
                "Synced at "
                + DateFormatter.localizedString(
                    from: lastSuccess, dateStyle: .none, timeStyle: .short)
        } else {
            status = Settings.accounts.isEmpty ? "No Google account yet" : "Not synced yet"
        }
        menu.addItem(disabledItem(status))
        if lastError != nil { menu.addItem(actionItem("Show Problem…", #selector(showProblem))) }
        menu.addItem(.separator())

        let next = upcoming.filter { $0.date > Date() }.prefix(5)
        if next.isEmpty {
            menu.addItem(disabledItem("No notifications coming up"))
        } else {
            menu.addItem(disabledItem("Next notifications"))
            let formatter = DateFormatter()
            formatter.setLocalizedDateFormatFromTemplate("EEEjmm")
            for item in next {
                menu.addItem(disabledItem("\(formatter.string(from: item.date))   \(item.title)"))
            }
        }
        menu.addItem(.separator())

        for account in Settings.accounts {
            let accountItem = NSMenuItem(title: account.email, action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            let calendars = account.calendars.sorted {
                ($0.primary == true ? 0 : 1, $0.name.lowercased()) < (
                    $1.primary == true ? 0 : 1, $1.name.lowercased()
                )
            }
            for calendar in calendars {
                let item = NSMenuItem(
                    title: calendar.name, action: #selector(toggleCalendar(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = [account.email, calendar.id]
                item.state = account.selected.contains(calendar.id) ? .on : .off
                submenu.addItem(item)
            }
            submenu.addItem(.separator())
            let remove = NSMenuItem(
                title: "Remove Account…", action: #selector(removeAccount(_:)), keyEquivalent: "")
            remove.target = self
            remove.representedObject = account.email
            submenu.addItem(remove)
            accountItem.submenu = submenu
            menu.addItem(accountItem)
        }
        menu.addItem(
            actionItem(
                signingIn ? "Waiting for Google sign-in…" : "Add Google Account…",
                #selector(addAccount)))
        menu.addItem(.separator())

        menu.addItem(actionItem(syncing ? "Syncing…" : "Sync Now", #selector(syncNow)))
        menu.addItem(actionItem("Settings…", #selector(openSettings)))
        let login = actionItem("Open at Login", #selector(toggleLoginItem))
        switch SMAppService.mainApp.status {
        case .enabled: login.state = .on
        case .requiresApproval: login.title = "Open at Login (approve in System Settings)"
        default: login.state = .off
        }
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(
            NSMenuItem(
                title: "Quit Calendar Notifier", action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q"))
    }

    private func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func actionItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }
}
