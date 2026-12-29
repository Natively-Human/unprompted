import Foundation
import Testing
@testable import UnpromptedCore

func apply(_ text: String, _ e: Edit) -> String { (text as NSString).replacingCharacters(in: e.range, with: e.text) }
func r(_ l: Int, _ n: Int) -> NSRange { NSRange(location: l, length: n) }

@Test func namesAreTimestampPlusFirstLine() {
    let d = Date(timeIntervalSince1970: 1798054320) // 2026-12-23 14:32 ET
    let s = NoteNaming.stamp(d, timeZone: TimeZone(identifier: "America/New_York")!)
    #expect(s == "2026-12-23 1432")
    #expect(NoteNaming.fileName(stamp: s, text: "\n# Pricing **idea**: v2/final?\nbody") == "2026-12-23 1432 Pricing idea- v2-final.md")
    #expect(NoteNaming.fileName(stamp: s, text: "  \n") == "2026-12-23 1432.md")
    #expect(NoteNaming.fileName(stamp: s, text: "- [ ] call [Bob](https://x.y)") == "2026-12-23 1432 call Bob.md")
    #expect(NoteNaming.stampPrefix(of: "2026-12-23 1432 Pricing.md") == s)
    #expect(NoteNaming.stampPrefix(of: "Books.md") == nil)
    #expect(NoteNaming.title(ofFile: "2026-12-23 1432 Pricing idea.md") == "Pricing idea")
    #expect(NoteNaming.title(ofFile: "2026-12-23 1432.md") == "Untitled")
    #expect(NoteNaming.title(ofFile: "2026-12-23 Journal.md") == "2026-12-23 Journal")
    #expect(NoteNaming.title(ofFile: "Books.md") == "Books")
    #expect(NoteNaming.title(from: String(repeating: "a", count: 90)).count == 60)
    #expect(NoteNaming.title(from: "tab\there\u{8}") == "tab here")
    #expect(NoteNaming.title(from: "---\ntags: [a]\n---\n\n# Real title\nbody") == "Real title")
    #expect(NoteNaming.title(from: "---\nAfter a divider") == "After a divider")
    #expect(NoteNaming.title(from: "---\n***\n") == "")
    #expect(NoteNaming.fileName(stamp: "S", text: String(repeating: "👨‍👩‍👧‍👦", count: 60)).utf8.count <= 255)
    #expect(!NoteNaming.needsRename(current: "S Same line 2.md", want: "S Same line.md"))
    #expect(!NoteNaming.needsRename(current: "S (a+b).md", want: "S (a+b).md"))
    #expect(NoteNaming.needsRename(current: "S Draft.md", want: "S Draft title.md"))
    #expect(NoteNaming.needsRename(current: "S Same line 2x.md", want: "S Same line.md"))
}

@Test func wrapTogglesBothWays() {
    let e = Markdown.toggleWrap("say hello now", r(4, 5), marker: "**")
    #expect(apply("say hello now", e) == "say **hello** now")
    #expect(e.select == r(6, 5))
    let back = Markdown.toggleWrap("say **hello** now", r(6, 5), marker: "**")
    #expect(apply("say **hello** now", back) == "say hello now")
    let inner = Markdown.toggleWrap("say **hello** now", r(4, 9), marker: "**")
    #expect(apply("say **hello** now", inner) == "say hello now")
    let empty = Markdown.toggleWrap("ab", r(1, 0), marker: "~~")
    #expect(apply("ab", empty) == "a~~~~b")
    #expect(empty.select == r(3, 0))
    #expect(apply("a~~~~b", Markdown.toggleWrap("a~~~~b", r(3, 0), marker: "~~")) == "ab")
    #expect(Markdown.toggleWrap("**hi**", r(4, 0), marker: "**").select == r(6, 0))
    // Before a marker that opens a span, or a lone underscore, the key still formats.
    #expect(apply("snake_case", Markdown.toggleWrap("snake_case", r(5, 0), marker: "_")) == "snake___case")
    #expect(apply("**hi**", Markdown.toggleWrap("**hi**", r(0, 0), marker: "**")) == "******hi**")
}

@Test func lineKindsSetReplaceAndToggleOff() {
    #expect(apply("hello", Markdown.setKind("hello", r(2, 0), .heading(2))) == "## hello")
    #expect(Markdown.setKind("hello", r(2, 0), .heading(2)).select == r(5, 0))
    #expect(apply("## hello", Markdown.setKind("## hello", r(4, 0), .heading(2))) == "hello")
    #expect(apply("- hello", Markdown.setKind("- hello", r(0, 0), .heading(1))) == "# hello")
    let t = "one\n\ntwo\nlast"
    #expect(apply(t, Markdown.setKind(t, r(0, 8), .numbered)) == "1. one\n\n2. two\nlast")
    #expect(apply("  a", Markdown.setKind("  a", r(3, 0), .task)) == "  - [ ] a")
    #expect(apply("a", Markdown.setKind("a", r(0, 0), .quote)) == "> a")
}

@Test func tasksFlip() {
    #expect(apply("- [ ] a", Markdown.toggleTaskDone("- [ ] a", r(7, 0))) == "- [x] a")
    #expect(apply("- [x] a", Markdown.toggleTaskDone("- [x] a", r(7, 0))) == "- [ ] a")
    #expect(apply("a", Markdown.toggleTaskDone("a", r(1, 0))) == "- [ ] a")
}

@Test func taskKeyCyclesOpenDoneOff() {
    func press(_ t: String, _ s: NSRange) -> (String, NSRange) { let e = Markdown.cycleTask(t, s); return (apply(t, e), e.select) }
    // A blank line goes to an open task, a done task and back to blank, with the caret after the marker.
    #expect(press("", r(0, 0)) == ("- [ ] ", r(6, 0)))
    #expect(press("- [ ] ", r(6, 0)) == ("- [x] ", r(6, 0)))
    #expect(press("- [x] ", r(6, 0)) == ("", r(0, 0)))
    // Words and indent survive the whole cycle, and other lines are untouched.
    #expect(press("a\n\tb\nc", r(4, 0)) == ("a\n\t- [ ] b\nc", r(10, 0)))
    #expect(press("a\n\t- [ ] b\nc", r(10, 0)) == ("a\n\t- [x] b\nc", r(10, 0)))
    #expect(press("a\n\t- [X] b\nc", r(10, 0)) == ("a\n\tb\nc", r(4, 0)))
    #expect(press("1. a", r(4, 0)).0 == "- [ ] a")
    // Several lines move together; a mix becomes open first, and blank lines between them stay blank.
    #expect(press("- [x] a\n\n- [ ] b", r(0, 16)).0 == "- [ ] a\n\n- [ ] b")
    #expect(press("- [ ] a\n\n- [ ] b", r(0, 16)).0 == "- [x] a\n\n- [x] b")
    #expect(press("- [x] a\n\n- [x] b", r(0, 16)).0 == "a\n\nb")
}

@Test func returnContinuesAndEndsLists() {
    #expect(apply("- a", Markdown.continueList("- a", 3)!) == "- a\n- ")
    #expect(apply("9. a", Markdown.continueList("9. a", 4)!) == "9. a\n10. ")
    #expect(apply("\t- [x] a", Markdown.continueList("\t- [x] a", 8)!) == "\t- [x] a\n\t- [ ] ")
    #expect(apply("- a\n- ", Markdown.continueList("- a\n- ", 6)!) == "- a\n")
    #expect(Markdown.continueList("plain", 5) == nil)
    #expect(Markdown.continueList("# head", 6) == nil)
}

@Test func indentLinkCodeDivider() {
    #expect(apply("- a\n- b", Markdown.indent("- a\n- b", r(0, 7), outdent: false)) == "\t- a\n\t- b")
    #expect(apply("\t- a\n    - b", Markdown.indent("\t- a\n    - b", r(0, 12), outdent: true)) == "- a\n- b")
    #expect(apply("see docs", Markdown.link("see docs", r(4, 4))) == "see [docs]()")
    #expect(Markdown.link("see docs", r(4, 4)).select == r(11, 0))
    #expect(apply("https://a.b", Markdown.link("https://a.b", r(0, 11))) == "[](https://a.b)")
    #expect(apply("x", Markdown.link("x", r(0, 1), clipboardURL: "https://a.b")) == "[x](https://a.b)")
    #expect(Markdown.url(" https://a.b/c?d=1\n") == "https://a.b/c?d=1")
    #expect(Markdown.url("see https://a.b") == nil && Markdown.url("https://") == nil && Markdown.url("ftp://a.b") == nil && Markdown.url(nil) == nil)
    let pasted = Markdown.pasteLink("see docs", r(4, 4), clipboard: "https://a.b\n")!
    #expect(apply("see docs", pasted) == "see [docs](https://a.b)" && pasted.select == r(23, 0))
    #expect(Markdown.pasteLink("see docs", r(4, 0), clipboard: "https://a.b") == nil)        // nothing selected: plain paste
    #expect(Markdown.pasteLink("see docs", r(4, 4), clipboard: "just words") == nil)        // not an address: plain paste
    #expect(Markdown.pasteLink("http://old.io", r(0, 13), clipboard: "https://a.b") == nil)  // an address replaces an address
    #expect(Markdown.pasteLink("a\nb", r(0, 3), clipboard: "https://a.b") == nil)
    #expect(apply("a b", Markdown.codeBlock("a b", r(2, 1))) == "a \n```\nb\n```")
    #expect(apply("ab", Markdown.divider("ab", r(2, 0))) == "ab\n---\n")
    #expect(Markdown.isListLine("x\n1. y", 4) && !Markdown.isListLine("x\n1. y", 0))
}

@Test func journalIsNamedByItsDate() {
    let ny = TimeZone(identifier: "America/New_York")!
    let d = Date(timeIntervalSince1970: 1798054320) // Wednesday 2026-12-23 14:32 ET
    #expect(NoteNaming.journalFileName(d, timeZone: ny) == "2026-12-23 Journal.md")
    #expect(NoteNaming.journalTitle(d, timeZone: ny) == "Journal: Wednesday, December 23rd, 2026")
    #expect(NoteNaming.journalTitle(d.addingTimeInterval(-86400 * 2), timeZone: ny).hasSuffix("December 21st, 2026"))
    #expect(NoteNaming.journalTitle(d.addingTimeInterval(-86400 * 11), timeZone: ny).hasSuffix("December 12th, 2026"))
    #expect(NoteNaming.journalTitle(d.addingTimeInterval(-86400), timeZone: ny).hasSuffix("December 22nd, 2026"))
    // A journal file has no time in its name, so the first line never renames it.
    #expect(NoteNaming.stampPrefix(of: "2026-12-23 Journal.md") == nil)
}

@Test func listsRenumberByLevel() {
    // The case from the screenshot: Tab on item 3 makes it the first item one level down.
    let t = "1. a\n2. b\n\t3. "
    let e = Markdown.renumber(t, r(13, 0))!
    #expect(apply(t, e) == "1. a\n2. b\n\t1. ")
    #expect(e.select == r(13, 0))
    // Outdenting brings it back into the parent count, and later items follow.
    #expect(apply("1. a\n\t1. b\n1. c\n2. d", Markdown.renumber("1. a\n\t1. b\n1. c\n2. d", r(13, 0))!) == "1. a\n\t1. b\n2. c\n3. d")
    // An item added in the middle pushes the rest down; the top level keeps its own first number.
    #expect(apply("5. a\n6. \n6. b", Markdown.renumber("5. a\n6. \n6. b", r(8, 0))!) == "5. a\n6. \n7. b")
    // A bullet between numbered items restarts the count; bullets themselves are left alone.
    #expect(apply("1. a\n- x\n2. b", Markdown.renumber("1. a\n- x\n2. b", r(0, 0))!) == "1. a\n- x\n1. b")
    #expect(Markdown.renumber("1. a\n2. b", r(0, 0)) == nil)
    #expect(Markdown.renumber("plain", r(0, 0)) == nil)
    #expect(Markdown.columns("\t") == 4 && Markdown.columns("  \t") == 4 && Markdown.columns("\t  ") == 6)
}

@Test func updateManifestAcceptsOnlyThisAppsOwnReleases() {
    func m(_ json: String) -> UpdateManifest? { UpdateManifest.parse(Data(json.utf8)) }
    let sha = String(repeating: "ab", count: 32)
    let good = m(#"{"build": 12, "version": "0.1.12", "url": "https://github.com/Natively-Human/unprompted/releases/download/v0.1.12/Unprompted.zip", "sha256": "\#(sha.uppercased())"}"#)
    #expect(good?.build == 12)
    #expect(good?.sha256 == sha)
    #expect(good?.isNewer(thanBuild: "11") == true)
    #expect(UpdateManifest(build: 1798073291, version: "2026.12.24.0108", url: good!.url, sha256: sha).isNewer(thanBuild: "1798069000"))
    #expect(good?.isNewer(thanBuild: "12") == false)
    #expect(good?.isNewer(thanBuild: "13") == false)
    #expect(good?.isNewer(thanBuild: nil) == false)
    #expect(good?.isNewer(thanBuild: "dev") == false)
    #expect(m(#"{"build": 12, "version": "0.1.12", "url": "https://evil.example/Unprompted.zip", "sha256": "\#(sha)"}"#) == nil)
    #expect(m(#"{"build": 12, "version": "0.1.12", "url": "https://github.com/Natively-Human/unprompted/releases/download/../../../other/x.zip", "sha256": "\#(sha)"}"#) == nil)
    #expect(m(#"{"build": 12, "version": "0.1.12", "url": "http://github.com/Natively-Human/unprompted/releases/download/v1/Unprompted.zip", "sha256": "\#(sha)"}"#) == nil)
    #expect(m(#"{"build": 0, "version": "0.1.0", "url": "https://github.com/Natively-Human/unprompted/releases/download/v1/Unprompted.zip", "sha256": "\#(sha)"}"#) == nil)
    #expect(m(#"{"build": 12, "version": "0.1.12", "url": "https://github.com/Natively-Human/unprompted/releases/download/v1/Unprompted.zip", "sha256": "short"}"#) == nil)
    #expect(m("not json") == nil)
}

@Test func recentListShowsTheFirstLineOfAFileItNeverRenames() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("unprompted-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    func file(_ name: String, _ text: String) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
    // A file without Unprompted's timestamp keeps its name, so the list follows its first line.
    let kept = try file("2026-12-29 Things to think through.md", "---\ncssclasses:\n  - full-width\n---\n\n# Things to think through\nbody")
    #expect(NoteNaming.listTitle(of: kept) == "Things to think through")
    _ = try file(kept.lastPathComponent, "# Meeting with a client\n\nbody")
    #expect(NoteNaming.listTitle(of: kept) == "Meeting with a client")
    _ = try file(kept.lastPathComponent, "\n")
    #expect(NoteNaming.listTitle(of: kept) == "2026-12-29 Things to think through")
    // A file Unprompted named, and a journal, show their file name.
    #expect(NoteNaming.listTitle(of: try file("2026-12-23 1432 Pricing idea.md", "# Not yet renamed")) == "Pricing idea")
    #expect(NoteNaming.listTitle(of: try file("2026-12-23 Journal.md", "# Journal: Wednesday, December 23rd, 2026\n")) == "2026-12-23 Journal")
    #expect(NoteNaming.listTitle(of: dir.appendingPathComponent("Gone.md")) == "Gone")
}
