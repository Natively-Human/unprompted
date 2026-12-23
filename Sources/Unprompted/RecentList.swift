import AppKit

struct RecentNote {
    let url: URL
    let title: String
    let when: String
}

/// The list ⌃2 opens: the most recently changed notes, newest first.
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
