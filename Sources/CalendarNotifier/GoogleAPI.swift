import Foundation

/// Read-only calls to the Google Calendar API.
struct GoogleAPI {
    let accessToken: String

    func calendars() async throws -> [GoogleCalendar] {
        var all: [GoogleCalendar] = []
        var pageToken: String?
        repeat {
            var url = URLComponents(
                string: "https://www.googleapis.com/calendar/v3/users/me/calendarList")!
            url.queryItems =
                [
                    .init(name: "maxResults", value: "250"),
                    .init(
                        name: "fields",
                        value:
                            "items(id,summary,summaryOverride,primary,defaultReminders),nextPageToken"
                    ),
                ] + (pageToken.map { [.init(name: "pageToken", value: $0)] } ?? [])
            let page: CalendarListPage = try await get(url.url!)
            all += page.items ?? []
            pageToken = page.nextPageToken
        } while pageToken != nil
        return all
    }

    /// Single occurrences (recurring events expanded) between two dates, plus the calendar's default reminders.
    func events(calendarID: String, from: Date, to: Date) async throws -> (
        events: [GoogleEvent], defaults: [GoogleReminder]
    ) {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        var all: [GoogleEvent] = []
        var defaults: [GoogleReminder] = []
        var pageToken: String?
        repeat {
            var url = URLComponents()
            url.scheme = "https"
            url.host = "www.googleapis.com"
            url.percentEncodedPath = "/calendar/v3/calendars/\(Self.pathEncode(calendarID))/events"
            url.queryItems =
                [
                    .init(name: "singleEvents", value: "true"),
                    .init(name: "orderBy", value: "startTime"),
                    .init(name: "timeMin", value: formatter.string(from: from)),
                    .init(name: "timeMax", value: formatter.string(from: to)),
                    .init(name: "maxResults", value: "2500"),
                    .init(
                        name: "fields",
                        value:
                            "items(id,iCalUID,status,summary,htmlLink,eventType,start,originalStartTime,reminders,attendees(self,responseStatus)),nextPageToken,defaultReminders"
                    ),
                ] + (pageToken.map { [.init(name: "pageToken", value: $0)] } ?? [])
            let page: EventsPage = try await get(url.url!)
            all += page.items ?? []
            if let pageDefaults = page.defaultReminders { defaults = pageDefaults }
            pageToken = page.nextPageToken
        } while pageToken != nil
        return (all, defaults)
    }

    private func get<T: Decodable>(_ url: URL) async throws -> T {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let message = (json?["error"] as? [String: Any])?["message"] as? String ?? "no details"
            if status == 401 { throw AppError.signedOut }
            throw AppError.http(status, message)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// Calendar IDs hold "@", "#" and other characters that must be escaped in a URL path.
    static func pathEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
