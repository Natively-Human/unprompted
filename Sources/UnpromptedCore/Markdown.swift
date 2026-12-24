import Foundation

/// One replacement in the text, and the selection to set after it. Ranges are UTF-16, as NSTextView uses.
public struct Edit: Equatable {
    public var range: NSRange
    public var text: String
    public var select: NSRange
    public init(range: NSRange, text: String, select: NSRange) {
        self.range = range; self.text = text; self.select = select
    }
}

public enum LineKind: Equatable { case plain, heading(Int), bullet, numbered, task, quote }

public struct Line: Equatable {
    public var indent: String
    public var marker: String
    public var body: String
    public var kind: LineKind {
        let m = marker.trimmingCharacters(in: .whitespaces)
        guard let first = m.first else { return .plain }
        if first == "#" { return .heading(m.count) }
        if first == ">" { return .quote }
        if m.contains("[") { return .task }
        return first.isNumber ? .numbered : .bullet
    }
}

public enum Markdown {
    static let lineRx = try! NSRegularExpression(
        pattern: #"^([ \t]*)(#{1,6}[ \t]+|>[ \t]?|[-*+][ \t]+\[[ xX]\][ \t]+|[-*+][ \t]+|\d+[.)][ \t]+)?(.*)$"#,
        options: [.dotMatchesLineSeparators])

    public static func parse(_ line: String) -> Line {
        let ns = line as NSString
        guard let m = lineRx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else {
            return Line(indent: "", marker: "", body: line)
        }
        func g(_ i: Int) -> String { m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i)) }
        return Line(indent: g(1), marker: g(2), body: g(3))
    }

    // MARK: Inline wraps (bold, italic, strikethrough, highlight, code)

    public static func toggleWrap(_ text: String, _ sel: NSRange, marker: String) -> Edit {
        let ns = text as NSString
        let m = (marker as NSString).length
        func at(_ loc: Int) -> Bool {
            loc >= 0 && loc + m <= ns.length && ns.substring(with: NSRange(location: loc, length: m)) == marker
        }
        if sel.length == 0 {
            if at(sel.location) && at(sel.location - m) {       // an empty pair: take it back out
                return Edit(range: NSRange(location: sel.location - m, length: 2 * m), text: "",
                            select: NSRange(location: sel.location - m, length: 0))
            }
            let lineStart = ns.lineRange(for: sel).location
            let before = ns.substring(with: NSRange(location: lineStart, length: sel.location - lineStart))
            let opened = before.components(separatedBy: marker).count % 2 == 0   // an odd number of markers so far
            if at(sel.location) && opened {                     // at the marker that closes this span: step past it
                return Edit(range: NSRange(location: sel.location, length: 0), text: "",
                            select: NSRange(location: sel.location + m, length: 0))
            }
            return Edit(range: sel, text: marker + marker, select: NSRange(location: sel.location + m, length: 0))
        }
        let s = ns.substring(with: sel)
        if at(sel.location - m) && at(NSMaxRange(sel)) {
            return Edit(range: NSRange(location: sel.location - m, length: sel.length + 2 * m), text: s,
                        select: NSRange(location: sel.location - m, length: sel.length))
        }
        if sel.length >= 2 * m && s.hasPrefix(marker) && s.hasSuffix(marker) {
            let inner = (s as NSString).substring(with: NSRange(location: m, length: sel.length - 2 * m))
            return Edit(range: sel, text: inner, select: NSRange(location: sel.location, length: sel.length - 2 * m))
        }
        return Edit(range: sel, text: marker + s + marker, select: NSRange(location: sel.location + m, length: sel.length))
    }

    /// The web address in `s` when that is all it holds (http or https, no spaces), else nil.
    public static func url(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), t.hasPrefix("http://") || t.hasPrefix("https://"),
              t.count > 8, t.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        return t
    }

    /// Pasting a web address over selected words links those words: "[words](address)". Returns nil when a plain
    /// paste is right: nothing selected, the selection is itself an address, or it runs over more than one line.
    public static func pasteLink(_ text: String, _ sel: NSRange, clipboard: String?) -> Edit? {
        guard sel.length > 0, let address = url(clipboard) else { return nil }
        let s = (text as NSString).substring(with: sel)
        if url(s) != nil || s.contains("\n") { return nil }
        return link(text, sel, clipboardURL: address)
    }

    public static func link(_ text: String, _ sel: NSRange, clipboardURL: String? = nil) -> Edit {
        let s = (text as NSString).substring(with: sel)
        if s.hasPrefix("http://") || s.hasPrefix("https://") {
            return Edit(range: sel, text: "[](\(s))", select: NSRange(location: sel.location + 1, length: 0))
        }
        let label = (s as NSString).length
        if let url = clipboardURL {
            let out = "[\(s)](\(url))"
            let caret = label == 0 ? sel.location + 1 : sel.location + (out as NSString).length
            return Edit(range: sel, text: out, select: NSRange(location: caret, length: 0))
        }
        let caret = label == 0 ? sel.location + 1 : sel.location + label + 3
        return Edit(range: sel, text: "[\(s)]()", select: NSRange(location: caret, length: 0))
    }

    public static func codeBlock(_ text: String, _ sel: NSRange) -> Edit {
        let ns = text as NSString
        let s = ns.substring(with: sel)
        let before = sel.location > 0 && ns.character(at: sel.location - 1) != 10 ? "\n" : ""
        let after = NSMaxRange(sel) < ns.length && ns.character(at: NSMaxRange(sel)) != 10 ? "\n" : ""
        let open = before + "```\n"
        let start = sel.location + (open as NSString).length
        return Edit(range: sel, text: open + s + "\n```" + after, select: NSRange(location: start, length: sel.length))
    }

    public static func divider(_ text: String, _ sel: NSRange) -> Edit {
        let ns = text as NSString
        let before = sel.location > 0 && ns.character(at: sel.location - 1) != 10 ? "\n" : ""
        let out = before + "---\n"
        return Edit(range: sel, text: out, select: NSRange(location: sel.location + (out as NSString).length, length: 0))
    }

    // MARK: Line kinds (headings, lists, tasks, quotes)

    /// Rewrites every line the selection touches. A lone caret keeps its place in the line's text.
    static func mapLines(_ text: String, _ sel: NSRange, _ f: ([Line]) -> [String]) -> Edit {
        let ns = text as NSString
        let lr = ns.lineRange(for: sel)
        var block = ns.substring(with: lr)
        let hadNewline = block.hasSuffix("\n")
        if hadNewline { block.removeLast() }
        let lines = block.components(separatedBy: "\n")
        let out = f(lines.map(parse)).joined(separator: "\n")
        let outLen = (out as NSString).length
        let select: NSRange
        if sel.length == 0 && lines.count == 1 {
            let fromEnd = lr.location + (block as NSString).length - sel.location
            select = NSRange(location: lr.location + max(0, outLen - fromEnd), length: 0)
        } else {
            select = NSRange(location: lr.location, length: outLen)
        }
        return Edit(range: lr, text: out + (hadNewline ? "\n" : ""), select: select)
    }

    static func marker(for kind: LineKind, index: Int) -> String {
        switch kind {
        case .plain: return ""
        case .heading(let n): return String(repeating: "#", count: n) + " "
        case .bullet: return "- "
        case .numbered: return "\(index + 1). "
        case .task: return "- [ ] "
        case .quote: return "> "
        }
    }

    /// Sets the kind on the selected lines; lines already of that kind go back to plain.
    public static func setKind(_ text: String, _ sel: NSRange, _ kind: LineKind) -> Edit {
        mapLines(text, sel) { lines in
            let many = lines.count > 1
            let live = lines.filter { !many || !$0.body.isEmpty }
            let off = !live.isEmpty && live.allSatisfy { $0.kind == kind }
            var n = 0
            return lines.map { l in
                if many && l.body.isEmpty && l.marker.isEmpty { return l.indent }
                defer { n += 1 }
                return l.indent + (off ? "" : marker(for: kind, index: n)) + l.body
            }
        }
    }

    /// Steps the selected lines through open task, done task, no marker. Mixed lines all become open tasks first.
    public static func cycleTask(_ text: String, _ sel: NSRange) -> Edit {
        mapLines(text, sel) { lines in
            let many = lines.count > 1
            func skip(_ l: Line) -> Bool { many && l.body.isEmpty && l.marker.isEmpty }
            let live = lines.filter { !skip($0) }
            func all(_ box: String) -> Bool {
                !live.isEmpty && live.allSatisfy { $0.kind == .task && $0.marker.lowercased().contains(box) }
            }
            let next = all("[ ]") ? "- [x] " : all("[x]") ? "" : "- [ ] "
            return lines.map { skip($0) ? $0.indent : $0.indent + next + $0.body }
        }
    }

    public static func toggleTaskDone(_ text: String, _ sel: NSRange) -> Edit {
        mapLines(text, sel) { lines in
            lines.map { l in
                guard l.kind == .task else { return l.indent + "- [ ] " + l.body }
                let m = l.marker.contains("[ ]") ? l.marker.replacingOccurrences(of: "[ ]", with: "[x]")
                    : l.marker.replacingOccurrences(of: "[x]", with: "[ ]").replacingOccurrences(of: "[X]", with: "[ ]")
                return l.indent + m + l.body
            }
        }
    }

    public static func indent(_ text: String, _ sel: NSRange, outdent: Bool) -> Edit {
        mapLines(text, sel) { lines in
            lines.map { l in
                let rest = l.marker + l.body
                if !outdent { return "\t" + l.indent + rest }
                if l.indent.hasPrefix("\t") { return String(l.indent.dropFirst()) + rest }
                return String(l.indent.dropFirst(min(4, l.indent.count))) + rest
            }
        }
    }

    /// Width of an indent in character cells: a tab runs to the next multiple of 4.
    public static func columns(_ indent: String) -> Int {
        indent.reduce(0) { $1 == "\t" ? ($0 / 4 + 1) * 4 : $0 + 1 }
    }

    /// Renumbers the list around the caret so every level counts 1, 2, 3 from its first item.
    /// The top level keeps its own starting number; a deeper level always starts at 1.
    /// Returns nil when the caret is not in a list or the numbers are already right.
    public static func renumber(_ text: String, _ sel: NSRange) -> Edit? {
        let ns = text as NSString
        func lineRange(_ loc: Int) -> NSRange { ns.lineRange(for: NSRange(location: loc, length: 0)) }
        func body(_ r: NSRange) -> String {
            var t = ns.substring(with: r)
            if t.hasSuffix("\n") { t.removeLast() }
            return t
        }
        func isList(_ r: NSRange) -> Bool {
            let k = parse(body(r)).kind
            return k == .bullet || k == .numbered || k == .task
        }
        var first = lineRange(sel.location)
        guard isList(first) else { return nil }
        var last = first
        while first.location > 0, case let p = lineRange(first.location - 1), isList(p) { first = p }
        while NSMaxRange(last) < ns.length, case let n = lineRange(NSMaxRange(last)), n.length > 0, isList(n) { last = n }

        // Split the block into lines, remembering where each one starts.
        var starts: [Int] = [], lines: [String] = []
        var at = first.location
        while at < NSMaxRange(last) {
            let r = lineRange(at)
            starts.append(r.location); lines.append(body(r))
            at = NSMaxRange(r)
        }
        var counters: [(width: Int, next: Int)] = []
        var out: [String] = []
        for (i, text) in lines.enumerated() {
            let l = parse(text)
            let w = columns(l.indent)
            while let top = counters.last, top.width > w { counters.removeLast() }
            guard l.kind == .numbered else {
                if counters.last?.width == w { counters.removeLast() }   // a bullet ends the numbering at its level
                out.append(text); continue
            }
            let own = Int(l.marker.prefix(while: \.isNumber)) ?? 1
            let n: Int
            if let top = counters.last, top.width == w {
                n = top.next
                counters[counters.count - 1].next += 1
            } else {
                n = counters.isEmpty && i == 0 ? own : 1
                counters.append((w, n + 1))
            }
            out.append(l.indent + "\(n)" + l.marker.drop(while: \.isNumber) + l.body)
        }
        guard out != lines else { return nil }

        // A position keeps its distance from the end of its line, so the caret stays on the same word.
        var newStarts: [Int] = [], run = first.location
        for o in out { newStarts.append(run); run += (o as NSString).length + 1 }
        func moved(_ pos: Int) -> Int {
            guard let i = starts.lastIndex(where: { $0 <= pos }), i < lines.count else { return pos }
            let fromEnd = starts[i] + (lines[i] as NSString).length - pos
            return newStarts[i] + max(0, (out[i] as NSString).length - max(0, fromEnd))
        }
        let a = moved(sel.location), b = moved(NSMaxRange(sel))
        let tail = ns.substring(with: last).hasSuffix("\n") ? "\n" : ""
        return Edit(range: NSRange(location: first.location, length: NSMaxRange(last) - first.location),
                    text: out.joined(separator: "\n") + tail, select: NSRange(location: a, length: b - a))
    }

    public static func isListLine(_ text: String, _ caret: Int) -> Bool {
        let ns = text as NSString
        let kind = parse(ns.substring(with: ns.lineRange(for: NSRange(location: caret, length: 0)))).kind
        return kind == .bullet || kind == .numbered || kind == .task
    }

    /// Return inside a list, task or quote: carries the marker to the next line, or ends the list on an empty item.
    public static func continueList(_ text: String, _ caret: Int) -> Edit? {
        let ns = text as NSString
        let lr = ns.lineRange(for: NSRange(location: caret, length: 0))
        var line = ns.substring(with: lr)
        if line.hasSuffix("\n") { line.removeLast() }
        let l = parse(line)
        let kind = l.kind
        guard kind == .bullet || kind == .numbered || kind == .task || kind == .quote else { return nil }
        let prefix = ((l.indent + l.marker) as NSString).length
        guard caret - lr.location >= prefix else { return nil }
        if l.body.trimmingCharacters(in: .whitespaces).isEmpty {
            return Edit(range: NSRange(location: lr.location, length: (line as NSString).length), text: "",
                        select: NSRange(location: lr.location, length: 0))
        }
        var next = l.marker
        if kind == .numbered, let n = Int(l.marker.prefix(while: \.isNumber)) {
            next = "\(n + 1)" + l.marker.drop(while: \.isNumber)
        } else if kind == .task {
            next = next.replacingOccurrences(of: "[x]", with: "[ ]").replacingOccurrences(of: "[X]", with: "[ ]")
        }
        let out = "\n" + l.indent + next
        return Edit(range: NSRange(location: caret, length: 0), text: out,
                    select: NSRange(location: caret + (out as NSString).length, length: 0))
    }
}
