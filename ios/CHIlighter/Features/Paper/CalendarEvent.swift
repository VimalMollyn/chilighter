import Foundation

/// One paper as a calendar event: the same event whichever calendar it goes
/// to, built as the website builds it (_ics, _cal_links and the event the
/// calendar library is given in _content_page, apps/chi27.py).
struct CalendarEvent: Equatable {
    /// The calendars the Calendar button can add to, in the order Settings lists them
    /// ("" there means ask each time).
    static let choices: [(key: String, name: String)] = [
        ("apple", "Apple Calendar"), ("google", "Google Calendar"), ("ms365", "Microsoft 365"),
        ("outlookcom", "Outlook.com"), ("yahoo", "Yahoo Calendar"), ("ical", "Calendar file (iCal)"),
    ]
    /// The calendars that are a web page to open.
    static let webCalendars: Set<String> = ["google", "ms365", "outlookcom", "yahoo"]

    let itemID: Int
    let title: String
    let start: Date
    let end: Date
    /// The session's room, or "".
    let location: String
    /// The authors, "Session: <name>" and the DOI's address, each only if there is one.
    let notes: [String]
    let timeZone: TimeZone

    /// The talk's own time, or else its session's; half an hour if that has no length.
    /// Program times are the venue's wall clock, so they are read in `timeZone`.
    init(item: Item, session: Session, timeZone: TimeZone) {
        let from = item.start ?? session.start
        let to = item.end ?? session.end
        itemID = item.id
        title = item.title
        start = Self.date(from, in: timeZone)
        end = to > from ? Self.date(to, in: timeZone) : start.addingTimeInterval(30 * 60)
        location = session.room
        notes = [item.authors.joined(separator: ", "), "Session: \(session.name)",
                 item.doiURL?.absoluteString ?? ""].filter { !$0.isEmpty }
        self.timeZone = timeZone
    }

    /// The notes as one text, a line each (what Apple's calendar gets).
    var notesText: String { notes.joined(separator: "\n") }

    /// The file a calendar can import: "chi27-222218.ics".
    var fileName: String { "chi27-\(itemID).ics" }

    // MARK: iCalendar

    /// A one-event iCalendar file, line for line as /chi27/ical/<id> serves it.
    /// `stamp` is when it was made (DTSTAMP).
    func ics(stamp: Date = Date()) -> String {
        let lines = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//CHI 2027 Program//EN",
            "METHOD:PUBLISH",
            "BEGIN:VEVENT",
            "UID:chi27-\(itemID)@chi27",
            "DTSTAMP:\(Self.format(stamp, "yyyyMMdd'T'HHmmss'Z'", .gmt))",
            "DTSTART:\(Self.format(start, "yyyyMMdd'T'HHmmss'Z'", .gmt))",
            "DTEND:\(Self.format(end, "yyyyMMdd'T'HHmmss'Z'", .gmt))",
            "SUMMARY:\(Self.escape(title))",
            "LOCATION:\(Self.escape(location))",
            "DESCRIPTION:\(Self.escape(notesText))",
            "END:VEVENT",
            "END:VCALENDAR",
        ]
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,").replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    // MARK: Web calendars

    /// The page that adds the event to a web calendar ("google", "ms365",
    /// "outlookcom", "yahoo"); nil for any other key.
    func link(_ calendar: String) -> URL? {
        let utc = { (d: Date) in Self.format(d, "yyyy-MM-dd'T'HH:mm:ss'Z'", .gmt) }
        let office: [(String, String)] = [
            ("path", "/calendar/action/compose"), ("rru", "addevent"),
            ("startdt", utc(start)), ("enddt", utc(end)),
            ("subject", title), ("location", location), ("body", notes.joined(separator: "<br>")),
        ]
        let text: String
        switch calendar {
        case "google":
            let wall = { (d: Date) in Self.format(d, "yyyyMMdd'T'HHmmss", timeZone) }
            text = "https://calendar.google.com/calendar/r/eventedit?" + Self.query([
                ("dates", "\(wall(start))/\(wall(end))"), ("ctz", timeZone.identifier),
                ("text", title), ("location", location), ("details", notes.joined(separator: "<br>")),
            ])
        case "ms365":
            text = "https://outlook.office.com/calendar/0/deeplink/compose?" + Self.query(office)
        case "outlookcom":
            text = "https://outlook.live.com/calendar/0/deeplink/compose?" + Self.query(office)
        case "yahoo":
            let z = { (d: Date) in Self.format(d, "yyyyMMdd'T'HHmmss'Z'", .gmt) }
            text = "https://calendar.yahoo.com/?" + Self.query([
                ("v", "60"), ("st", z(start)), ("et", z(end)),
                ("title", title), ("in_loc", location), ("desc", notes.joined(separator: " ")),
            ])
        default:
            return nil
        }
        return URL(string: text)
    }

    /// Python's urlencode(params, quote_via=quote): everything but letters,
    /// digits and "-._~" percent-encoded, spaces as %20 (Outlook shows a + as a plus).
    private static func query(_ params: [(String, String)]) -> String {
        params.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
    }
    private static let unreserved = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    private static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? text
    }

    // MARK: Times

    private static func date(_ time: WallTime, in zone: TimeZone) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let (y, m, d) = CalendarDay.parts(time.day)
        return cal.date(from: DateComponents(year: y, month: m, day: d, hour: time.hour, minute: time.minute)) ?? Date()
    }

    private static func format(_ date: Date, _ pattern: String, _ zone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = zone
        f.dateFormat = pattern
        return f.string(from: date)
    }
}
