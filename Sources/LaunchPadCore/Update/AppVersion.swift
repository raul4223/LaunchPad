import Foundation

/// Versão no formato "1.2.3" (aceita "v1.2.3" e sufixos como "1.2.3 (11)", ignorados).
public struct AppVersion: Comparable, Sendable, CustomStringConvertible {
    public let parts: [Int]

    public init?(_ text: String) {
        var s = text.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        if let space = s.firstIndex(where: { $0 == " " || $0 == "-" || $0 == "+" }) { s = String(s[..<space]) }
        let numbers = s.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !numbers.isEmpty, numbers.count <= 4, numbers.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        var values = numbers.map { $0! }
        while values.count > 1, values.last == 0 { values.removeLast() }
        parts = values
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        for i in 0..<max(lhs.parts.count, rhs.parts.count) {
            let a = i < lhs.parts.count ? lhs.parts[i] : 0
            let b = i < rhs.parts.count ? rhs.parts[i] : 0
            if a != b { return a < b }
        }
        return false
    }
}

/// Uma release publicada no GitHub, só com o que o app usa.
public struct ReleaseInfo: Sendable, Equatable {
    public let version: AppVersion
    public let tag: String
    public let pageURL: URL
    public let dmgURL: URL?
    public let checksumURL: URL?
    public let notes: String

    public static func == (a: ReleaseInfo, b: ReleaseInfo) -> Bool { a.tag == b.tag }

    /// Lê a resposta de `GET /repos/{owner}/{repo}/releases/latest`.
    public static func parse(_ data: Data) -> ReleaseInfo? {
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        struct Release: Decodable {
            let tag_name: String; let html_url: URL; let body: String?
            let draft: Bool?; let prerelease: Bool?; let assets: [Asset]?
        }
        guard let release = try? JSONDecoder().decode(Release.self, from: data),
              release.draft != true, release.prerelease != true,
              let version = AppVersion(release.tag_name) else { return nil }
        let assets = release.assets ?? []
        let dmg = assets.first { $0.name.lowercased().hasSuffix(".dmg") }
        let sum = dmg.flatMap { d in assets.first { $0.name == d.name + ".sha256" } }
        return ReleaseInfo(version: version, tag: release.tag_name, pageURL: release.html_url,
                           dmgURL: dmg?.browser_download_url, checksumURL: sum?.browser_download_url,
                           notes: release.body ?? "")
    }
}
