import Foundation

/// Google's Calendar API leaves out the "on the day at 8 AM" reminders of all-day events
/// (https://issuetracker.google.com/issues/36755676). CalDAV, which Apple Calendar uses, keeps them
/// as alarms that fire after the event start, so the app reads all-day reminders from there too.
struct CalDAV {
    let accessToken: String

    /// The iCalendar text of every event in the calendar that has an occurrence between the two dates.
    func calendarObjects(calendarID: String, from: Date, to: Date) async throws -> [String] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let body = """
            <?xml version="1.0" encoding="utf-8"?>
            <C:calendar-query xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">
              <D:prop><C:calendar-data/></D:prop>
              <C:filter>
                <C:comp-filter name="VCALENDAR">
                  <C:comp-filter name="VEVENT">
                    <C:time-range start="\(formatter.string(from: from))" end="\(formatter.string(from: to))"/>
                  </C:comp-filter>
                </C:comp-filter>
              </C:filter>
            </C:calendar-query>
            """
        var url = URLComponents()
        url.scheme = "https"
        url.host = "apidata.googleusercontent.com"
        url.percentEncodedPath = "/caldav/v2/\(GoogleAPI.pathEncode(calendarID))/events"
        var request = URLRequest(url: url.url!)
        request.httpMethod = "REPORT"
        request.timeoutInterval = 60
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(body.utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 207 else {
            let detail = String(decoding: data.prefix(200), as: UTF8.self)
                .replacingOccurrences(of: "\n", with: " ")
            if status == 401 || status == 403 {
                throw AppError.http(
                    status,
                    "CalDAV refused access. Sign in again with Add Google Account…, and check the CalDAV API is on."
                )
            }
            throw AppError.http(status, "CalDAV: \(detail)")
        }
        return MultistatusParser.calendarData(in: data)
    }
}

/// One VEVENT, with what the app needs from it.
struct ICalEvent: Equatable {
    let uid: String
    /// The original date (yyyyMMdd) of the occurrence this VEVENT replaces, nil for the event itself.
    let recurrenceDate: String?
    /// Pop-up alarms in minutes before the start, like Google's reminders: -480 is 8 AM on the day of an all-day event.
    let popupMinutes: [Int]
    /// Alarms skipped because they're set to a fixed date and time instead of relative to the event.
    let skippedAlarms: Int
}

enum ICal {
    static func events(in text: String) -> [ICalEvent] {
        let unfolded =
            text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n ", with: "")
            .replacingOccurrences(of: "\n\t", with: "")

        var result: [ICalEvent] = []
        var stack: [String] = []
        var uid: String?
        var recurrenceDate: String?
        var start: String?
        var end: String?
        var duration: String?
        var alarms: [(action: String?, trigger: String?, relatedEnd: Bool, absolute: Bool)] = []

        for line in unfolded.split(separator: "\n", omittingEmptySubsequences: true).map(
            String.init)
        {
            guard let (name, params, value) = property(line) else { continue }
            if name == "BEGIN" {
                stack.append(value.uppercased())
                if value.uppercased() == "VEVENT" {
                    uid = nil
                    recurrenceDate = nil
                    start = nil
                    end = nil
                    duration = nil
                    alarms = []
                } else if value.uppercased() == "VALARM" {
                    alarms.append((nil, nil, false, false))
                }
                continue
            }
            if name == "END" {
                if value.uppercased() == "VEVENT", let uid {
                    let length = eventLengthMinutes(start: start, end: end, duration: duration)
                    var minutes: [Int] = []
                    var skipped = 0
                    for alarm in alarms {
                        let action = (alarm.action ?? "").uppercased()
                        guard action == "DISPLAY" || action == "AUDIO", let trigger = alarm.trigger
                        else { continue }
                        if alarm.absolute {
                            skipped += 1
                            continue
                        }
                        guard let offset = durationMinutes(trigger) else { continue }
                        // Offsets count from the start, or from the end with RELATED=END; Google's minutes count back from the start.
                        if alarm.relatedEnd {
                            guard let length else {
                                skipped += 1
                                continue
                            }
                            minutes.append(-(length + offset))
                        } else {
                            minutes.append(-offset)
                        }
                    }
                    result.append(
                        ICalEvent(
                            uid: uid, recurrenceDate: recurrenceDate,
                            popupMinutes: Array(Set(minutes)).sorted(), skippedAlarms: skipped))
                }
                if !stack.isEmpty { stack.removeLast() }
                continue
            }

            switch stack.last {
            case "VEVENT":
                switch name {
                case "UID": uid = value
                case "RECURRENCE-ID": recurrenceDate = String(value.prefix(8))
                case "DTSTART": start = value
                case "DTEND": end = value
                case "DURATION": duration = value
                default: break
                }
            case "VALARM" where stack.dropLast().last == "VEVENT" && !alarms.isEmpty:
                switch name {
                case "ACTION": alarms[alarms.count - 1].action = value
                case "TRIGGER":
                    alarms[alarms.count - 1].trigger = value
                    alarms[alarms.count - 1].relatedEnd = params["RELATED"]?.uppercased() == "END"
                    alarms[alarms.count - 1].absolute = params["VALUE"]?.uppercased() == "DATE-TIME"
                default: break
                }
            default: break
            }
        }
        return result
    }

    /// Reminders for each all-day occurrence, keyed by the Calendar API event ID ("abc_20261215").
    /// A changed occurrence has its own VEVENT (matched on RECURRENCE-ID); the others take the series'.
    static func allDayReminders(events: [GoogleEvent], icalEvents: [ICalEvent]) -> [String: [Int]] {
        var byKey: [String: ICalEvent] = [:]
        for event in icalEvents { byKey["\(event.uid)|\(event.recurrenceDate ?? "")"] = event }

        var result: [String: [Int]] = [:]
        for event in events where event.start?.date != nil {
            guard let uid = event.iCalUID else { continue }
            let original = (event.originalStartTime?.date ?? event.start?.date ?? "")
                .replacingOccurrences(of: "-", with: "")
            let match =
                (event.originalStartTime != nil ? byKey["\(uid)|\(original)"] : nil)
                ?? byKey["\(uid)|"]
            if let match { result[event.id] = match.popupMinutes }
        }
        return result
    }

    /// "-PT15M" -> -15, "PT8H" -> 480, "-P1DT6H" -> -1800, "-P1W" -> -10080. Seconds are rounded to minutes.
    static func durationMinutes(_ text: String) -> Int? {
        var rest = Substring(text.trimmingCharacters(in: .whitespaces).uppercased())
        var sign = 1
        if rest.hasPrefix("-") {
            sign = -1
            rest = rest.dropFirst()
        } else if rest.hasPrefix("+") {
            rest = rest.dropFirst()
        }
        guard rest.hasPrefix("P") else { return nil }
        rest = rest.dropFirst()

        var seconds = 0
        var number = ""
        var inTime = false
        var sawUnit = false
        for character in rest {
            if character.isNumber {
                number.append(character)
                continue
            }
            if character == "T" {
                inTime = true
                continue
            }
            guard let value = Int(number) else { return nil }
            number = ""
            sawUnit = true
            switch (character, inTime) {
            case ("W", false): seconds += value * 604_800
            case ("D", false): seconds += value * 86_400
            case ("H", true): seconds += value * 3600
            case ("M", true): seconds += value * 60
            case ("S", true): seconds += value
            default: return nil
            }
        }
        guard number.isEmpty, sawUnit else { return nil }
        return sign * Int((Double(seconds) / 60).rounded())
    }

    /// Length of an all-day event in minutes, from DTEND or DURATION; one day when neither is there (RFC 5545).
    static func eventLengthMinutes(start: String?, end: String?, duration: String?) -> Int? {
        if let duration { return durationMinutes(duration) }
        guard let start, start.count >= 8 else { return nil }
        guard let end, end.count >= 8 else { return start.contains("T") ? 0 : 1440 }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd"
        guard let from = formatter.date(from: String(start.prefix(8))),
            let to = formatter.date(from: String(end.prefix(8)))
        else { return nil }
        return Int(to.timeIntervalSince(from) / 60)
    }

    /// Splits "NAME;PARAM=x;PARAM2=\"y:z\":value" into its name, parameters and value.
    static func property(_ line: String) -> (String, [String: String], String)? {
        var inQuotes = false
        var colon: String.Index?
        for index in line.indices {
            let character = line[index]
            if character == "\"" {
                inQuotes.toggle()
            } else if character == ":" && !inQuotes {
                colon = index
                break
            }
        }
        guard let colon else { return nil }
        let head = line[..<colon].split(separator: ";").map(String.init)
        guard let name = head.first else { return nil }
        var params: [String: String] = [:]
        for part in head.dropFirst() {
            let pieces = part.split(separator: "=", maxSplits: 1).map(String.init)
            if pieces.count == 2 {
                params[pieces[0].uppercased()] = pieces[1].trimmingCharacters(
                    in: CharacterSet(charactersIn: "\""))
            }
        }
        return (name.uppercased(), params, String(line[line.index(after: colon)...]))
    }
}

/// Pulls the calendar-data text out of a CalDAV multistatus answer.
final class MultistatusParser: NSObject, XMLParserDelegate {
    private var results: [String] = []
    private var current: String?

    static func calendarData(in data: Data) -> [String] {
        let delegate = MultistatusParser()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        parser.parse()
        return delegate.results
    }

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
        qualifiedName: String?, attributes: [String: String] = [:]
    ) {
        if elementName == "calendar-data" { current = "" }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        current?.append(string)
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        current?.append(String(decoding: CDATABlock, as: UTF8.self))
    }

    func parser(
        _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
        qualifiedName: String?
    ) {
        if elementName == "calendar-data", let text = current {
            if !text.isEmpty { results.append(text) }
            current = nil
        }
    }
}
