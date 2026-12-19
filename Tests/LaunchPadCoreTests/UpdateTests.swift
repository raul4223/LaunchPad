import Foundation
import Testing
@testable import LaunchPadCore

@Suite("Atualizações")
struct UpdateTests {
    @Test func parsesVersions() {
        #expect(AppVersion("v0.2.1")?.description == "0.2.1")
        #expect(AppVersion("0.2.1 (11)")?.description == "0.2.1")
        #expect(AppVersion("1.0.0") == AppVersion("1"))
        #expect(AppVersion("dev") == nil)
        #expect(AppVersion("") == nil)
        #expect(AppVersion("1..2") == nil)
    }

    @Test func comparesVersions() throws {
        let v = { (s: String) in AppVersion(s)! }
        #expect(v("0.2.2") > v("0.2.1"))
        #expect(v("0.10.0") > v("0.9.9"))
        #expect(v("1.0") > v("0.99.99"))
        #expect(!(v("0.2.1") > v("0.2.1")))
        #expect(v("0.2.1.1") > v("0.2.1"))
    }

    @Test func parsesLatestRelease() throws {
        let json = """
        {"tag_name":"v0.3.0","html_url":"https://github.com/o/r/releases/tag/v0.3.0","body":"Novidades","draft":false,"prerelease":false,
         "assets":[{"name":"LaunchPad-0.3.0.dmg","browser_download_url":"https://x/LaunchPad-0.3.0.dmg"},
                   {"name":"LaunchPad-0.3.0.dmg.sha256","browser_download_url":"https://x/LaunchPad-0.3.0.dmg.sha256"}]}
        """
        let info = try #require(ReleaseInfo.parse(Data(json.utf8)))
        #expect(info.version == AppVersion("0.3.0"))
        #expect(info.dmgURL?.lastPathComponent == "LaunchPad-0.3.0.dmg")
        #expect(info.checksumURL?.lastPathComponent == "LaunchPad-0.3.0.dmg.sha256")
        #expect(info.notes == "Novidades")
    }

    @Test func ignoresDraftsAndGarbage() {
        #expect(ReleaseInfo.parse(Data(#"{"tag_name":"v9","html_url":"https://x","draft":true}"#.utf8)) == nil)
        #expect(ReleaseInfo.parse(Data(#"{"tag_name":"latest","html_url":"https://x"}"#.utf8)) == nil)
        #expect(ReleaseInfo.parse(Data("nada".utf8)) == nil)
        let noAssets = ReleaseInfo.parse(Data(#"{"tag_name":"v1.0","html_url":"https://x"}"#.utf8))
        #expect(noAssets?.dmgURL == nil && noAssets?.checksumURL == nil)
    }
}
