import Testing
import Foundation
@testable import LaunchPadCore

@Suite struct DedupTests {
    @Test func dropsSameResolvedPath() {
        let a = scanned("A", bundle: "x.a", path: "/Applications/A.app", resolved: "/real/A.app")
        let b = scanned("A2", bundle: "x.a2", path: "/Users/u/Applications/A.app", resolved: "/real/A.app")
        #expect(Dedup.apply([a, b]).map(\.name) == ["A"])
    }

    @Test func aliasNeverBeatsRealApp() {
        let alias = scanned("A", bundle: "x.a", path: "/Users/u/Applications/A.app", resolved: "/real/A.app", alias: true)
        let real = scanned("A", bundle: "x.a", path: "/real/A.app", resolved: "/real/A.app")
        let out = Dedup.apply([alias, real])
        #expect(out.count == 1)
        #expect(out[0].isAlias == false)
    }

    @Test func dropsSameBundleIDKeepingFirstSource() {
        let first = scanned("Foo", bundle: "com.foo", path: "/Applications/Foo.app")
        let second = scanned("Foo", bundle: "com.foo", path: "/Users/u/Applications/Foo.app")
        let out = Dedup.apply([first, second])
        #expect(out.map(\.path) == ["/Applications/Foo.app"])
    }

    @Test func ignoresAppInsideAnotherApp() {
        let host = scanned("Host", path: "/Applications/Host.app")
        let nested = scanned("Helper", path: "/Applications/Host.app/Contents/Helpers/Helper.app")
        #expect(Dedup.apply([host, nested]).map(\.name) == ["Host"])
    }

    @Test func appsWithoutBundleIDStayWhenPathsDiffer() {
        let a = ScannedApp(path: "/Applications/X.app", bundleID: nil, name: "X")
        let b = ScannedApp(path: "/Applications/Y.app", bundleID: nil, name: "Y")
        #expect(Dedup.apply([a, b]).count == 2)
    }
}

@Suite struct AppScannerTests {
    @Test func findsAppsRespectingDepthAndNesting() throws {
        let t = TempDir()
        t.makeApp("Apps/Top.app", bundleID: "t.top")
        t.makeApp("Apps/Group/Mid.app", bundleID: "t.mid")                // depth 1
        t.makeApp("Apps/Group/Deeper/Deep.app", bundleID: "t.deep")        // depth 2
        t.makeApp("Apps/G1/G2/G3/TooDeep.app", bundleID: "t.toodeep")      // depth 3: fora
        t.makeApp("Apps/Top.app/Contents/Helpers/Inner.app", bundleID: "t.inner") // dentro de .app: fora
        t.makeApp("Apps/Daemon.app", bundleID: "t.daemon", extra: ["LSBackgroundOnly": true])
        let scanner = AppScanner(sources: [AppSource(url: t.sub("Apps"))], excludedBundleIDs: [])
        let ids = Set(scanner.scan().compactMap(\.bundleID))
        #expect(ids == ["t.top", "t.mid", "t.deep"])
    }

    @Test func skipsFoldersThatAreNotAppBundlesAndExcludedIDs() {
        let t = TempDir()
        try! FileManager.default.createDirectory(at: t.sub("Apps/Fake.app/Contents"), withIntermediateDirectories: true) // sem Info.plist
        t.makeApp("Apps/Self.app", bundleID: "dev.raul.launchpad")
        t.makeApp("Apps/Ok.app", bundleID: "t.ok")
        let found = AppScanner(sources: [AppSource(url: t.sub("Apps"))]).scan()
        #expect(found.map(\.bundleID) == ["t.ok"])
    }

    @Test func resolvesSymlinkedAppAndFlagsAlias() throws {
        let t = TempDir()
        let real = t.makeApp("Real/Thing.app", bundleID: "t.thing")
        try FileManager.default.createDirectory(at: t.sub("Links"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: t.sub("Links/Atalho.app"), withDestinationURL: real)
        let scanner = AppScanner(sources: [AppSource(url: t.sub("Links")), AppSource(url: t.sub("Real"))], excludedBundleIDs: [])
        let out = scanner.scan()
        // o alias e o app de verdade apontam para o mesmo lugar: sobra 1, e é o de verdade
        #expect(out.count == 1)
        #expect(out[0].isAlias == false)
        #expect(out[0].resolvedPath == real.resolvingSymlinksInPath().path)

        // sozinho, o alias é encontrado, marcado e resolvido
        let only = AppScanner(sources: [AppSource(url: t.sub("Links"))], excludedBundleIDs: []).scan()
        #expect(only.count == 1)
        #expect(only[0].isAlias)
        #expect(only[0].path.hasSuffix("Links/Atalho.app"))
        #expect(only[0].bundleID == "t.thing")
    }

    /// Regressão real: no macOS 26 o symlink /Applications/Safari.app tem a flag "hidden" e o Senhas declara pacote "XPC!".
    @Test func includesHiddenFlaggedSymlinkAndNonAPPLPackageType() throws {
        let t = TempDir()
        let real = t.makeApp("Real/Seguro.app", bundleID: "t.safe")
        t.makeApp("Apps/Senhas.app", bundleID: "t.passwords", extra: ["CFBundlePackageType": "XPC!"])
        try FileManager.default.createDirectory(at: t.sub("Apps"), withIntermediateDirectories: true)
        let link = t.sub("Apps/Seguro.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        #expect(lchflags(link.path, UInt32(UF_HIDDEN)) == 0)
        let out = AppScanner(sources: [AppSource(url: t.sub("Apps"))], excludedBundleIDs: []).scan()
        #expect(Set(out.compactMap(\.bundleID)) == ["t.safe", "t.passwords"])
    }

    @Test func readsCategoryAndName() {
        let t = TempDir()
        t.makeApp("Apps/Planilha Legal.app", bundleID: "t.sheet", extra: ["LSApplicationCategoryType": "public.app-category.productivity"])
        let out = AppScanner(sources: [AppSource(url: t.sub("Apps"))], excludedBundleIDs: []).scan()
        #expect(out.first?.category == "public.app-category.productivity")
        #expect(out.first?.name == "Planilha Legal")
    }

    @Test func dedupAcrossSourcesByBundleID() {
        let t = TempDir()
        t.makeApp("A/Foo.app", bundleID: "com.foo")
        t.makeApp("B/Foo.app", bundleID: "com.foo")
        let out = AppScanner(sources: [AppSource(url: t.sub("A")), AppSource(url: t.sub("B"))], excludedBundleIDs: []).scan()
        #expect(out.count == 1)
        #expect(out[0].path.contains("/A/"))
    }

    @Test func missingSourceIsIgnored() {
        let t = TempDir()
        #expect(AppScanner(sources: [AppSource(url: t.sub("naoexiste"))]).scan().isEmpty)
    }
}

@Suite struct FSWatcherTests {
    @Test func firesWhenAppIsInstalled() async throws {
        let t = TempDir()
        let dir = t.sub("Watched")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let box = Box()
        let watcher = FSWatcher(paths: [dir.path], latency: 0.2) { paths in box.add(paths) }
        #expect(watcher.start())
        defer { watcher.stop() }
        try await Task.sleep(for: .milliseconds(500))   // deixa o stream assentar
        t.makeApp("Watched/Novo.app", bundleID: "t.novo")
        var fired = false
        for _ in 0..<50 where !fired {
            try await Task.sleep(for: .milliseconds(100))
            fired = box.paths.contains { $0.contains("Novo.app") }
        }
        #expect(fired)
    }

    final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [String] = []
        func add(_ p: [String]) { lock.lock(); all += p; lock.unlock() }
        var paths: [String] { lock.lock(); defer { lock.unlock() }; return all }
    }
}
