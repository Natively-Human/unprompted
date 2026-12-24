import Foundation

/// What a release publishes beside its zip (latest.json): which build it is and where the zip lives.
public struct UpdateManifest: Equatable {
    public let build: Int
    public let version: String
    public let url: URL
    public let sha256: String

    public init(build: Int, version: String, url: URL, sha256: String) { self.build = build; self.version = version; self.url = url; self.sha256 = sha256 }

    /// The only place an update may come from: a release of this app's own repository.
    public static let downloadPrefix = "https://github.com/Natively-Human/unprompted/releases/download/"

    /// nil for anything that is not a complete manifest pointing at this app's own releases.
    public static func parse(_ data: Data) -> UpdateManifest? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let build = o["build"] as? Int, build > 0,
              let version = o["version"] as? String, !version.isEmpty,
              let link = o["url"] as? String, link.hasPrefix(downloadPrefix), !link.contains(".."), let url = URL(string: link),
              let sha = o["sha256"] as? String, sha.count == 64, sha.allSatisfy({ $0.isHexDigit })
        else { return nil }
        return UpdateManifest(build: build, version: version, url: url, sha256: sha.lowercased())
    }

    /// True when this release is a later build than the running app's CFBundleVersion.
    public func isNewer(thanBuild current: String?) -> Bool {
        guard let c = current.flatMap({ Int($0) }) else { return false }   // a build without a number never updates itself
        return build > c
    }
}
