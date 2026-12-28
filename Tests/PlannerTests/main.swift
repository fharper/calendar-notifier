// Checks the reminder planning and the notification trigger dates.
// Run via ./test.sh.
import AVFoundation
import Foundation

var failures = 0
func check(_ condition: Bool, _ name: String) {
    if condition {
        print("ok    \(name)")
    } else {
        failures += 1
        print("FAIL  \(name)")
    }
}
func normalized(_ text: String?) -> String? {
    text?.replacingOccurrences(of: "\u{202F}", with: " ")
}
func equal<T: Equatable>(_ got: T, _ expected: T, _ name: String) {
    check(got == expected, got == expected ? name : "\(name): got \(got), expected \(expected)")
}

let toronto = TimeZone(identifier: "America/Toronto")!
let english = Locale(identifier: "en_US")
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = toronto
func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}
func popup(_ minutes: Int) -> GoogleReminder { GoogleReminder(method: "popup", minutes: minutes) }
func allDay(_ day: String) -> GoogleEventTime { GoogleEventTime(date: day, dateTime: nil) }
func timed(_ value: String) -> GoogleEventTime { GoogleEventTime(date: nil, dateTime: value) }
func event(
    _ id: String, _ start: GoogleEventTime, _ reminders: GoogleEvent.Reminders?,
    status: String = "confirmed", type: String = "default", attendees: [GoogleAttendee]? = nil
) -> GoogleEvent {
    GoogleEvent(
        id: id, status: status, summary: id,
        htmlLink: "https://www.google.com/calendar/event?eid=\(id)",
        eventType: type, start: start, reminders: reminders, attendees: attendees)
}
let own = { (minutes: [GoogleReminder]) in
    GoogleEvent.Reminders(useDefault: false, overrides: minutes)
}
let useDefault = GoogleEvent.Reminders(useDefault: true, overrides: nil)
let defaults = [popup(10), GoogleReminder(method: "email", minutes: 30)]
let now = date(2026, 12, 11, 12, 0)

func plan(_ events: [GoogleEvent]) -> [PlannedAlert] {
    Planner.alerts(
        events: events, calendarDefaults: defaults, account: "me@example.com",
        calendarID: "me@example.com", now: now, timeZone: toronto, locale: english)
}

// All-day events, like the pickup reminders.
let composte = plan([event("Composte", allDay("2026-12-16"), own([popup(360)]))])
equal(composte.count, 1, "all-day, 360 minutes: one notification")
equal(
    composte.first?.fireDate, date(2026, 12, 15, 18, 0), "all-day, 360 minutes: 6PM the day before")
equal(composte.first?.body, "Tomorrow, all day", "all-day, 360 minutes: text")

let vidanges = plan([event("Vidanges", allDay("2026-12-24"), own([popup(-1080)]))])
equal(
    vidanges.first?.fireDate, date(2026, 12, 24, 18, 0), "all-day, -1080 minutes: 6PM the same day")
equal(vidanges.first?.body, "Today, all day", "all-day, -1080 minutes: text")

let recup = plan([event("Recup", allDay("2026-12-17"), own([popup(420)]))])
equal(recup.first?.fireDate, date(2026, 12, 16, 17, 0), "all-day, 420 minutes: 5PM the day before")

equal(
    plan([event("Holiday", allDay("2026-12-25"), useDefault)]).count, 0,
    "all-day on the calendar default: no notification (the API doesn't give that default)")

// Timed events.
let meeting = plan([event("Meeting", timed("2026-12-11T14:00:00-05:00"), useDefault)])
equal(meeting.count, 1, "timed on the default: popup only, email ignored")
equal(
    meeting.first?.fireDate, date(2026, 12, 11, 13, 50), "timed on the default: 10 minutes before")
equal(normalized(meeting.first?.body), "In 10 minutes, at 2:00 PM", "timed, 10 minutes: text")

let custom = plan([
    event(
        "Custom", timed("2026-12-11T14:00:00-05:00"),
        own([popup(15), popup(10), GoogleReminder(method: "email", minutes: 30), popup(-57)]))
])
equal(
    custom.map(\.fireDate), [date(2026, 12, 11, 13, 45), date(2026, 12, 11, 13, 50)],
    "timed, own reminders: 15 and 10 minutes, email and the -57 snooze leftover skipped")

equal(
    plan([event("NoReminders", timed("2026-12-11T14:00:00-05:00"), own([]))]).count, 0,
    "timed, reminders removed: nothing")
equal(
    plan([event("Missing", timed("2026-12-11T14:00:00-05:00"), nil)]).count, 1,
    "timed, no reminders field: uses the default")
equal(
    normalized(
        plan([event("AtStart", timed("2026-12-11T14:00:00-05:00"), own([popup(0)]))]).first?.body),
    "Starts now, at 2:00 PM", "timed, 0 minutes: text")
equal(
    normalized(
        plan([event("TwoHours", timed("2026-12-11T15:00:00-05:00"), own([popup(120)]))]).first?.body
    ),
    "Today at 3:00 PM", "timed, 2 hours: text")
equal(
    normalized(
        plan([event("DayBefore", timed("2026-12-12T15:00:00-05:00"), own([popup(1440)]))]).first?
            .body),
    "Tomorrow at 3:00 PM", "timed, 1 day: text")
equal(
    plan([event("Utc", timed("2026-12-11T19:00:00.000Z"), own([popup(10)]))]).first?.fireDate,
    date(2026, 12, 11, 13, 50), "timed in UTC with fractional seconds")

// Skipped events.
equal(
    plan([event("Cancelled", timed("2026-12-11T14:00:00-05:00"), useDefault, status: "cancelled")])
        .count, 0,
    "cancelled: nothing")
equal(
    plan([
        event(
            "Declined", timed("2026-12-11T14:00:00-05:00"), useDefault,
            attendees: [GoogleAttendee(isSelf: true, responseStatus: "declined")])
    ]).count, 0,
    "declined: nothing")
equal(
    plan([
        event(
            "Accepted", timed("2026-12-11T14:00:00-05:00"), useDefault,
            attendees: [
                GoogleAttendee(isSelf: false, responseStatus: "declined"),
                GoogleAttendee(isSelf: true, responseStatus: "accepted"),
            ])
    ]).count, 1,
    "someone else declined, I accepted: notified")
equal(
    plan([event("Office", allDay("2026-12-14"), own([popup(360)]), type: "workingLocation")]).count,
    0,
    "working location: nothing")
equal(
    plan([event("Past", timed("2026-12-11T12:05:00-05:00"), useDefault)]).count, 0,
    "reminder time already passed: nothing")
equal(
    plan([event("TooFar", timed("2027-01-20T14:00:00-05:00"), useDefault)]).count, 0,
    "more than 4 weeks away: nothing")

// Identifiers: unique, and stable from one sync to the next.
let mixed = [
    event("A", timed("2026-12-11T14:00:00-05:00"), own([popup(15), popup(10)])),
    event("B", allDay("2026-12-16"), own([popup(360)])),
]
let first = plan(mixed).map(\.identifier)
equal(Set(first).count, first.count, "identifiers are unique")
equal(plan(mixed).map(\.identifier), first, "identifiers are the same on the next sync")
equal(
    Notifier.account(of: first[0]), "me@example.com",
    "the account can be read back from an identifier")

// The trigger macOS gets fires at the planned moment, whatever the Mac's time zone.
let soon = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 + 3 * 86_400).rounded())
for zone in ["America/Toronto", "Europe/Paris", "Asia/Tokyo"] {
    let next = NotificationTrigger.at(soon, timeZone: TimeZone(identifier: zone)!).nextTriggerDate()
    check(
        next.map { abs($0.timeIntervalSince(soon)) < 1 } ?? false,
        "trigger built in \(zone) fires at the planned moment (got \(String(describing: next)))")
}

// CalDAV: "on the day" reminders the Calendar API leaves out.
equal(ICal.durationMinutes("PT8H"), 480, "duration: 8 hours after")
equal(ICal.durationMinutes("-PT15M"), -15, "duration: 15 minutes before")
equal(ICal.durationMinutes("-P1DT6H"), -1800, "duration: 1 day 6 hours before")
equal(ICal.durationMinutes("-P1W"), -10080, "duration: 1 week before")
equal(ICal.durationMinutes("PT0S"), 0, "duration: at the start")
equal(ICal.durationMinutes("P"), nil, "duration: empty is rejected")
equal(ICal.durationMinutes("20261215T130000Z"), nil, "duration: a date is not a duration")

let ics = """
    BEGIN:VCALENDAR\r
    BEGIN:VTIMEZONE\r
    TZID:America/Toronto\r
    BEGIN:STANDARD\r
    DTSTART:19701101T020000\r
    END:STANDARD\r
    END:VTIMEZONE\r
    BEGIN:VEVENT\r
    DTSTART;VALUE=DATE:20261201\r
    DTEND;VALUE=DATE:20261202\r
    RRULE:FREQ=WEEKLY;BYDAY=TU\r
    UID:menage@google.com\r
    SUMMARY:Ménage with a long title that Google folds onto the next line because it goes past seventy-fi\r
     ve characters\r
    BEGIN:VALARM\r
    ACTION:DISPLAY\r
    TRIGGER:PT8H\r
    END:VALARM\r
    BEGIN:VALARM\r
    ACTION:EMAIL\r
    TRIGGER:-P1D\r
    END:VALARM\r
    BEGIN:VALARM\r
    ACTION:DISPLAY\r
    TRIGGER;RELATED=END:-PT10H\r
    END:VALARM\r
    BEGIN:VALARM\r
    ACTION:DISPLAY\r
    TRIGGER;VALUE=DATE-TIME:20261201T130000Z\r
    END:VALARM\r
    END:VEVENT\r
    BEGIN:VEVENT\r
    DTSTART;VALUE=DATE:20261215\r
    DTEND;VALUE=DATE:20261216\r
    RECURRENCE-ID;VALUE=DATE:20261215\r
    UID:menage@google.com\r
    BEGIN:VALARM\r
    ACTION:DISPLAY\r
    TRIGGER:-PT6H\r
    END:VALARM\r
    END:VEVENT\r
    BEGIN:VEVENT\r
    DTSTART;VALUE=DATE:20261225\r
    UID:"quoted:uid"@google.com\r
    END:VEVENT\r
    END:VCALENDAR\r

    """
let parsed = ICal.events(in: ics)
equal(parsed.count, 3, "iCalendar: three events, the time zone block ignored")
equal(
    parsed.first?.popupMinutes, [-840, -480],
    "iCalendar: pop-up at 8 AM on the day, and 10 hours before the end (2 PM); email skipped")
equal(parsed.first?.skippedAlarms, 1, "iCalendar: an alarm at a fixed time is counted as skipped")
equal(parsed.first?.recurrenceDate, nil, "iCalendar: the series has no recurrence date")
equal(
    parsed.dropFirst().first?.recurrenceDate, "20261215",
    "iCalendar: a changed occurrence keeps its date")
equal(
    parsed.dropFirst().first?.popupMinutes, [360],
    "iCalendar: the changed occurrence has its own alarm")
equal(parsed.last?.popupMinutes, [], "iCalendar: no alarm, no reminder")

func occurrence(_ id: String, _ day: String, original: String?, uid: String = "menage@google.com")
    -> GoogleEvent
{
    var item = event(id, allDay(day), own([]))
    item.iCalUID = uid
    item.originalStartTime = original.map { allDay($0) }
    return item
}
let matched = ICal.allDayReminders(
    events: [
        occurrence("menage_20261208", "2026-12-08", original: "2026-12-08"),
        occurrence("menage_20261215", "2026-12-15", original: "2026-12-15"),
        occurrence("menage_20261222", "2026-12-23", original: "2026-12-22"),
        occurrence("other", "2026-12-25", original: nil, uid: "unknown@google.com"),
        event("timed", timed("2026-12-11T14:00:00-05:00"), own([])),
    ], icalEvents: parsed)
equal(
    matched["menage_20261208"], [-840, -480], "matching: an occurrence takes the series' reminders")
equal(matched["menage_20261215"], [360], "matching: a changed occurrence takes its own")
equal(
    matched["menage_20261222"], [-840, -480], "matching: a moved occurrence still takes the series'"
)
equal(matched["other"], nil, "matching: an event CalDAV doesn't have gets nothing")
equal(matched["timed"], nil, "matching: timed events are left to the Calendar API")

let menage = Planner.alerts(
    events: [event("Ménage", allDay("2026-12-15"), own([]))], calendarDefaults: defaults,
    account: "me@example.com", calendarID: "me@example.com", now: now, timeZone: toronto,
    locale: english,
    allDayReminders: ["Ménage": [-480]])
equal(
    menage.first?.fireDate, date(2026, 12, 15, 8, 0), "all-day, -480 from CalDAV: 8 AM on the day")
equal(menage.first?.body, "Today, all day", "all-day, -480 from CalDAV: text")
equal(
    Planner.alerts(
        events: [event("Both", allDay("2026-12-15"), own([popup(360)]))],
        calendarDefaults: defaults,
        account: "me@example.com", calendarID: "me@example.com", now: now, timeZone: toronto,
        locale: english,
        allDayReminders: ["Both": [360, -480]]
    ).map(\.fireDate),
    [date(2026, 12, 14, 18, 0), date(2026, 12, 15, 8, 0)], "all-day, both sources: no duplicate")
equal(
    Planner.alerts(
        events: [event("Timed", timed("2026-12-11T14:00:00-05:00"), own([popup(10)]))],
        calendarDefaults: defaults,
        account: "me@example.com", calendarID: "me@example.com", now: now, timeZone: toronto,
        locale: english,
        allDayReminders: ["Timed": [-480]]
    ).count, 1, "timed: CalDAV reminders are not used")

let multistatus = Data(
    """
    <?xml version="1.0" encoding="UTF-8"?>
    <D:multistatus xmlns:D="DAV:" xmlns:caldav="urn:ietf:params:xml:ns:caldav">
     <D:response><D:href>/caldav/v2/me/events/a.ics</D:href><D:propstat><D:prop>
      <caldav:calendar-data>BEGIN:VCALENDAR&#13;
    UID:a&amp;b&#13;
    END:VCALENDAR</caldav:calendar-data></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>
     <D:response><D:href>/caldav/v2/me/events/b.ics</D:href><D:propstat><D:prop>
      <C:calendar-data xmlns:C="urn:ietf:params:xml:ns:caldav"><![CDATA[BEGIN:VCALENDAR
    END:VCALENDAR]]></C:calendar-data></D:prop></D:propstat></D:response>
    </D:multistatus>
    """.utf8)
let objects = MultistatusParser.calendarData(in: multistatus)
equal(objects.count, 2, "multistatus: two calendar objects")
equal(objects.first?.contains("UID:a&b"), true, "multistatus: escaped text decoded")
equal(objects.last?.hasPrefix("BEGIN:VCALENDAR"), true, "multistatus: CDATA read")

// Sounds: stored ids, which sound a calendar plays, and which files can be added.
for choice in [SoundChoice.macOSDefault, .none, .builtIn("Glass"), .custom("My Gong.caf")] {
    equal(SoundChoice(id: choice.id), choice, "sound id round trip: \(choice.id)")
}
equal(SoundChoice(id: "something else"), .macOSDefault, "sound id: unknown id is macOS default")
equal(
    SoundChoice.custom("My Gong.caf").name, "My Gong", "sound name: custom file without extension")

let soundOverrides = [
    Sounds.key(account: "me@example.com", calendarID: "work"): "builtin:Hero",
    Sounds.key(account: "me@example.com", calendarID: "gone"): "custom:Deleted.caf",
    Sounds.key(account: "me@example.com", calendarID: "quiet"): "none",
]
let everyFileExists: (SoundChoice) -> Bool = {
    $0 != .custom("Deleted.caf") && $0 != .builtIn("Missing")
}
func soundFor(
    _ calendarID: String, defaultID: String = "builtin:Glass", account: String = "me@example.com"
) -> SoundChoice {
    Sounds.effective(
        account: account, calendarID: calendarID, defaultID: defaultID,
        overrides: soundOverrides, exists: everyFileExists)
}
equal(soundFor("work"), .builtIn("Hero"), "sound: calendar's own sound wins")
equal(soundFor("personal"), .builtIn("Glass"), "sound: calendar without its own plays the default")
equal(
    soundFor("work", account: "other@example.com"), .builtIn("Glass"),
    "sound: same calendar id in another account uses the default")
equal(soundFor("quiet"), SoundChoice.none, "sound: None stays silent")
equal(soundFor("gone"), .macOSDefault, "sound: deleted file falls back to macOS default")
equal(
    soundFor("personal", defaultID: "builtin:Missing"), .macOSDefault,
    "sound: missing default falls back to macOS default")
equal(soundFor("personal", defaultID: "default"), .macOSDefault, "sound: macOS default by default")
check(Sounds.notificationSound(SoundChoice.none) == nil, "sound: None gives no notification sound")
check(
    Sounds.notificationSound(.builtIn("Glass")) != nil,
    "sound: macOS sound gives a notification sound")

let soundDir = FileManager.default.temporaryDirectory.appendingPathComponent(
    "cn-sound-tests-\(UUID().uuidString)")
try! FileManager.default.createDirectory(at: soundDir, withIntermediateDirectories: true)
func writeTone(_ name: String, seconds: Double, settings: [String: Any]) -> URL {
    let url = soundDir.appendingPathComponent(name)
    let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    let file = try! AVAudioFile(forWriting: url, settings: settings)
    let frames = AVAudioFrameCount(44_100 * seconds)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    buffer.frameLength = frames
    for i in 0..<Int(frames) {
        buffer.floatChannelData![0][i] = Float(sin(Double(i) * 2 * .pi * 440 / 44_100)) * 0.2
    }
    try! file.write(from: buffer)
    return url
}
let pcm: [String: Any] = [
    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
    AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
]
let glass = URL(fileURLWithPath: "/System/Library/Sounds/Glass.aiff")
let shortWav = writeTone("Chime.wav", seconds: 2, settings: pcm)
let longWav = writeTone("Long.wav", seconds: 31, settings: pcm)
let aac = writeTone(
    "Compressed.caf", seconds: 2,
    settings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
    ])
let notSound = soundDir.appendingPathComponent("Text.wav")
try! Data("not a sound".utf8).write(to: notSound)
func checkError(_ url: URL) -> String {
    do {
        try Sounds.check(url)
        return "ok"
    } catch { return "\(error)" }
}
equal(checkError(glass), "ok", "sound file: macOS sound accepted")
equal(checkError(shortWav), "ok", "sound file: 2 s Linear PCM WAV accepted")
check(
    checkError(longWav).contains("31 seconds"), "sound file: 31 s refused (\(checkError(longWav)))")
check(checkError(aac).contains("compressed"), "sound file: AAC refused (\(checkError(aac)))")
check(
    checkError(notSound).contains("isn't a sound"),
    "sound file: text file refused (\(checkError(notSound)))")

let addedDir = soundDir.appendingPathComponent("Library/Sounds")
equal(
    try? Sounds.add(shortWav, to: addedDir, builtIn: ["Glass"]), .custom("Chime.wav"),
    "add sound: copied under its own name")
check(FileManager.default.fileExists(atPath: shortWav.path), "add sound: original stays")
check(
    FileManager.default.fileExists(atPath: addedDir.appendingPathComponent("Chime.wav").path),
    "add sound: copy in the folder")
equal(
    try? Sounds.add(shortWav, to: addedDir, builtIn: ["Glass"]), .custom("Chime.wav"),
    "add sound: same name again replaces it")
equal(
    try? Sounds.add(glass, to: addedDir, builtIn: ["Glass"]), .custom("Glass (custom).aiff"),
    "add sound: macOS sound name gets (custom)")
check(
    (try? Sounds.add(longWav, to: addedDir, builtIn: [])) == nil,
    "add sound: refused file not added")
check(
    !FileManager.default.fileExists(atPath: addedDir.appendingPathComponent("Long.wav").path),
    "add sound: refused file not copied")
let readOnlyDir = soundDir.appendingPathComponent("read-only")
try! FileManager.default.createDirectory(at: readOnlyDir, withIntermediateDirectories: true)
try! FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: readOnlyDir.path)
check(
    (try? Sounds.add(shortWav, to: readOnlyDir, builtIn: [])) == nil,
    "add sound: unwritable folder throws")
try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: readOnlyDir.path)
try? FileManager.default.removeItem(at: soundDir)

print(failures == 0 ? "\nAll planner tests passed" : "\n\(failures) planner test(s) failed")
exit(failures == 0 ? 0 : 1)
