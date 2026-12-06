import Foundation

/// The starred things as a spreadsheet file (Settings > Starred > Export as CSV),
/// built exactly as the website's export builds chi2027-starred.csv: a heading
/// row, then a row per starred paper and per starred session that lists
/// nothing, in the Starred page's order.
enum StarredCSV {
    /// Where the "Page" column points.
    static let site = "https://chilighter.com"

    static let heading = ["Title", "Authors", "Day", "Date", "Start", "End", "Session", "Room", "Type", "Award",
                          "Score", "DOI", "PDF", "Page"]

    /// The byte-order mark that tells Excel the file is UTF-8.
    static let byteOrderMark = "\u{FEFF}"

    /// The file's text and how many rows it has under the heading row; nil if nothing is starred.
    ///
    /// The text already starts with the byte-order mark (as the website's file
    /// does), so whoever writes the file writes the text as UTF-8 and adds
    /// nothing: `try csv.text.write(to: url, atomically: true, encoding: .utf8)`.
    @MainActor
    static func make(program: Program, user: UserStore) -> (text: String, rows: Int)? {
        make(program: program, starred: user.starred, scores: user.scores)
    }

    static func make(program: Program, starred: Set<String>, scores: [Int: Int]) -> (text: String, rows: Int)? {
        guard !starred.isEmpty else { return nil }
        // (the date behind each day name; a later day of the same name wins, as in the website's file)
        var dates: [String: String] = [:]
        for day in program.days { dates[CalendarDay.weekday(day.date)] = day.date }

        var rows = [heading]
        for group in StarredListing(program: program, starred: starred).groups {
            let s = group.session
            let day = s.start.weekday, date = dates[day] ?? "", start = s.start.hhmm
            if group.own {
                rows.append([s.name, "", day, date, start, "", s.name, s.room, s.kind, "", "", "", "",
                             "\(site)/chi27/session/\(s.id)"])
            }
            for p in group.papers {
                let score = scores[p.id] ?? 0
                rows.append([p.title, p.authors.joined(separator: ", "), day, date, p.start?.hhmm ?? start,
                             p.end?.hhmm ?? "", s.name, s.room, s.kind, p.award?.label ?? "",
                             score > 0 ? String(format: "%.1f", Double(score) / 10) : "", p.doi,
                             p.doi.isEmpty ? "" : "https://dl.acm.org/doi/pdf/\(p.doi)",
                             "\(site)/chi27/content/\(p.id)"])
            }
        }
        let text = rows.map { $0.map(cell).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
        return (byteOrderMark + text, rows.count - 1)
    }

    /// One cell: a leading = + - @ is defused so that a spreadsheet does not run
    /// it as a formula; anything with a quote, a comma or a line break is quoted.
    static func cell(_ value: String) -> String {
        var v = value
        if let first = v.unicodeScalars.first, "=+-@".unicodeScalars.contains(first) { v = "'" + v }
        guard v.contains(where: { $0 == "\"" || $0 == "," || $0 == "\r" || $0 == "\n" || $0 == "\r\n" }) else { return v }
        return "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
