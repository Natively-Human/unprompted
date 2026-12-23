import AppKit

/// The screen the global hotkey opens: 1 resumes the last note, 2 lists recent notes, N starts a new one, J opens today's journal.
/// It covers the note, so nothing but the choice is on screen. Return and Escape also resume.
final class Chooser: NSView {
    enum Pick { case resume, recent, new, journal }
    var onPick: ((Pick) -> Void)?
    private let hasNotes: Bool   // with no saved notes the "2" row is left out

    /// `lastTitle` is nil when there is no note to resume; that row is then left out.
    init(lastTitle: String?, hasNotes: Bool, journalDate: String, highlighter: Highlighter) {
        self.hasNotes = hasNotes
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
        let size = min(26, max(18, highlighter.size + 2))   // follows the text size, but stays a compact menu at very large sizes
        let cell = ("m" as NSString).size(withAttributes: [.font: highlighter.font(size: size)]).width
        func row(_ key: String, _ text: String) -> NSTextField {
            let s = NSMutableAttributedString(string: key, attributes: [.font: highlighter.font(bold: true, size: size), .foregroundColor: Palette.accent])
            s.append(NSAttributedString(string: "   " + text, attributes: [.font: highlighter.font(size: size), .foregroundColor: Palette.text]))
            return NSTextField(labelWithAttributedString: s)
        }
        // Indented with the rows' own font, so the grey line starts exactly under the row's words.
        func detail(_ text: String) -> NSTextField {
            let cut = NSMutableParagraphStyle()
            cut.lineBreakMode = .byTruncatingTail   // a long title is cut with an ellipsis, never wrapped
            let s = NSMutableAttributedString(string: "    ", attributes: [.font: highlighter.font(size: size)])
            s.append(NSAttributedString(string: text, attributes: [.font: highlighter.font(size: size - 3), .foregroundColor: Palette.muted]))
            s.addAttribute(.paragraphStyle, value: cut, range: NSRange(location: 0, length: s.length))
            let f = NSTextField(labelWithAttributedString: s)
            f.maximumNumberOfLines = 1
            f.lineBreakMode = .byTruncatingTail
            f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            return f
        }
        var views: [NSView] = [], groupEnds: [NSView] = []
        if let lastTitle {
            let d = detail(lastTitle.isEmpty ? "Untitled" : lastTitle)
            views += [row("1", "Resume last note"), d]; groupEnds.append(d)
        }
        if hasNotes {
            let recent = row("2", "Recent notes")
            views.append(recent); groupEnds.append(recent)
        }
        let new = row("N", "Start a new note")
        let day = detail(journalDate)
        views += [new, row("J", "Journal"), day]; groupEnds.append(new)

        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        for v in groupEnds { stack.setCustomSpacing(28, after: v) }
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -80),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: cell * 50),   // room for a 46-character title
        ])
        setAccessibilityLabel("Press 1 to resume the last note, 2 for recent notes, N to start a new note, J for today\u{2019}s journal")
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        Palette.background.setFill()
        bounds.fill()
    }

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers {
        case "1", "\r", "\u{1B}": onPick?(.resume)
        case "2": if hasNotes { onPick?(.recent) }
        case "n", "N": onPick?(.new)
        case "j", "J": onPick?(.journal)
        default: break   // any other key waits for a choice
        }
    }

    override func mouseDown(with event: NSEvent) {}   // clicks do not reach the note underneath
}

struct RecentNote {
    let url: URL
    let title: String
    let when: String
}

/// The list "2" opens from the chooser: the most recently changed notes, newest first.
/// Up and Down move, Return opens, Escape goes back. It draws itself, so a key press repaints only two rows.
final class RecentList: NSView {
    var onOpen: ((URL) -> Void)?
    var onBack: (() -> Void)?
    let notes: [RecentNote]
    private(set) var selected = 0
    private let font: NSFont, small: NSFont, rowHeight: CGFloat, cell: CGFloat
    private let pad: CGFloat = 12, inset: CGFloat = 14

    init(notes: [RecentNote], highlighter: Highlighter) {
        self.notes = notes
        let size = min(22, max(15, highlighter.size))
        font = highlighter.font(size: size)
        small = highlighter.font(size: size - 3)
        cell = ("m" as NSString).size(withAttributes: [.font: font]).width
        rowHeight = ceil(NSLayoutManager().defaultLineHeight(for: font)) + 18
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
        setAccessibilityRole(.list)
        setAccessibilityLabel("Recent notes. Up and Down choose, Return opens, Escape goes back")
        setAccessibilityValue(notes.first?.title)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    private var panel: NSRect {
        let w = min(cell * 58, bounds.width - 80)
        let h = pad * 2 + rowHeight * CGFloat(notes.count + 2)   // a heading row above the notes and a key row below
        return NSRect(x: ((bounds.width - w) / 2).rounded(), y: ((bounds.height - h) / 2).rounded(), width: w, height: h)
    }

    private func rowRect(_ i: Int) -> NSRect {
        let p = panel
        return NSRect(x: p.minX + pad, y: p.minY + pad + rowHeight * CGFloat(i + 1), width: p.width - pad * 2, height: rowHeight)
    }

    private func put(_ s: String, _ f: NSFont, _ color: NSColor, in r: NSRect, right: Bool = false) -> CGFloat {
        let cut = NSMutableParagraphStyle()
        cut.lineBreakMode = .byTruncatingTail
        let a = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: color, .paragraphStyle: cut])
        let size = a.size()
        let w = min(ceil(size.width), r.width)
        a.draw(with: NSRect(x: right ? r.maxX - w : r.minX, y: r.midY - size.height / 2, width: w, height: size.height),
               options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        return w
    }

    override func draw(_ dirtyRect: NSRect) {
        Palette.background.setFill()
        bounds.fill()
        let p = panel
        let box = NSBezierPath(roundedRect: p.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        Palette.codeBackground.setFill(); box.fill()
        Palette.dim.withAlphaComponent(0.6).setStroke(); box.lineWidth = 1; box.stroke()
        let head = NSRect(x: p.minX + pad + inset, y: p.minY + pad, width: p.width - (pad + inset) * 2, height: rowHeight)
        _ = put("Recent notes", small, Palette.muted, in: head)
        for (i, n) in notes.enumerated() {
            let r = rowRect(i)
            guard r.intersects(dirtyRect) else { continue }
            if i == selected {
                Palette.accent.withAlphaComponent(0.16).setFill()
                NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
            }
            let inner = r.insetBy(dx: inset, dy: 0)
            let dateWidth = put(n.when, small, Palette.muted, in: inner, right: true)
            _ = put(n.title, font, Palette.text, in: NSRect(x: inner.minX, y: inner.minY, width: inner.width - dateWidth - 24, height: inner.height))
        }
        let foot = head.offsetBy(dx: 0, dy: rowHeight * CGFloat(notes.count + 1))
        _ = put("\u{2191} \u{2193} choose     return open     esc back", small, Palette.muted, in: foot)
    }

    private func move(_ by: Int) {
        let to = max(0, min(notes.count - 1, selected + by))
        guard to != selected else { return }
        let was = selected
        selected = to
        setNeedsDisplay(rowRect(was)); setNeedsDisplay(rowRect(to))
        setAccessibilityValue(notes[to].title)
        NSAccessibility.post(element: self, notification: .valueChanged)
    }

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers {
        case "\u{F700}": move(-1)   // Up
        case "\u{F701}": move(1)    // Down
        case "\r": if notes.indices.contains(selected) { onOpen?(notes[selected].url) }
        case "\u{1B}": onBack?()
        default: break
        }
    }

    override func mouseDown(with event: NSEvent) {}   // clicks do not reach the note underneath
}
