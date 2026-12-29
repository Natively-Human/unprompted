import Foundation

/// File names are "<timestamp> <first line>.md", e.g. "2026-12-23 1432 Pricing idea.md".
public enum NoteNaming {
    public static func stamp(_ date: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd HHmm"
        return f.string(from: date)
    }

    // MARK: Journal — one note per day, named by its date, never renamed

    public static func journalFileName(_ date: Date, timeZone: TimeZone = .current) -> String {
        String(stamp(date, timeZone: timeZone).prefix(10)) + " Journal.md"
    }

    /// "Journal: Wednesday, December 23rd, 2026"
    public static func journalTitle(_ date: Date, timeZone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let day = cal.component(.day, from: date)
        let suffix = (11...13).contains(day % 100) ? "th" : ["th", "st", "nd", "rd", "th", "th", "th", "th", "th", "th"][day % 10]
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "EEEE, MMMM"
        let lead = f.string(from: date)
        f.dateFormat = "yyyy"
        return "Journal: \(lead) \(day)\(suffix), \(f.string(from: date))"
    }

    /// The timestamp a file name starts with, or nil when Unprompted did not name the file.
    public static func stampPrefix(of fileName: String) -> String? {
        guard let r = fileName.range(of: #"^\d{4}-\d{2}-\d{2} \d{4}"#, options: .regularExpression) else { return nil }
        return String(fileName[r])
    }

    /// What a list shows for a file: its name without ".md" and without the leading timestamp.
    public static func title(ofFile name: String) -> String {
        let stem = (name as NSString).deletingPathExtension
        guard let s = stampPrefix(of: stem) else { return stem }
        let rest = stem.dropFirst(s.count).trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? "Untitled" : rest
    }

    /// What the recent list shows for a note. A file Unprompted named shows its name without the timestamp, with no read;
    /// so does a journal. Any other file is never renamed, so its name falls behind a changed first line:
    /// the list shows that first line, read from the top of the file, and the file name only when there is none.
    public static func listTitle(of url: URL) -> String {
        let name = url.lastPathComponent
        let byName = title(ofFile: name)
        if stampPrefix(of: name) != nil || name.range(of: #"^\d{4}-\d{2}-\d{2} Journal\.md$"#, options: .regularExpression) != nil { return byName }
        guard let file = try? FileHandle(forReadingFrom: url) else { return byName }
        defer { try? file.close() }
        let t = title(from: String(decoding: (try? file.read(upToCount: 4096)) ?? Data(), as: UTF8.self))
        return t.isEmpty ? byName : t
    }

    /// The first line that still has words once Markdown and characters a file name cannot hold are removed.
    /// A leading Obsidian properties block (--- ... ---) and divider lines are passed over.
    public static func title(from text: String) -> String {
        var body = Substring(text)
        if text.hasPrefix("---\n"), let end = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 3)..<text.endIndex) {
            body = text[end.upperBound...]
        }
        for line in body.split(whereSeparator: \.isNewline) {
            let t = clean(String(line))
            if !t.isEmpty { return t }
        }
        return ""
    }

    static func clean(_ line: String) -> String {
        var t = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(
            of: #"^(#{1,6}\s+|>\s?|[-*+]\s+\[[ xX]\]\s+|[-*+]\s+|\d+[.)]\s+)"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[*_~`=#\[\]<>|"?\\]|[\p{Cc}&&[^\t]]"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[/:]"#, with: "-", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        t = String(t.prefix(60))
        while t.utf8.count > 200 { t.removeLast() }   // a file name holds 255 bytes; some emoji take 25 each
        return t.trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
    }

    /// False when the file already has the wanted name, or that name plus the number added because the name was taken.
    public static func needsRename(current: String, want: String) -> Bool {
        if current == want { return false }
        let stem = NSRegularExpression.escapedPattern(for: String(want.dropLast(3)))
        return current.range(of: "^\(stem) \\d+\\.md$", options: .regularExpression) == nil
    }

    public static func fileName(stamp: String, text: String) -> String {
        let t = title(from: text)
        return (t.isEmpty ? stamp : stamp + " " + t) + ".md"
    }
}
