import AppKit

/// The screen the global hotkey opens: 1 resumes the last note, 2 starts a new one, J opens today's journal.
/// It covers the note, so nothing but the choice is on screen. Return and Escape also resume.
final class Chooser: NSView {
    enum Pick { case resume, new, journal }
    var onPick: ((Pick) -> Void)?

    /// `lastTitle` is nil when there is no note to resume; that row is then left out.
    init(lastTitle: String?, journalDate: String, highlighter: Highlighter) {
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
        let new = row("2", "Start a new note")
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
        setAccessibilityLabel("Press 1 to resume the last note, 2 to start a new note, J for today\u{2019}s journal")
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
        case "2": onPick?(.new)
        case "j", "J": onPick?(.journal)
        default: break   // any other key waits for a choice
        }
    }

    override func mouseDown(with event: NSEvent) {}   // clicks do not reach the note underneath
}
