import Foundation

/// Launch arguments for trying the app out and for taking pictures of a
/// screen without tapping through to it:
///
///     xcrun simctl launch booted com.chilighter.app -demo 1 -route "day:2026-04-15"
///
///   -fresh 1                 forget everything kept on the device first
///   -demo 1                  example scores and keywords; the introduction is not shown
///   -intro 1                 show the introduction even if it has been seen
///   -now 2026-04-15T11:00    stop the clock at this time
///   -stars "40312,s12,a977"  star these (item ids and group keys)
///   -route <screen>          open a screen; several, one on top of the other, with ">" between:
///                              day:2026-04-15   day:2026-04-15@now   day:2026-04-15@09:00
///                              session:s12   item:40312   author:977
///                              affiliation:Carnegie Mellon University
///                              search   starred   map   map:12351   settings
///   -query "haptics"         what to put in the screen's filter or search box, if it has one
///
/// (Arguments written "-name value" are read through UserDefaults.)
enum DebugLaunch {
    private static var args: UserDefaults { .standard }

    static var fresh: Bool { args.bool(forKey: "fresh") }
    static var demo: Bool { args.bool(forKey: "demo") }
    static var intro: Bool { args.bool(forKey: "intro") }
    static var now: WallTime? {
        guard let s = args.string(forKey: "now"), WallTime.isValid(s) else { return nil }
        return WallTime(s)
    }
    static var stars: [String] {
        (args.string(forKey: "stars") ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }
    /// Text for the first screen's filter or search box.
    static var query: String { args.string(forKey: "query") ?? "" }

    static var routes: [Route] {
        (args.string(forKey: "route") ?? "").split(separator: ">").compactMap { route(String($0)) }
    }

    private static func route(_ text: String) -> Route? {
        let text = text.trimmingCharacters(in: .whitespaces)
        let name = text.split(separator: ":", maxSplits: 1).first.map(String.init) ?? ""
        let value = text.contains(":") ? String(text[text.index(after: text.firstIndex(of: ":")!)...]) : ""
        switch name {
        case "day":
            let parts = value.split(separator: "@", maxSplits: 1).map(String.init)
            guard let date = parts.first else { return nil }
            let anchor: DayAnchor? = parts.count < 2 ? nil : parts[1] == "now" ? .now : .time(parts[1])
            return .day(date, at: anchor)
        case "session": return .session(value)
        case "item": return Int(value).map { .item($0) }
        case "author": return Int(value).map { .author($0) }
        case "affiliation": return .affiliation(value)
        case "search": return .search
        case "starred": return .starred
        case "map": return .map(room: Int(value))
        case "settings": return .settings
        default: return nil
        }
    }
}
