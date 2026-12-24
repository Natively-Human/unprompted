import AppKit
import CryptoKit
import UnpromptedCore

/// Keeps an installed copy current. Every hour it reads the latest release's manifest; a later build is downloaded,
/// checked (its SHA-256, the developer's signature, Apple's notarization, its build number) and then swapped in while
/// the app sits in the background with nothing unsaved, so it never interrupts writing. Turn it off with
/// `defaults write com.nativelyhuman.unprompted autoUpdate -bool false`.
final class Updater {
    static let manifestURL = URL(string: "https://github.com/Natively-Human/unprompted/releases/latest/download/latest.json")!
    static let bundleID = "com.nativelyhuman.unprompted"
    /// The Developer ID team every release is signed by; a download signed by anyone else is thrown away.
    static let team = "2N49K8476C"

    private let fm = FileManager.default
    private var busy = false
    private var staged: URL?
    /// Saves the note and says whether the app may be replaced right now (in the background, nothing unsaved, no panel up).
    var mayInstall: () -> Bool = { false }
    /// Set by the update self-test (--snapshot update): the copy updates wherever it sits, reports what happened and is not restarted.
    var report: ((String) -> Void)?

    /// Only a copy someone installed updates itself: in an Applications folder, in a folder this user can write to.
    var enabled: Bool {
        if report != nil { return true }
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app", app.deletingLastPathComponent().lastPathComponent == "Applications",
              fm.isWritableFile(atPath: app.deletingLastPathComponent().path),
              UserDefaults.standard.object(forKey: "autoUpdate") as? Bool ?? true else { return false }
        return true
    }

    func start() {
        guard enabled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.check() }
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in self?.check() }
    }

    func check() {
        guard enabled, !busy else { return }
        if staged != nil { installIfIdle(); return }
        busy = true
        var req = URLRequest(url: Self.manifestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        req.setValue("Unprompted", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, _ in
            guard let self else { return }
            let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            guard (resp as? HTTPURLResponse)?.statusCode == 200, let data, let m = UpdateManifest.parse(data) else { self.done(nil, "no manifest"); return }
            guard m.isNewer(thanBuild: current) else { self.done(nil, "current \(current ?? "?") is up to date with \(m.build)"); return }
            URLSession.shared.downloadTask(with: m.url) { file, resp, _ in
                guard (resp as? HTTPURLResponse)?.statusCode == 200, let file else { self.done(nil, "download failed"); return }
                self.done(self.unpack(file, m), "build \(m.build) failed its checks")
            }.resume()
        }.resume()
    }

    private func done(_ app: URL?, _ why: String) {
        DispatchQueue.main.async {
            self.busy = false
            if let app { self.staged = app; self.installIfIdle() } else { self.report?(why) }
        }
    }

    /// The verified app from a downloaded zip, in a temporary folder; nil when any check fails.
    private func unpack(_ zip: URL, _ m: UpdateManifest) -> URL? {
        guard let data = try? Data(contentsOf: zip, options: .mappedIfSafe),
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == m.sha256 else { return nil }
        let dir = fm.temporaryDirectory.appendingPathComponent("unprompted-update-\(m.build)-\(UUID().uuidString)")
        let app = dir.appendingPathComponent("Unprompted.app")
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil,
              run("/usr/bin/ditto", ["-x", "-k", zip.path, dir.path]),
              let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == Self.bundleID, info["CFBundleVersion"] as? String == String(m.build),
              run("/usr/bin/codesign", ["--verify", "--deep", "--strict",
                                        "-R=anchor apple generic and identifier \"\(Self.bundleID)\" and certificate leaf[subject.OU] = \"\(Self.team)\"", app.path]),
              run("/usr/sbin/spctl", ["-a", "-t", "exec", app.path])
        else { try? fm.removeItem(at: dir); return nil }
        return app
    }

    private func run(_ tool: String, _ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    /// Swaps the new app in and starts it in the background, once nothing is being written. The old copy goes back if the swap fails.
    func installIfIdle() {
        guard let new = staged, enabled, mayInstall() else { return }
        let dest = Bundle.main.bundleURL
        let old = new.deletingLastPathComponent().appendingPathComponent("Previous.app")
        do { try fm.moveItem(at: dest, to: old) } catch { return }
        do { try fm.moveItem(at: new, to: dest) } catch { try? fm.moveItem(at: old, to: dest); staged = nil; return }
        staged = nil
        if let report { report("updated"); return }
        // The new copy starts after this one has gone (two at once would fight over the global hotkey), without coming forward.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open -g \"$0\" --args --updated", dest.path]
        try? p.run()
        exit(0)
    }
}
