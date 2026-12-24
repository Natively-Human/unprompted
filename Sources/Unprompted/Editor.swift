import AppKit
import QuartzCore
import UnpromptedCore

final class Editor: NSTextView {
    var columnWidth: CGFloat = 720 { didSet { centerColumn() } }

    static func make(highlighter: Highlighter) -> (NSScrollView, Editor) {
        let storage = NSTextStorage()
        storage.delegate = highlighter
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)

        let tv = Editor(frame: .zero, textContainer: container)
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.isRichText = false
        tv.allowsUndo = true
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.drawsBackground = false
        tv.insertionPointColor = .clear   // the system caret is a hairline as tall as the whole line; Unprompted draws its own (see Caret)
        tv.addSubview(tv.caret)
        tv.linkTextAttributes = [.cursor: NSCursor.pointingHand]   // the highlighter colors and underlines links
        tv.selectedTextAttributes = [.backgroundColor: Palette.accent.withAlphaComponent(0.22)]
        // Markdown is typed literally: no curly quotes, dash swaps or autocorrect, and no red squiggles by default.
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.inlinePredictionType = .no   // no grey suggested words while typing
        tv.typingAttributes = highlighter.base
        tv.columnWidth = highlighter.columnWidth

        let scroll = NSScrollView()
        scroll.drawsBackground = true
        scroll.backgroundColor = Palette.background
        scroll.hasVerticalScroller = false
        scroll.documentView = tv
        return (scroll, tv)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        centerColumn()
    }

    /// Side margins center the 72-character column. Top and bottom margins are half the window,
    /// so the first and the last line can both sit in the vertical middle.
    private func centerColumn() {
        let side = max(28, ((frame.width - columnWidth) / 2).rounded(.down))
        let visible = enclosingScrollView?.contentSize.height ?? 0
        let font = typingAttributes[.font] as? NSFont ?? .monospacedSystemFont(ofSize: 16, weight: .regular)
        let line = (layoutManager?.defaultLineHeight(for: font) ?? 20) * 1.35
        let inset = NSSize(width: side, height: max(84, ((visible - line) / 2).rounded(.down)))
        if textContainerInset != inset {
            textContainerInset = inset
            centerCaret(animated: false)
        }
    }

    // MARK: Hints on a blank note

    /// Shortcut and what it does, shown faded under the cursor until the first character is typed.
    var hints: [(keys: String, what: String)] = [] { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !hasMarkedText(), !hints.isEmpty, let line = caretLineRect, let container = textContainer else { return }
        let typing = typingAttributes[.font] as? NSFont ?? .monospacedSystemFont(ofSize: 16, weight: .regular)
        // Never larger than the default size, so the whole list still fits under the cursor when the text is zoomed in.
        let font = typing.pointSize > 16 ? (NSFont(descriptor: typing.fontDescriptor, size: 16) ?? typing) : typing
        let rowHeight = line.height * font.pointSize / typing.pointSize
        let pad = (hints.map(\.keys.count).max() ?? 0) + 3
        var y = line.maxY + rowHeight   // one empty line between the cursor and the hints
        for h in hints {
            let row = NSMutableAttributedString(string: h.keys.padding(toLength: pad, withPad: " ", startingAt: 0),
                                                attributes: [.font: font, .foregroundColor: Palette.muted.withAlphaComponent(0.7)])
            row.append(NSAttributedString(string: h.what, attributes: [.font: font, .foregroundColor: Palette.dim]))
            row.draw(at: NSPoint(x: line.minX + container.lineFragmentPadding, y: y + (rowHeight - font.ascender + font.descender) / 2))
            y += rowHeight
        }
    }

    // MARK: Caret

    /// The typing indicator: as tall as the letters and an eighth of the font size wide, so it grows with the text.
    let caret = Caret()

    /// Puts the caret at the insertion point. `moved` restarts the blink so it stays solid while typing.
    func placeCaret(moved: Bool = false, focused: Bool? = nil) {
        guard let lm = layoutManager, let storage = textStorage, let container = textContainer else { return }
        let sel = selectedRange(), at = sel.location
        let font = typingAttributes[.font] as? NSFont ?? .monospacedSystemFont(ofSize: 16, weight: .regular)
        var line = lm.extraLineFragmentRect, x = lm.extraLineFragmentUsedRect.minX + container.lineFragmentPadding
        if at < storage.length {
            let g = lm.glyphIndexForCharacter(at: at)
            line = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
            x = line.minX + lm.location(forGlyphAt: g).x
        } else if line.height == 0, storage.length > 0 {   // end of a text that does not end in a return
            let g = lm.glyphIndexForCharacter(at: storage.length - 1)
            line = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
            x = lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: container).maxX
        } else if line.height == 0 {   // an empty note
            line = NSRect(x: 0, y: 0, width: 0, height: lm.defaultLineHeight(for: font) * 1.35)
        }
        let w = max(2, (font.pointSize / 8).rounded()), h = (font.ascender - font.descender).rounded()
        // The extra line height sits above the letters, so the caret hangs from the bottom of the line.
        let frame = NSRect(x: (textContainerOrigin.x + x).rounded(), y: (textContainerOrigin.y + line.maxY - h).rounded(), width: w, height: h)
        if caret.frame != frame { caret.frame = frame; caret.needsDisplay = true }
        caret.isHidden = sel.length > 0 || !(focused ?? (window?.firstResponder === self))
        if moved { caret.blink() }
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        placeCaret(moved: true)
    }

    override func didChangeText() {
        super.didChangeText()
        if (string as NSString).length <= 1 { needsDisplay = true }   // the hints leave with the first character and return with an empty page
        placeCaret(moved: true)
    }

    /// Catches everything else that moves the line under the caret: a new text size, a resize, a re-wrap.
    override func viewWillDraw() {
        super.viewWillDraw()
        placeCaret()
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { placeCaret(moved: true, focused: true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { placeCaret(focused: false) }
        return ok
    }

    // MARK: Typewriter scrolling

    /// The line being written, in this view's coordinates.
    var caretLineRect: NSRect? {
        guard let lm = layoutManager, let storage = textStorage else { return nil }
        let at = NSMaxRange(selectedRange())
        var rect = lm.extraLineFragmentRect   // the empty last line, when the text is empty or ends in a return
        if at < storage.length || rect.height == 0 {
            guard storage.length > 0 else { return nil }
            rect = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: min(at, storage.length - 1)), effectiveRange: nil)
        }
        return rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }

    /// Scrolls so the line being written sits in the vertical middle of the window.
    func centerCaret(animated: Bool) {
        guard let scroll = enclosingScrollView, let line = caretLineRect else { return }
        let clip = scroll.contentView
        let top = max(0, min(line.midY - clip.bounds.height / 2, frame.height - clip.bounds.height)).rounded()
        guard abs(top - clip.bounds.origin.y) >= 1 else { return }
        let target = NSPoint(x: clip.bounds.origin.x, y: top)
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)   // a glide to the new line, no bounce
                clip.animator().setBoundsOrigin(target)
            }
        } else {
            clip.setBoundsOrigin(target)
        }
        scroll.reflectScrolledClipView(clip)
    }

    /// AppKit calls this after typing, arrow keys and Find. The plain version only nudges the caret into view;
    /// this one keeps its line centered. Scrolling by hand is left alone until the next keystroke.
    override func scrollRangeToVisible(_ range: NSRange) {
        if mouseIsDown { return }   // centering under a held mouse slides the text and the click turns into a selection
        centerCaret(animated: window?.isVisible == true)
    }

    private var mouseIsDown = false

    /// A click in the empty space under the note puts the cursor at the end of the last line, empty or not.
    /// Any other click is centered only once the mouse is up.
    override func mouseDown(with event: NSEvent) {
        let y = convert(event.locationInWindow, from: nil).y
        if let lm = layoutManager, let container = textContainer, y > textContainerOrigin.y + lm.usedRect(for: container).maxY {
            window?.makeFirstResponder(self)
            let end = NSRange(location: (string as NSString).length, length: 0)
            setSelectedRange(end)
            scrollRangeToVisible(end)
            return
        }
        mouseIsDown = true
        super.mouseDown(with: event)
        mouseIsDown = false
        centerCaret(animated: window?.isVisible == true)
    }

    /// Applies one edit as a single undo step.
    func apply(_ e: Edit) {
        if e.range.length > 0 || !e.text.isEmpty {
            guard shouldChangeText(in: e.range, replacementString: e.text) else { return }
            replaceCharacters(in: e.range, with: e.text)
            didChangeText()
        }
        setSelectedRange(e.select)
        scrollRangeToVisible(e.select)
    }

    /// Runs one editing command, then puts the list numbers around the caret back in order (same undo step).
    func run(_ f: (String, NSRange) -> Edit?) {
        if let e = f(string, selectedRange()) { apply(e) }
        if let e = Markdown.renumber(string, selectedRange()) { apply(e) }
    }

    var pasteboard = NSPasteboard.general

    /// Pasting a web address over selected words links those words; any other paste is the plain one.
    override func paste(_ sender: Any?) {
        if let e = Markdown.pasteLink(string, selectedRange(), clipboard: pasteboard.string(forType: .string)) { apply(e) } else { super.paste(sender) }
    }

    /// Typing ' or " over a selection wraps it in that character and keeps the words selected, as a code editor does.
    override func insertText(_ string: Any, replacementRange: NSRange) {
        let sel = selectedRange()
        if let q = string as? String, q == "'" || q == "\"", sel.length > 0, !hasMarkedText() {
            let inner = (self.string as NSString).substring(with: sel)
            apply(Edit(range: sel, text: q + inner + q, select: NSRange(location: sel.location + 1, length: sel.length)))
        } else {
            super.insertText(string, replacementRange: replacementRange)
        }
    }

    override func insertNewline(_ sender: Any?) {
        let sel = selectedRange()
        if sel.length == 0, Markdown.continueList(string, sel.location) != nil {
            run { Markdown.continueList($0, $1.location) }
        } else {
            super.insertNewline(sender)
        }
    }

    private func indents() -> Bool {
        let sel = selectedRange()
        return (string as NSString).substring(with: sel).contains("\n") || Markdown.isListLine(string, sel.location)
    }

    override func insertTab(_ sender: Any?) {
        if indents() { run { Markdown.indent($0, $1, outdent: false) } } else { super.insertTab(sender) }
    }

    override func insertBacktab(_ sender: Any?) {
        run { Markdown.indent($0, $1, outdent: true) }
    }
}

/// The typing indicator, drawn by Unprompted so its size follows the text size.
final class Caret: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // clicks go through to the text

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        Palette.accent.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.width / 2, yRadius: bounds.width / 2).fill()
    }

    /// Solid for half a second after any typing or movement, then on and off.
    func blink() {
        let a = CAKeyframeAnimation(keyPath: "opacity")
        a.values = [1, 1, 0, 0]
        a.keyTimes = [0, 0.5, 0.5, 1]
        a.calculationMode = .discrete
        a.duration = 1.1
        a.repeatCount = .infinity
        layer?.add(a, forKey: "blink")
    }
}
