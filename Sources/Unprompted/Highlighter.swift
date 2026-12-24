import AppKit
import UnpromptedCore

func dyn(_ light: Int, _ dark: Int) -> NSColor {
    func c(_ h: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
    }
    return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? c(dark) : c(light) }
}

enum Palette {
    static let background = dyn(0xFBFAF7, 0x17181A)
    static let text = dyn(0x2A2A28, 0xD8D7D2)
    static let muted = dyn(0x77756F, 0x93928D)
    static let dim = dyn(0xBAB7B0, 0x55565A)
    static let accent = dyn(0xFF5A36, 0xFF5A36)   // Natively Human Signal
    static let codeBackground = dyn(0xF0EEE8, 0x222326)
    static let mark = dyn(0xFBE9A6, 0x5A4A14)
}

/// Styles Markdown in place: the symbols stay in the text, dimmed, and the words take their look.
final class Highlighter: NSObject, NSTextStorageDelegate {
    var size: CGFloat = 16

    func font(bold: Bool = false, italic: Bool = false, size s: CGFloat? = nil) -> NSFont {
        let s = s ?? size
        let name = "IBMPlexMono" + (bold && italic ? "-BoldItalic" : bold ? "-Bold" : italic ? "-Italic" : "")
        if let f = NSFont(name: name, size: s) { return f }
        let f = NSFont.monospacedSystemFont(ofSize: s, weight: bold ? .bold : .regular)
        return italic ? NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask) : f
    }

    var base: [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.lineHeightMultiple = 1.35
        p.tabStops = []
        p.defaultTabInterval = cell * 4   // one Tab is one indent step, four characters wide
        return [.font: font(), .foregroundColor: Palette.text, .paragraphStyle: p]
    }

    /// Width of one character of the writing font.
    var cell: CGFloat { ("m" as NSString).size(withAttributes: [.font: font()]).width }

    /// Width of the writing column: 72 characters of the current font.
    var columnWidth: CGFloat { cell * 72 }

    /// The scheme of the link a "[[note]]" carries; the app opens that note itself.
    static let noteScheme = "unprompted-note"

    private static func rx(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.anchorsMatchLines]) }
    private static let fence = rx(#"^```[^\n]*\n[\s\S]*?^```[ \t]*$"#)
    private static let inlineCode = rx(#"`[^`\n]+`"#)
    private static let heading = rx(#"^(#{1,6})[ \t]+.*$"#)
    private static let bold = rx(#"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#)
    private static let italic = rx(#"(?<![\w*_])([*_])(?=[^\s*_])(.+?)(?<=[^\s*_])\1(?![\w*_])"#)
    private static let strike = rx(#"~~(?=\S)(.+?)(?<=\S)~~"#)
    private static let mark = rx(#"==(?=\S)(.+?)(?<=\S)=="#)
    private static let url = rx(#"https?://[^\s)\]]+"#)
    private static let link = rx(#"(!?\[)([^\]\n]+)(\]\()([^)\n]*)(\))"#)
    private static let wiki = rx(#"(\[\[)([^\]\n]+)(\]\])"#)
    private static let quote = rx(#"^[ \t]*(>)[ \t]?.*$"#)
    private static let list = rx(#"^[ \t]*([-*+]|\d+[.)])[ \t]+(\[[ xX]\][ \t]+)?"#)
    private static let doneTask = rx(#"^[ \t]*[-*+][ \t]+\[[xX]\][ \t]+(.*)$"#)
    private static let rule = rx(#"^(?:-{3,}|\*{3,}|_{3,})[ \t]*$"#)

    /// A link shows only its words: "[words](address)" reads as the underlined words, and "[[folder/note]]" as the note's name.
    /// The whole markup comes back while the selection is on the link, so it can still be edited.
    var selection = NSRange(location: 0, length: 0)
    private var links: [NSRange] = []      // every link that folds, as of the last highlight
    private var unfolded: [NSRange] = []   // the ones the selection was on
    private func touches(_ r: NSRange) -> Bool { selection.location <= NSMaxRange(r) && NSMaxRange(selection) >= r.location }

    /// Call when the selection moves: restyles only if that folds or unfolds a link.
    func selectionChanged(_ sel: NSRange, in st: NSTextStorage) {
        selection = sel
        guard links.filter(touches) != unfolded else { return }
        st.beginEditing(); highlight(st); st.endEditing()
    }

    func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength: Int) {
        if mask.contains(.editedCharacters) { highlight(storage) }
    }

    // shortcut: restyles the whole note on every edit, fine for thought-sized notes; restyle only the edited paragraphs if 20k-word notes ever lag
    func highlight(_ st: NSTextStorage) {
        let s = st.string
        let full = NSRange(location: 0, length: st.length)
        st.setAttributes(base, range: full)
        var code: [NSRange] = []
        links = []; unfolded = []
        /// Registers a link; returns true when its markup should be hidden (the selection is elsewhere).
        func folds(_ r: NSRange) -> Bool {
            links.append(r)
            if touches(r) { unfolded.append(r); return false }
            return true
        }
        func hide(_ r: NSRange) {
            guard r.length > 0 else { return }
            for k in [NSAttributedString.Key.link, .underlineStyle, .underlineColor] { st.removeAttribute(k, range: r) }
            st.addAttributes([.font: font(size: 0.01), .foregroundColor: NSColor.clear], range: r)
        }
        func free(_ r: NSRange) -> Bool { !code.contains { NSIntersectionRange($0, r).length > 0 } }
        func each(_ rx: NSRegularExpression, _ body: (NSTextCheckingResult) -> Void) {
            rx.enumerateMatches(in: s, range: full) { m, _, _ in if let m, free(m.range) { body(m) } }
        }
        func color(_ c: NSColor, _ r: NSRange) { st.addAttribute(.foregroundColor, value: c, range: r) }
        func ends(_ r: NSRange, _ n: Int) {
            color(Palette.dim, NSRange(location: r.location, length: n))
            color(Palette.dim, NSRange(location: NSMaxRange(r) - n, length: n))
        }
        func trait(bold: Bool = false, italic: Bool = false, _ r: NSRange) {
            st.enumerateAttribute(.font, in: r) { v, sub, _ in
                guard let f = v as? NSFont else { return }
                let t = NSFontManager.shared.traits(of: f)
                st.addAttribute(.font, value: font(bold: bold || t.contains(.boldFontMask),
                                                   italic: italic || t.contains(.italicFontMask), size: f.pointSize), range: sub)
            }
        }

        Self.fence.enumerateMatches(in: s, range: full) { m, _, _ in
            guard let m else { return }
            color(Palette.muted, m.range)
            code.append(m.range)
        }
        var spans: [NSRange] = []
        each(Self.inlineCode) { m in
            color(Palette.muted, m.range)
            st.addAttribute(.backgroundColor, value: Palette.codeBackground, range: m.range)
            ends(m.range, 1)
            spans.append(m.range)
        }
        code += spans

        let scales: [CGFloat] = [1.6, 1.3, 1.12, 1, 1, 1]
        each(Self.heading) { m in
            let level = m.range(at: 1).length
            st.addAttribute(.font, value: font(bold: true, size: (size * scales[level - 1]).rounded()), range: m.range)
            color(Palette.dim, m.range(at: 1))
        }
        // A wrapped list or quote line hangs under its own text, not under the marker.
        let ns = s as NSString
        func hang(_ prefix: NSRange) {
            let lead = ns.substring(with: prefix)
            let indent = String(lead.prefix(while: { $0 == " " || $0 == "\t" }))
            let p = (base[.paragraphStyle] as! NSParagraphStyle).mutableCopy() as! NSMutableParagraphStyle
            p.headIndent = CGFloat(Markdown.columns(indent) + lead.count - indent.count) * cell
            st.addAttribute(.paragraphStyle, value: p, range: ns.paragraphRange(for: prefix))
        }
        each(Self.quote) { m in
            color(Palette.muted, m.range)
            color(Palette.accent, m.range(at: 1))
            hang(NSRange(location: m.range.location, length: NSMaxRange(m.range(at: 1)) + 1 - m.range.location))
        }
        each(Self.list) { m in
            hang(m.range)
            color(Palette.accent, m.range(at: 1))
            if m.range(at: 2).location != NSNotFound { color(Palette.accent, m.range(at: 2)) }
        }
        each(Self.doneTask) { m in
            color(Palette.dim, m.range)
            st.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: m.range(at: 1))
        }
        each(Self.rule) { m in color(Palette.dim, m.range) }
        // Links can be clicked: a bare address opens itself, and the words of [words](address) open that address.
        func clickable(_ r: NSRange, _ address: String) {
            guard let u = URL(string: address), u.scheme != nil else { return }
            st.addAttributes([.link: u, .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: Palette.accent.withAlphaComponent(0.45)], range: r)
        }
        each(Self.url) { m in color(Palette.accent, m.range); clickable(m.range, ns.substring(with: m.range)) }
        each(Self.link) { m in
            for k in [NSAttributedString.Key.link, .underlineStyle, .underlineColor] { st.removeAttribute(k, range: m.range) }
            color(Palette.dim, m.range)
            color(Palette.accent, m.range(at: 2))
            clickable(m.range(at: 2), ns.substring(with: m.range(at: 4)))
            // Folded only once it has an address; an image "![alt](file)" always shows whole.
            if m.range(at: 4).length > 0, m.range(at: 1).length == 1, folds(m.range) {
                hide(m.range(at: 1)); hide(NSRange(location: m.range(at: 3).location, length: NSMaxRange(m.range) - m.range(at: 3).location))
            }
        }
        each(Self.wiki) { m in
            let inner = m.range(at: 2), target = ns.substring(with: inner)
            color(Palette.accent, inner)
            color(Palette.dim, m.range(at: 1)); color(Palette.dim, m.range(at: 3))
            // "[[folder/note|shown]]": the words after "|" if there are any, else the note's name without its folder.
            let name = (target.components(separatedBy: "|").first ?? target).components(separatedBy: "#").first ?? target
            var note = URLComponents(); note.scheme = Self.noteScheme; note.host = ""; note.path = "/" + name
            if let u = note.url, !name.isEmpty {
                st.addAttributes([.link: u, .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: Palette.accent.withAlphaComponent(0.45)], range: inner)
            }
            guard folds(m.range) else { return }
            let bar = (target as NSString).range(of: "|"), slash = (target as NSString).range(of: "/", options: .backwards)
            let cut = bar.location != NSNotFound && bar.location + 1 < inner.length ? bar.location + 1 : slash.location != NSNotFound && bar.location == NSNotFound && slash.location + 1 < inner.length ? slash.location + 1 : 0
            hide(m.range(at: 1)); hide(m.range(at: 3)); hide(NSRange(location: inner.location, length: cut))
        }
        each(Self.bold) { m in trait(bold: true, m.range); ends(m.range, 2) }
        each(Self.italic) { m in trait(italic: true, m.range); ends(m.range, 1) }
        each(Self.strike) { m in
            st.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: m.range(at: 1))
            ends(m.range, 2)
        }
        each(Self.mark) { m in
            st.addAttribute(.backgroundColor, value: Palette.mark, range: m.range(at: 1))
            ends(m.range, 2)
        }
    }
}
