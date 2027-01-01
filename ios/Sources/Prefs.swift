import Foundation

/// What the settings screen changes. The names follow the Mac's settings.json.
struct Prefs: Codable, Equatable {
    var theme = "blood"
    var source = false
    var spelling = true
    var autoReveal = false
    var showFilter = true
    var newNotesBesideCurrent = false
    var dailyFolder = "Journal"
    var dailyTemplate = ""
    var templateFolder = "Templates"
    var pinned = ["template"]
    var recent: [String] = []

    private static let key = "preferences"
    /// Settings added later start with their default instead of dropping the rest.
    static func load() -> Prefs {
        guard let data = UserDefaults.standard.data(forKey: key),
              let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let fresh = try? JSONEncoder().encode(Prefs()),
              var all = try? JSONSerialization.jsonObject(with: fresh) as? [String: Any] else { return Prefs() }
        all.merge(saved) { _, old in old }
        return (try? JSONSerialization.data(withJSONObject: all)).flatMap { try? JSONDecoder().decode(Prefs.self, from: $0) } ?? Prefs()
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}

/// Names of daily and weekly notes.
enum Days {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .iso8601)
        c.timeZone = .current
        return c
    }()
    static func format(_ date: Date, _ pattern: String) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = pattern
        return f.string(from: date)
    }
    static func day(_ date: Date) -> String { format(date, "yyyy-MM-dd") }
    static func week(_ date: Date) -> String { format(date, "YYYY-'W'ww") }
    static func date(_ text: String) -> Date? {
        guard text.wholeMatch(of: /\d{4}-\d{2}-\d{2}([T ].*)?/) != nil else { return nil }
        let f = DateFormatter()
        f.calendar = calendar
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: String(text.prefix(10)))
    }
}

enum Template {
    /// The same three fields as on the Mac, and Obsidian's {{date:FORMAT}}.
    static func render(_ text: String, title: String, at now: Date = .now) -> String {
        text.replacing(/\{\{(date|time|title)(?::([^}]+))?\}\}/) { m -> String in
            if m.1 == "title" { return title }
            let own = m.2.map { String($0).replacing("Y", with: "y").replacing("D", with: "d") }
            return Days.format(now, own ?? (m.1 == "date" ? "yyyy-MM-dd" : "HH:mm"))
        }
    }
}
