import AppKit
import Darwin
import Carbon.HIToolbox
import UnpromptedCore
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSTextViewDelegate {
    var window: NSWindow!
    var editor: Editor!
    let highlighter = Highlighter()
    let defaults = UserDefaults.standard
    let fm = FileManager.default

    var currentURL: URL?
    /// Timestamp the note's file name starts with; nil for a file Unprompted did not name, which is never renamed.
    var stamp: String? = NoteNaming.stamp(Date())
    var dirty = false
    var saveTimer: Timer?
    var saveFailed = false
    var hotKeyOK = false
    let updater = Updater()
    var customHotKey = false
    /// True once the note was typed in since it was opened; only then may its file be renamed.
    var edited = false
    /// The self-test sets this so a message never blocks it; `lastTold` keeps what would have been shown.
    var quiet = false
    var lastTold = ""

    func tell(_ title: String, _ info: String) {
        lastTold = title
        guard !quiet else { return }
        let a = NSAlert()
        a.messageText = title
        a.informativeText = info
        a.runModal()
    }
    /// The file's change time right after Unprompted last read or wrote it; a different time on disk means someone else changed it.
    var lastWrite: Date?

    /// Test and screenshot runs (--snapshot) never read or write the real settings: their notes folder
    /// comes from "-notesDir <folder>" on the command line, and nothing they change is remembered.
    let testRun = CommandLine.arguments.contains("--snapshot")
    let testDir: URL? = {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "-notesDir"), a.count > i + 1 else { return nil }
        return URL(fileURLWithPath: a[i + 1])
    }()

    func remember(_ value: Any, _ key: String) {
        if !testRun { defaults.set(value, forKey: key) }
    }

    var notesDir: URL {
        if testRun, let testDir { return testDir }
        if let p = defaults.string(forKey: "notesDir") { return URL(fileURLWithPath: p) }
        return fm.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Unprompted")
    }

    // MARK: Launch

    /// Built here, not in didFinishLaunching: macOS can deliver a file to open before that runs.
    func applicationWillFinishLaunching(_ note: Notification) {
        defaults.register(defaults: ["fontSize": 16])
        highlighter.size = testRun ? 16 : CGFloat(defaults.double(forKey: "fontSize"))   // tests and screenshots never depend on the real setting

        let (scroll, tv) = Editor.make(highlighter: highlighter)
        editor = tv
        editor.delegate = self
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 760),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = Palette.background
        window.collectionBehavior = [.fullScreenPrimary]
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 980, height: 760))   // holds the editor, and the recent notes list on top of it
        scroll.frame = content.bounds
        scroll.autoresizingMask = [.width, .height]
        content.addSubview(scroll)
        window.contentView = content
        window.center()
        NSApp.mainMenu = buildMenu()
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        // shortcut: the hotkey is ⌃⌥⇧W unless the hotKeyCode / hotKeyModifiers defaults are set by hand; add a recorder if it ever needs changing often
        let code = defaults.object(forKey: "hotKeyCode") as? Int ?? kVK_ANSI_W
        let mods = defaults.object(forKey: "hotKeyModifiers") as? Int ?? (controlKey | optionKey | shiftKey)
        customHotKey = code != kVK_ANSI_W || mods != (controlKey | optionKey | shiftKey)
        hotKeyOK = HotKey.register(keyCode: UInt32(code), modifiers: UInt32(mods)) { [weak self] in self?.summon() }

        refreshHints()
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), args.count > i + 2 {
            if args[i + 1] == "update" {   // the updater against the live release, on this copy: prints the outcome and quits
                updater.mayInstall = { true }
                updater.report = { print("UPDATE: \($0)"); exit($0 == "updated" ? 0 : 1) }
                updater.check()
                return
            }
            snapshot(mode: args[i + 1], to: args[i + 2], dark: args.contains("--dark"))
            exit(0)
        }

        window.setFrameAutosaveName("main")
        window.makeFirstResponder(editor)
        // Restarted by its own update: stays in the background, as it was, until the hotkey or the Dock brings it forward.
        if !args.contains("--updated") {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        updater.mayInstall = { [unowned self] in
            guard !NSApp.isActive, NSApp.modalWindow == nil else { return false }
            save()
            return !dirty
        }
        updater.start()
        if !hotKeyOK {
            tell("The global hotkey is taken by another app.",
                 "⌃⌥⇧W did not register, so it will not open Unprompted. Free it in the other app (BetterTouchTool, for example) and reopen Unprompted.")
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let u = urls.first { load(u) }
        window?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        return true
    }

    func applicationWillResignActive(_ note: Notification) { save() }
    func applicationDidResignActive(_ note: Notification) { updater.installIfIdle() }   // an update that was waiting for the writing to stop
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        saveFailed = false   // show the reason again
        save()
        guard dirty else { return .terminateNow }
        let a = NSAlert()
        a.messageText = "This note is not saved."
        a.informativeText = "Quitting now loses it. Keep writing to copy it out or choose another folder with ⌘,."
        a.addButton(withTitle: "Keep Writing")
        a.addButton(withTitle: "Quit and Lose This Note")
        return a.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }

    func applicationDidBecomeActive(_ note: Notification) {
        // Picks up edits made elsewhere (Obsidian, sync) while there is nothing unsaved here.
        guard let url = currentURL, !dirty else { return }
        guard let disk = try? String(contentsOf: url, encoding: .utf8) else {
            if !fm.fileExists(atPath: url.path) { blank() }   // moved or renamed elsewhere: that copy is the note now
            return
        }
        if disk != editor.string { show(disk) }
        lastWrite = modified(url)
    }

    /// The global hotkey: the last note, fullscreen, and every other app hidden.
    func summon() {
        if NSApp.modalWindow != nil { NSApp.activate(ignoringOtherApps: true); return }   // a panel or alert is up: just come forward
        save()
        resumeLast(nil)
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        NSApp.hideOtherApplications(nil)
        if !window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
    }

    // MARK: Last note and recent notes

    /// ⌃1 and the hotkey: stays on the note in the window if it has text, else opens the most recently changed one in the folder.
    @objc func resumeLast(_ sender: Any?) {
        dismissRecent()
        guard editor.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let url = recentNotes(1).first?.url else { return }
        load(url)
    }

    var recent: RecentList?

    /// The most recently changed notes, newest first. One folder read: a note Unprompted named takes its title from the file name; only other files are read, for their first line.
    func recentNotes(_ limit: Int = 10) -> [RecentNote] {
        let key = URLResourceKey.contentModificationDateKey
        let all = ((try? fm.contentsOfDirectory(at: notesDir, includingPropertiesForKeys: [key])) ?? [])
            .filter { $0.pathExtension.lowercased() == "md" }
            .map { ($0, (try? $0.resourceValues(forKeys: [key]))?.contentModificationDate ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
        let f = DateFormatter()
        return all.prefix(limit).map { url, date in
            f.dateFormat = Calendar.current.isDateInToday(date) ? "h:mm a" : Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) ? "MMM d" : "MMM d, yyyy"
            return RecentNote(url: url, title: NoteNaming.listTitle(of: url), when: f.string(from: date))
        }
    }

    /// ⌃2: shows the recent notes over the note; Return opens one and Escape goes back to the note.
    @objc func showRecent(_ sender: Any?) {
        save()
        let list = recentNotes()
        dismissRecent()
        guard let content = window.contentView, !list.isEmpty else { return }
        let r = RecentList(notes: list, highlighter: highlighter)
        r.frame = content.bounds
        r.onOpen = { [weak self] url in self?.load(url) }   // showing the note also removes the list
        r.onBack = { [weak self] in self?.dismissRecent() }
        content.addSubview(r)
        recent = r
        window.makeFirstResponder(r)
    }

    /// Today's journal: one note per day, named by its date ("2026-12-23 Journal.md"), opened with the cursor at the end.
    @objc func openJournal(_ sender: Any?) {
        saveFailed = false
        save()
        guard !dirty else { return }
        let url = notesDir.appendingPathComponent(NoteNaming.journalFileName(Date()))
        if !fm.fileExists(atPath: url.path) {
            do {
                try fm.createDirectory(at: notesDir, withIntermediateDirectories: true)
                try "# \(NoteNaming.journalTitle(Date()))\n\n".write(to: url, atomically: true, encoding: .utf8)
            } catch {
                tell("Unprompted could not start today\u{2019}s journal.", "\(error.localizedDescription)\n\nFolder: \(notesDir.path)")
                return
            }
        }
        load(url)
        window.makeKeyAndOrderFront(nil)
    }

    func dismissRecent() {
        guard let c = recent else { return }
        recent = nil
        c.removeFromSuperview()
        window.makeFirstResponder(editor)
    }

    // MARK: Notes

    func textDidChange(_ note: Notification) {
        dirty = true
        edited = true
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.save(rename: self.titleSettled)
        }
    }

    /// True when the cursor is off the line the file name comes from, so a rename never chases a title still being typed.
    var titleSettled: Bool {
        let s = editor.string as NSString
        let line = s.substring(with: s.lineRange(for: NSRange(location: min(editor.selectedRange().location, s.length), length: 0)))
        return NoteNaming.title(from: line) != NoteNaming.title(from: editor.string)
    }

    /// Moving the cursor off a changed first line renames the file right then, without waiting for more typing.
    func textViewDidChangeSelection(_ note: Notification) {
        highlighter.selectionChanged(editor.selectedRange(), in: editor.textStorage!)
        if edited, saveTimer?.isValid != true, titleSettled { save() }
    }

    /// The file a "[[note]]" link names: looked for beside the open note, then in the notes folder, with ".md" added if it has no extension.
    func noteFile(_ name: String) -> URL? {
        let file = (name as NSString).pathExtension.isEmpty ? name + ".md" : name
        let folders = [currentURL?.deletingLastPathComponent(), notesDir].compactMap { $0 }
        return folders.map { $0.appendingPathComponent(file) }.first { fm.fileExists(atPath: $0.path) }
    }

    /// A click on "[[note]]" opens that note here; any other link goes to its own app.
    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard let u = link as? URL, u.scheme == Highlighter.noteScheme else { return false }
        if let file = noteFile(String(u.path.dropFirst())) { load(file) } else { NSSound.beep() }
        return true
    }

    func unique(_ url: URL) -> URL {
        var candidate = url, n = 2
        let base = url.deletingPathExtension().lastPathComponent
        while fm.fileExists(atPath: candidate.path) {
            candidate = url.deletingLastPathComponent().appendingPathComponent("\(base) \(n).md")
            n += 1
        }
        return candidate
    }

    func modified(_ url: URL) -> Date? {
        (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// Writes the note if it changed. `rename` also brings the file name in line with the first line;
    /// the timed autosave skips that while the cursor is still on that line, so a title typed with pauses
    /// is renamed once, when the cursor leaves the line or the note.
    func save(rename: Bool = true) {
        saveTimer?.invalidate()
        let text = editor.string
        if dirty {
            if currentURL == nil && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { dirty = false; return }
            do {
                var url: URL
                var other: URL?
                if let current = currentURL {
                    // Changed elsewhere (sync, Obsidian) since Unprompted last touched it: keep both, this text goes to a new file.
                    url = modified(current) == lastWrite ? current : unique(current)
                    if url != current { other = current }
                } else {
                    url = unique(notesDir.appendingPathComponent(NoteNaming.fileName(stamp: stamp ?? NoteNaming.stamp(Date()), text: text)))
                }
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)   // also brings back a folder removed under an open note
                try text.write(to: url, atomically: true, encoding: .utf8)
                currentURL = url
                lastWrite = modified(url)
                dirty = false
                saveFailed = false
                if let other {
                    tell("This note was changed somewhere else while you were typing.",
                         "Your text is now in “\(url.lastPathComponent)”. The other version is still in “\(other.lastPathComponent)”.")
                }
            } catch {
                if !saveFailed {   // say it once per attempt to leave the note, keep the text in the window, retry on the next edit
                    saveFailed = true
                    tell("Unprompted could not save this note.",
                         "\(error.localizedDescription)\n\nFolder: \((currentURL?.deletingLastPathComponent() ?? notesDir).path)\nThe text is still in the window. Choose another folder with ⌘, and it is saved there, or copy it out.")
                }
                return
            }
        }
        // Only a note typed in this session is renamed, so opening an old note never changes its name.
        // A failed rename leaves the note saved under its old name.
        guard rename, edited else { return }
        edited = false
        if let url = currentURL, let stamp, case let want = NoteNaming.fileName(stamp: stamp, text: text),
           NoteNaming.needsRename(current: url.lastPathComponent, want: want) {
            let target = url.deletingLastPathComponent().appendingPathComponent(want)
            if want.lowercased() == url.lastPathComponent.lowercased() {
                // Only the capitals changed. The disk sees both spellings as one file, so "is the name taken" would say yes.
                if Darwin.rename(url.path, target.path) == 0 { currentURL = target }
            } else {
                let dest = unique(target)
                if (try? fm.moveItem(at: url, to: dest)) != nil { currentURL = dest }
            }
        }
    }

    func show(_ text: String) {
        dismissRecent()   // any way of opening a note also closes the recent list
        editor.string = text
        editor.typingAttributes = highlighter.base
        editor.undoManager?.removeAllActions()
        editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        editor.scrollRangeToVisible(editor.selectedRange())
        dirty = false
        edited = false
        editor.needsDisplay = true
    }

    func load(_ url: URL) {
        saveFailed = false
        save()
        guard !dirty else { return }   // the save failed: keep what is on screen
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            show(text)
            currentURL = url
            lastWrite = modified(url)
            stamp = NoteNaming.stampPrefix(of: url.lastPathComponent)
        } catch { NSAlert(error: error).runModal() }
    }

    var notes: [URL] {
        ((try? fm.contentsOfDirectory(at: notesDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "md" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func blank() {
        show("")
        currentURL = nil
        lastWrite = nil
        stamp = NoteNaming.stamp(Date())
    }

    @objc func newNote(_ sender: Any?) {
        saveFailed = false
        save()
        guard !dirty else { return }
        blank()
        window.makeKeyAndOrderFront(nil)
    }

    @objc func openNote(_ sender: Any?) {
        let p = NSOpenPanel()
        p.directoryURL = notesDir
        p.allowedContentTypes = [.plainText, .init(filenameExtension: "md")!]
        if p.runModal() == .OK, let u = p.url { load(u) }
    }

    @objc func olderNote(_ sender: Any?) { step(-1) }
    @objc func newerNote(_ sender: Any?) { step(1) }

    func step(_ by: Int) {
        save()
        let all = notes
        let here = currentURL.flatMap { u in all.firstIndex { $0.lastPathComponent == u.lastPathComponent } }
        let i = (here ?? all.count) + by
        if all.indices.contains(i) { load(all[i]) } else if by > 0 && currentURL != nil { newNote(nil) } else { NSSound.beep() }
    }

    @objc func revealNote(_ sender: Any?) {
        save()
        if let u = currentURL { NSWorkspace.shared.activateFileViewerSelecting([u]) } else { NSWorkspace.shared.open(notesDir) }
    }

    @objc func chooseFolder(_ sender: Any?) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.directoryURL = notesDir
        p.prompt = "Save Notes Here"
        p.message = "New notes are saved into this folder. Now: \(notesDir.path)"
        if p.runModal() == .OK, let u = p.url { useFolder(u) }
    }

    /// What a blank note shows under the cursor until the first character is typed.
    func refreshHints() {
        var h: [(keys: String, what: String)] = []
        if (hotKeyOK && !customHotKey) || testRun { h.append(("⌃⌥⇧W", "Open Unprompted from anywhere")) }
        h += [("⌃N  ⌃J", "New note and today\u{2019}s journal"), ("⌃1  ⌃2", "Last note and recent notes"), ("⌘B  ⌘I", "Bold and italic"), ("⌘1 to ⌘6", "Headings"),
              ("⌘⇧L  ⌘⇧T", "Bullet list and task"), ("⌘K", "Link"), ("⌘/", "Every shortcut"),
              ("⌘,", "Change the folder notes are saved in"), ("", (notesDir.path as NSString).abbreviatingWithTildeInPath)]
        editor.hints = h
    }

    func useFolder(_ url: URL) {
        remember(url.path, "notesDir")
        refreshHints()
        guard saveFailed else { return }
        // The open note could not be saved where it was: save it into the new folder instead.
        currentURL = nil
        lastWrite = nil
        saveFailed = false
        dirty = true
        save()
    }

    @objc func toggleLogin(_ sender: NSMenuItem) {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { NSAlert(error: error).runModal() }
    }

    // MARK: Text size

    @objc func bigger(_ sender: Any?) { setSize(highlighter.size + 1) }
    @objc func smaller(_ sender: Any?) { setSize(highlighter.size - 1) }
    @objc func defaultSize(_ sender: Any?) { setSize(16) }

    func setSize(_ s: CGFloat) {
        highlighter.size = min(40, max(10, s))
        remember(Double(highlighter.size), "fontSize")
        highlighter.highlight(editor.textStorage!)
        editor.typingAttributes = highlighter.base
        editor.columnWidth = highlighter.columnWidth
    }

    // MARK: Menus and shortcuts

    typealias Format = (title: String, key: String, mods: NSEvent.ModifierFlags, run: (String, NSRange) -> Edit?)
    lazy var formats: [Format?] = {
        func wrap(_ m: String) -> (String, NSRange) -> Edit? { { Markdown.toggleWrap($0, $1, marker: m) } }
        func kind(_ k: LineKind) -> (String, NSRange) -> Edit? { { Markdown.setKind($0, $1, k) } }
        var f: [Format?] = [
            ("Bold", "b", .command, wrap("**")),
            ("Italic", "i", .command, wrap("_")),
            ("Strikethrough", "x", [.command, .shift], wrap("~~")),
            ("Highlight", "h", [.command, .shift], wrap("==")),
            ("Inline Code", "e", .command, wrap("`")),
            ("Link", "k", .command, { t, r in
                Markdown.link(t, r, clipboardURL: Markdown.url(NSPasteboard.general.string(forType: .string)))
            }),
            nil,
        ]
        for n in 1...6 { f.append(("Heading \(n)", "\(n)", .command, kind(.heading(n)))) }
        f += [
            ("Body Text", "0", .command, kind(.plain)),
            nil,
            ("Bullet List", "l", [.command, .shift], kind(.bullet)),
            ("Numbered List", "o", [.command, .shift], kind(.numbered)),
            ("Task: Open, Done, Off", "t", [.command, .shift], { Markdown.cycleTask($0, $1) }),
            ("Check or Uncheck Task", "\r", .command, { Markdown.toggleTaskDone($0, $1) }),
            ("Quote", "'", .command, kind(.quote)),
            nil,
            ("Code Block", "c", [.command, .shift], { Markdown.codeBlock($0, $1) }),
            ("Divider", "d", [.command, .shift], { Markdown.divider($0, $1) }),
            nil,
            ("Indent", "]", [.command, .option], { Markdown.indent($0, $1, outdent: false) }),
            ("Outdent", "[", [.command, .option], { Markdown.indent($0, $1, outdent: true) }),
        ]
        return f
    }()

    @objc func format(_ sender: NSMenuItem) {
        guard let f = formats[sender.tag] else { return }
        window.makeFirstResponder(editor)
        editor.run(f.run)
    }

    func buildMenu() -> NSMenu {
        let main = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let item = NSMenuItem(); let m = NSMenu(title: title)
            item.submenu = m; main.addItem(item); return m
        }
        @discardableResult
        func add(_ m: NSMenu, _ title: String, _ action: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command,
                 tag: Int = 0, target: AnyObject? = nil) -> NSMenuItem {
            // A Shift+letter shortcut is stored as the upper-case letter, the form AppKit matches key presses against.
            let i = m.addItem(withTitle: title, action: action, keyEquivalent: mods.contains(.shift) ? key.uppercased() : key)
            i.keyEquivalentModifierMask = mods; i.tag = tag; i.target = target
            return i
        }

        let appMenu = menu("Unprompted")
        add(appMenu, "About Unprompted", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        appMenu.addItem(.separator())
        add(appMenu, "Notes Folder…", #selector(chooseFolder(_:)), ",", target: self)
        add(appMenu, "Open at Login", #selector(toggleLogin(_:)), target: self)
        appMenu.addItem(.separator())
        add(appMenu, "Hide Unprompted", #selector(NSApplication.hide(_:)), "h")
        add(appMenu, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        appMenu.addItem(.separator())
        add(appMenu, "Quit Unprompted", #selector(NSApplication.terminate(_:)), "q")

        let file = menu("File")
        add(file, "New Note", #selector(newNote(_:)), "n", target: self)
        add(file, "Today\u{2019}s Journal", #selector(openJournal(_:)), "j", target: self)
        add(file, "Open…", #selector(openNote(_:)), "o", target: self)
        add(file, "Last Note", #selector(resumeLast(_:)), "1", .control, target: self)
        add(file, "Recent Notes", #selector(showRecent(_:)), "2", .control, target: self)
        // ⌃N and ⌃J do what ⌘N and ⌘J do, so all four note keys sit under Control. Hidden in the menu, where the rows above show ⌘; listed in the shortcuts sheet.
        for (title, action, key) in [("New Note", #selector(newNote(_:)), "n"), ("Today\u{2019}s Journal", #selector(openJournal(_:)), "j")] {
            let i = add(file, title, action, key, .control, target: self)
            i.isHidden = true; i.allowsKeyEquivalentWhenHidden = true
        }
        file.addItem(.separator())
        add(file, "Older Note", #selector(olderNote(_:)), "[", target: self)
        add(file, "Newer Note", #selector(newerNote(_:)), "]", target: self)
        file.addItem(.separator())
        add(file, "Show in Finder", #selector(revealNote(_:)), "r", [.command, .shift], target: self)
        add(file, "Close Window", #selector(NSWindow.performClose(_:)), "w")

        let edit = menu("Edit")
        add(edit, "Undo", Selector(("undo:")), "z")
        add(edit, "Redo", Selector(("redo:")), "z", [.command, .shift])
        edit.addItem(.separator())
        add(edit, "Cut", #selector(NSText.cut(_:)), "x")
        add(edit, "Copy", #selector(NSText.copy(_:)), "c")
        add(edit, "Paste", #selector(NSText.paste(_:)), "v")
        add(edit, "Select All", #selector(NSText.selectAll(_:)), "a")
        edit.addItem(.separator())
        add(edit, "Find…", #selector(NSTextView.performTextFinderAction(_:)), "f", tag: 1)
        add(edit, "Find Next", #selector(NSTextView.performTextFinderAction(_:)), "g", tag: 2)
        add(edit, "Find Previous", #selector(NSTextView.performTextFinderAction(_:)), "g", [.command, .shift], tag: 3)
        add(edit, "Find and Replace…", #selector(NSTextView.performTextFinderAction(_:)), "f", [.command, .option], tag: 12)
        edit.addItem(.separator())
        add(edit, "Check Spelling While Typing", #selector(NSTextView.toggleContinuousSpellChecking(_:)))

        let fmt = menu("Format")
        for (i, f) in formats.enumerated() {
            if let f { add(fmt, f.title, #selector(format(_:)), f.key, f.mods, tag: i, target: self) } else { fmt.addItem(.separator()) }
        }

        let view = menu("View")
        add(view, "Bigger Text", #selector(bigger(_:)), "=", target: self)   // the unshifted key, so ⌘= works without Shift
        add(view, "Smaller Text", #selector(smaller(_:)), "-", target: self)
        add(view, "Default Text Size", #selector(defaultSize(_:)), "0", [.command, .option], target: self)
        view.addItem(.separator())
        add(view, "Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])

        let help = menu("Help")
        add(help, "Keyboard Shortcuts", #selector(showShortcuts(_:)), "/", target: self)
        return main
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleLogin(_:)) { item.state = SMAppService.mainApp.status == .enabled ? .on : .off }
        return true
    }

    /// Every shortcut, read straight from the menus so the list cannot drift from what the keys do.
    func shortcutsView() -> NSView {
        func keys(_ i: NSMenuItem) -> String {
            let m = i.keyEquivalentModifierMask
            let names = ["\r": "↩", "[": "[", "]": "]"]
            return (m.contains(.control) ? "⌃" : "") + (m.contains(.option) ? "⌥" : "") + (m.contains(.shift) ? "⇧" : "")
                + (m.contains(.command) ? "⌘" : "") + (names[i.keyEquivalent] ?? i.keyEquivalent.uppercased())
        }
        var columns: [[(String, String)]] = [[("Anywhere on the Mac", ""), (customHotKey ? "Custom" : "⌃⌥⇧W", hotKeyOK ? "Full screen, others hidden, on the last note" : "Hotkey is taken by another app"), ("", "")], []]
        for top in NSApp.mainMenu?.items ?? [] {
            guard let sub = top.submenu else { continue }
            // Only Unprompted's own ⌘ and ⌃ shortcuts: macOS adds its own rows (Dictation, Emoji, Close All) to these menus.
            let rows = sub.items.filter {
                !$0.keyEquivalentModifierMask.intersection([.command, .control]).isEmpty && !$0.isAlternate
                    && !$0.keyEquivalent.trimmingCharacters(in: .whitespaces).isEmpty && !$0.title.hasPrefix("Emoji")
            }.map { (keys($0), $0.title.replacingOccurrences(of: "…", with: "")) }
            columns[sub.title == "Format" ? 1 : 0] += [(sub.title, "")] + rows + [("", "")]
        }
        columns[1] += [("In a list", ""), ("↩", "Next item; ends the list on an empty item"), ("⇥  ⇧⇥", "Indent, outdent")]

        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 48
        row.edgeInsets = NSEdgeInsets(top: 8, left: 4, bottom: 8, right: 4)
        for col in columns {
            let text = NSMutableAttributedString()
            for (a, b) in col {
                let head = b.isEmpty
                text.append(NSAttributedString(string: head ? a + "\n" : a.padding(toLength: 7, withPad: " ", startingAt: 0) + b + "\n", attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 12, weight: head ? .semibold : .regular),
                    .foregroundColor: head ? NSColor.secondaryLabelColor : NSColor.labelColor,
                ]))
            }
            row.addArrangedSubview(NSTextField(labelWithAttributedString: text))
        }
        row.frame = NSRect(origin: .zero, size: row.fittingSize)
        return row
    }

    @objc func showShortcuts(_ sender: Any?) {
        let a = NSAlert()
        a.messageText = "Keyboard Shortcuts"
        a.accessoryView = shortcutsView()
        a.runModal()
    }

    // MARK: Snapshot (design review without putting a window on screen)

    func snapshot(mode: String, to path: String, dark: Bool) {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        NSApp.appearance = appearance
        let view: NSView
        if mode == "selftest" { selfTest(); return }
        if mode == "shortcuts" {
            let v = shortcutsView()
            let w = NSWindow(contentRect: v.frame.insetBy(dx: -24, dy: -24), styleMask: [.borderless], backing: .buffered, defer: false)
            w.appearance = appearance
            let box = NSView(frame: NSRect(origin: .zero, size: w.frame.size))
            v.setFrameOrigin(NSPoint(x: 24, y: 24))
            box.wantsLayer = true
            box.layer?.backgroundColor = (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.94, alpha: 1)).cgColor
            box.addSubview(v)
            w.contentView = box
            view = box
        } else {
            let size = mode.split(separator: "x").compactMap { Double($0) }
            window.appearance = appearance
            window.setContentSize(NSSize(width: size[0], height: size[1]))
            let sample = CommandLine.arguments.last!
            editor.string = (try? String(contentsOfFile: sample, encoding: .utf8)) ?? ""
            let mark = (editor.string as NSString).range(of: "opening\n")
            editor.setSelectedRange(NSRange(location: mark.location == NSNotFound ? 0 : mark.location + 7, length: 0))
            if let i = CommandLine.arguments.firstIndex(of: "-fontSize"), let n = Double(CommandLine.arguments[i + 1]) { setSize(CGFloat(n)) }
            window.makeFirstResponder(editor)   // so the caret is in the picture
            window.contentView!.layoutSubtreeIfNeeded()
            editor.centerCaret(animated: false)
            if CommandLine.arguments.contains("--recent") { showRecent(nil) }
            view = window.contentView!
        }
        view.layoutSubtreeIfNeeded()
        view.display()
        appearance?.performAsCurrentDrawingAppearance {
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        print("font:", highlighter.font().fontName)
    }

    /// Drives the real editor, menus and save path against a scratch folder (launch with -notesDir <folder>).
    func selfTest() {
        var failed = 0
        func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name); if !ok { failed += 1 } }
        setlinebuf(stdout)
        quiet = true
        guard testDir != nil else {
            print("Refusing to run: pass -notesDir <scratch folder>, or the test notes land in the real notes folder.")
            exit(2)
        }
        let undo = editor.undoManager!   // no run loop here, so every edit gets its own undo group by hand
        undo.groupsByEvent = false
        func step(_ f: () -> Void) { undo.beginUndoGrouping(); f(); undo.endUndoGrouping() }
        func type(_ s: String) { step { editor.insertText(s, replacementRange: editor.selectedRange()) } }
        func names() -> [String] { notes.map(\.lastPathComponent) }
        func menu(_ title: String, edits: Bool = false) {
            let item = NSApp.mainMenu!.items.compactMap { $0.submenu?.items.first { $0.title == title } }.first!
            if edits { step { _ = item.target!.perform(item.action!, with: item) } } else { _ = item.target!.perform(item.action!, with: item) }
        }
        let s = stamp!
        check("hotkey ⌃⌥⇧W registered", hotKeyOK)
        save(); check("blank note writes no file", names().isEmpty)
        check("a blank note lists the shortcuts and the notes folder", editor.hints.contains { $0.keys == "⌘," } && editor.hints.last?.what == (notesDir.path as NSString).abbreviatingWithTildeInPath)
        type("# Barn door")
        check("typing marks the note unsaved", dirty)
        save(); check("saved as timestamp + first line", names() == ["\(s) Barn door.md"])
        editor.selectAll(nil); type("Second title\n- a")
        save(); check("file renamed when the first line changes", names() == ["\(s) Second title.md"])
        check("file holds the text", (try? String(contentsOf: currentURL!, encoding: .utf8)) == "Second title\n- a")
        step { editor.insertNewline(nil) }; check("Return continues the list", editor.string.hasSuffix("- a\n- "))
        step { editor.insertNewline(nil) }; check("Return on an empty item ends the list", editor.string.hasSuffix("- a\n"))
        editor.setSelectedRange(NSRange(location: 0, length: 6))
        menu("Bold", edits: true)
        check("Bold from the menu", editor.string.hasPrefix("**Second** title"))
        undo.undo(); check("one undo takes it back", editor.string.hasPrefix("Second title"))
        editor.setSelectedRange(NSRange(location: 0, length: 6)); type("\"")
        check("typing \" over a selection wraps it and keeps it selected", editor.string.hasPrefix("\"Second\" title") && editor.selectedRange() == NSRange(location: 1, length: 6))
        type("'"); check("typing ' wraps it again", editor.string.hasPrefix("\"'Second'\" title"))
        undo.undo(); undo.undo(); check("two undos take the quotes back off", editor.string.hasPrefix("Second title"))
        editor.setSelectedRange(NSRange(location: 0, length: 0)); type("'"); check("with nothing selected ' is just typed", editor.string.hasPrefix("'Second title"))
        undo.undo()
        editor.setSelectedRange(NSRange(location: 0, length: 6))
        let low = editor.convert(NSPoint(x: editor.bounds.midX, y: editor.bounds.maxY - 5), to: nil)
        editor.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: low, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                                  context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        check("a click under the note puts the cursor at the end, nothing selected", editor.selectedRange() == NSRange(location: (editor.string as NSString).length, length: 0))
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        menu("Heading 2", edits: true); check("Heading 2 from the menu", editor.string.hasPrefix("## Second title"))
        menu("New Note"); check("New Note saves and clears", editor.string.isEmpty && currentURL == nil && names().count == 1)
        type("x"); save(); check("second note gets its own file", names().count == 2)
        menu("Older Note"); check("Older Note loads the previous one", editor.string.hasPrefix("## Second title"))
        try? "edited elsewhere".write(to: currentURL!, atomically: true, encoding: .utf8)
        applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
        check("outside edits are picked up", editor.string == "edited elsewhere")
        menu("New Note")
        type("Same line"); save(); menu("New Note"); type("Same line"); save()
        let twin = currentURL!.lastPathComponent
        type(" "); save(); type(" "); save()
        check("a same-named note keeps one stable name", twin.hasSuffix("Same line 2.md") && currentURL!.lastPathComponent == twin)
        editor.selectAll(nil); type("Draft"); save()
        let before = currentURL!.lastPathComponent
        type(" title"); save(rename: false)
        check("timed autosave writes but does not rename", currentURL!.lastPathComponent == before && (try? String(contentsOf: currentURL!, encoding: .utf8)) == "Draft title")
        save(); check("leaving the note settles the name", currentURL!.lastPathComponent.hasSuffix("Draft title.md"))
        editor.selectAll(nil); type("Retitled"); save(rename: titleSettled)
        check("a pause on the first line does not rename yet", currentURL!.lastPathComponent.hasSuffix("Draft title.md"))
        type("\nbody"); save(rename: titleSettled)
        check("a pause in the body renames to the new first line", currentURL!.lastPathComponent.hasSuffix("Retitled.md"))
        editor.setSelectedRange(NSRange(location: 0, length: 8)); type("Third"); save(rename: titleSettled)
        check("still the old name while the cursor is on the first line", currentURL!.lastPathComponent.hasSuffix("Retitled.md"))
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        check("moving the cursor off the first line renames at once", currentURL!.lastPathComponent.hasSuffix("Third.md") && names().filter { $0.contains("Retitled") || $0.contains("Draft") }.isEmpty)
        let mine = currentURL!
        try? "theirs".write(to: mine, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(90)], ofItemAtPath: mine.path)
        type("!"); save()
        check("the fork is announced", lastTold.contains("changed somewhere else"))
        check("a change from elsewhere while typing is kept, ours goes to a new file",
              (try? String(contentsOf: mine, encoding: .utf8)) == "theirs" && currentURL != mine
                && (try? String(contentsOf: currentURL!, encoding: .utf8)) == "Third\nbody!")
        try? fm.moveItem(at: currentURL!, to: currentURL!.deletingLastPathComponent().appendingPathComponent("Renamed in Obsidian.md"))
        let count = names().count
        applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
        type(""); save()
        check("a note renamed elsewhere is not written back as a copy", editor.string.isEmpty && currentURL == nil && names().count == count)
        // Opening an old note never renames it; typing in it does.
        let kept = notesDir.appendingPathComponent("2026-01-02 0304 Kept name.md")
        try? "Other first line".write(to: kept, atomically: true, encoding: .utf8)
        load(kept); save(); applicationWillResignActive(Notification(name: NSApplication.willResignActiveNotification))
        check("viewing an old note does not rename it", currentURL == kept && fm.fileExists(atPath: kept.path))
        type("!"); save()
        check("typing in it does rename it", currentURL!.lastPathComponent == "2026-01-02 0304 Other first line!.md")
        // Capitals only.
        menu("New Note"); type("pricing"); save()
        let total = names().count
        editor.selectAll(nil); type("Pricing"); save()
        let onDisk = (try? fm.contentsOfDirectory(atPath: notesDir.path)) ?? []
        check("a capitals-only change renames in place", onDisk.contains { $0.hasSuffix(" Pricing.md") } && names().count == total)
        // A folder removed under an open note comes back on the next save.
        let sub = notesDir.appendingPathComponent("sub")
        try? fm.createDirectory(at: sub, withIntermediateDirectories: true)
        let inner = sub.appendingPathComponent("plain.md")
        try? "kept text".write(to: inner, atomically: true, encoding: .utf8)
        load(inner)
        try? fm.removeItem(at: sub)
        type(" more"); save()
        check("a removed folder is recreated and the note saved", (try? String(contentsOf: inner, encoding: .utf8)) == "kept text more")
        // A folder that cannot be written: the note is told about, then rescued by choosing a folder.
        try? fm.removeItem(at: sub)
        try? "in the way".write(to: sub, atomically: true, encoding: .utf8)   // a file where the folder was
        lastTold = ""
        type("!"); save()
        check("a failed save is announced and the text kept", dirty && lastTold.contains("could not save"))
        let before2 = names().count
        useFolder(notesDir)
        check("choosing a folder saves the stuck note there", !dirty && names().count == before2 + 1
              && (try? String(contentsOf: currentURL!, encoding: .utf8)) == "kept text more!")
        try? fm.removeItem(at: sub)

        // Every shortcut is delivered by a key event (US key codes) to the menu item that owns it.
        // All menu actions are swapped for a recorder first, so a wrong match can never run a real action.
        final class Recorder: NSObject { var hit: NSMenuItem?; @objc func fire(_ i: NSMenuItem) { hit = i } }
        let recorder = Recorder()
        let codes: [String: UInt16] = ["a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
            "w": 13, "e": 14, "r": 15, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "-": 27, "0": 29,
            "]": 30, "o": 31, "[": 33, "i": 34, "\r": 36, "l": 37, "j": 38, "'": 39, "k": 40, ",": 43, "/": 44, "n": 45]
        let all = NSApp.mainMenu!.items.flatMap { $0.submenu!.items }
        let saved = all.map { ($0.target, $0.action) }
        for i in all where i.action != nil { i.target = recorder; i.action = #selector(Recorder.fire(_:)) }
        func press(_ key: String, _ mods: NSEvent.ModifierFlags, chars: String? = nil) -> NSMenuItem? {
            recorder.hit = nil
            // With Shift held, macOS reports the typed character in lower case and the "ignoring modifiers" one in upper case.
            let c = chars ?? key.lowercased()
            let bare = chars ?? (mods.contains(.shift) ? key.uppercased() : key)
            if let code = codes[key.lowercased()], let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0,
                    windowNumber: 0, context: nil, characters: c, charactersIgnoringModifiers: bare, isARepeat: false, keyCode: code) {
                _ = NSApp.mainMenu!.performKeyEquivalent(with: e)
            }
            return recorder.hit
        }
        var keysOK = 0, keysBad: [String] = []
        for item in all where !item.keyEquivalentModifierMask.intersection([.command, .control]).isEmpty && !item.isAlternate
            && !item.keyEquivalent.trimmingCharacters(in: .whitespaces).isEmpty && !item.title.hasPrefix("Emoji") {
            let hit = press(item.keyEquivalent, item.keyEquivalentModifierMask)
            if hit === item { keysOK += 1 } else { keysBad.append("\(item.title) -> \(hit?.title ?? "nothing")") }
        }
        for (i, old) in zip(all, saved) { i.target = old.0; i.action = old.1 }
        check("all \(keysOK + keysBad.count) shortcuts reach their own menu item \(keysBad)", keysBad.isEmpty && keysOK > 40)
        // Typewriter scrolling: the line being written sits in the vertical middle, at the top, middle and end of a long note.
        menu("New Note")
        window.contentView!.layoutSubtreeIfNeeded()
        let clip = editor.enclosingScrollView!.contentView
        func offCenter() -> CGFloat { editor.centerCaret(animated: false); return abs(editor.caretLineRect!.midY - clip.bounds.midY) }
        let emptyOff = offCenter()
        type((1...120).map { "line \($0)" }.joined(separator: "\n"))
        let endOff = offCenter()
        editor.setSelectedRange(NSRange(location: 400, length: 0)); let midOff = offCenter()
        editor.setSelectedRange(NSRange(location: 0, length: 0)); let topOff = offCenter()
        check("the current line stays centered (off by \(emptyOff), \(topOff), \(midOff), \(endOff) pt)", [emptyOff, topOff, midOff, endOff].allSatisfy { $0 <= 1.5 })
        menu("New Note")
        // ⌃1 and the hotkey go to the last note; ⌃2 lists recent notes.
        func key(_ c: String) {
            recent?.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: 0)!)
        }
        menu("New Note"); type("Open thought"); save()
        let open = currentURL
        menu("Last Note")
        check("Last Note stays on a note in progress", editor.string == "Open thought" && currentURL == open && window.firstResponder === editor)
        let newest = notesDir.appendingPathComponent("2026-12-24 0800 Newest.md")
        try? "Newest thought".write(to: newest, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(600)], ofItemAtPath: newest.path)   // later than the +90 s file above
        menu("New Note"); menu("Last Note")
        check("from a blank window, Last Note opens the most recently changed note", editor.string == "Newest thought" && currentURL?.lastPathComponent == newest.lastPathComponent)
        // Recent notes: newest first; arrows move, Return opens, Escape goes back.
        let up = "\u{F700}", down = "\u{F701}"
        menu("New Note"); menu("Recent Notes")
        check("Recent Notes lists them newest first, over the whole note", recent?.frame == window.contentView!.bounds && recent?.notes.first?.url.lastPathComponent == newest.lastPathComponent && recent?.selected == 0)
        check("the list shows the title without its timestamp", recent?.notes.first?.title == "Newest")
        key(down); check("Down moves to the next note", recent?.selected == 1)
        key(up); key(up); check("Up stops at the top", recent?.selected == 0)
        key("x"); check("other keys leave the list open", recent != nil)
        key("\u{1B}"); check("Escape goes back to the note", recent == nil && window.firstResponder === editor)
        menu("Recent Notes"); key(down)
        let second = recent?.notes[1].url
        key("\r")
        check("Return opens the chosen note", recent == nil && second != nil && currentURL == second && window.firstResponder === editor)
        // Speed: with 300 notes in the folder, each action and its repaint must take under 100 ms.
        let bulk = (0..<300).map { notesDir.appendingPathComponent(String(format: "2026-01-01 %04d Speed note %d.md", $0, $0)) }
        for u in bulk { try? "Speed note with a paragraph of words in it.\n".write(to: u, atomically: false, encoding: .utf8) }
        func ms(_ f: () -> Void) -> Double {
            let t = CFAbsoluteTimeGetCurrent(); f(); window.contentView!.layoutSubtreeIfNeeded(); window.contentView!.display()
            return (CFAbsoluteTimeGetCurrent() - t) * 1000
        }
        menu("New Note")
        let tLast = ms { menu("Last Note") }
        menu("New Note")
        let tList = ms { menu("Recent Notes") }, tMove = ms { key(down) }, tOpen = ms { key("\r") }
        check(String(format: "each action is under 100 ms with 300 notes (last note %.1f, list %.1f, arrow %.1f, open %.1f ms)", tLast, tList, tMove, tOpen),
              [tLast, tList, tMove, tOpen].allSatisfy { $0 < 100 } && currentURL != nil)
        menu("New Note")
        for u in bulk { try? fm.removeItem(at: u) }
        menu("Recent Notes"); menu("New Note")
        check("New Note also closes the recent list", recent == nil && editor.string.isEmpty && window.firstResponder === editor)
        // Journal: one note per day, named by its date, with the date in its first line.
        let journal = notesDir.appendingPathComponent(NoteNaming.journalFileName(Date()))
        menu("Today\u{2019}s Journal")
        check("Journal starts today's journal with the date as its title", currentURL == journal
              && editor.string == "# \(NoteNaming.journalTitle(Date()))\n\n" && editor.selectedRange().location == (editor.string as NSString).length)
        type("First entry"); save()
        menu("New Note"); menu("Today\u{2019}s Journal")
        check("Journal again the same day reopens that journal", currentURL == journal && editor.string.hasSuffix("First entry"))
        editor.selectAll(nil); type("A different first line"); save()
        check("a journal is never renamed by its first line", currentURL == journal && fm.fileExists(atPath: journal.path))
        try? fm.removeItem(at: journal)
        for u in notes { try? fm.removeItem(at: u) }
        menu("New Note"); menu("Recent Notes"); menu("Last Note")
        check("with no notes, Recent Notes and Last Note leave the blank note ready", recent == nil && editor.string.isEmpty && window.firstResponder === editor)
        // Lists: Tab makes a numbered item the first of a deeper level, Shift-Tab brings it back, Return in the middle pushes the rest down.
        menu("New Note"); type("1. a\n2. b\n3. ")
        step { editor.insertTab(nil) }
        check("Tab on a numbered item starts a deeper level at 1", editor.string == "1. a\n2. b\n\t1. ")
        step { editor.insertBacktab(nil) }
        check("Shift-Tab puts it back in the count", editor.string == "1. a\n2. b\n3. ")
        editor.setSelectedRange(NSRange(location: 4, length: 0)); step { editor.insertNewline(nil) }
        check("Return in the middle of a list renumbers what follows", editor.string == "1. a\n2. \n3. b\n4. ")
        let hung = editor.textStorage!.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        check("a wrapped list line hangs under its text", abs((hung?.headIndent ?? 0) - highlighter.cell * 3) < 0.5)
        // Links: a web address pasted over selected words links them, and both kinds of link can be clicked.
        let board = NSPasteboard.withUniqueName()   // never the real clipboard
        board.setString("https://example.com/a", forType: .string)
        editor.pasteboard = board
        menu("New Note"); type("see docs here")
        editor.setSelectedRange(NSRange(location: 4, length: 4)); step { editor.paste(nil) }
        check("pasting an address over selected words links them", editor.string == "see [docs](https://example.com/a) here")
        func linkAt(_ i: Int) -> String? { (editor.textStorage!.attribute(.link, at: i, effectiveRange: nil) as? URL)?.absoluteString }
        check("the linked words open the address when clicked", linkAt(5) == "https://example.com/a" && linkAt(0) == nil && linkAt(3) == nil)
        func hidden(_ i: Int) -> Bool { ((editor.textStorage!.attribute(.font, at: i, effectiveRange: nil) as? NSFont)?.pointSize ?? 99) < 1 }
        check("with the cursor on the link its address shows", !hidden(4) && !hidden(9) && !hidden(20))
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        check("with the cursor elsewhere only the linked words show", hidden(4) && !hidden(5) && !hidden(8) && hidden(9) && hidden(20) && hidden(32) && !hidden(33) && linkAt(5) == "https://example.com/a")
        editor.setSelectedRange(NSRange(location: 6, length: 0)); check("moving onto the link shows it whole again", !hidden(4) && !hidden(20))
        editor.setSelectedRange(NSRange(location: 33, length: 0))
        undo.undo(); check("one undo takes the link back off", editor.string == "see docs here")
        // "[[note]]" links show the note's name and open that note.
        menu("New Note"); type("Linked target"); save()
        let target = currentURL!
        menu("New Note"); type("see [[sub/\(target.deletingPathExtension().lastPathComponent)]] and [[a|shown]] x")
        let open2 = (editor.string as NSString).range(of: "[[")
        check("a note link shows only the note's name", hidden(open2.location) && hidden(open2.location + 2) && hidden(open2.location + 5) && !hidden(open2.location + 6))
        let alias = (editor.string as NSString).range(of: "shown")
        check("a note link with its own words shows those words", hidden(alias.location - 1) && hidden(alias.location - 2) && !hidden(alias.location) && hidden(alias.location + 5))
        check("a note link finds its file", noteFile(target.deletingPathExtension().lastPathComponent)?.lastPathComponent == target.lastPathComponent && noteFile("no such note") == nil)
        let noteLink = editor.textStorage!.attribute(.link, at: alias.location, effectiveRange: nil) as? URL
        check("clicking a note link opens that note", noteLink?.path == "/a" && textView(editor, clickedOnLink: URL(string: "unprompted-note:///" + target.deletingPathExtension().lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)!, at: 0) && currentURL?.lastPathComponent == target.lastPathComponent)
        menu("New Note"); type("go to https://example.com/b now")
        check("a bare address can be clicked", linkAt(8) == "https://example.com/b" && linkAt(0) == nil && linkAt(27) == nil)
        editor.pasteboard = .general
        menu("New Note")
        let sizeBefore = highlighter.size
        menu("Bigger Text"); check("text size changes", highlighter.size == sizeBefore + 1)
        menu("New Note"); type("x")
        check("a new note keeps the text size", (editor.textStorage!.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize == sizeBefore + 1)
        setSize(sizeBefore)
        print(failed == 0 ? "ALL PASS" : "\(failed) FAILED")
        exit(failed == 0 ? 0 : 1)
    }
}
