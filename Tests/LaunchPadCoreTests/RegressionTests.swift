import Testing
import Foundation
@testable import LaunchPadCore

// Testes de regressão P1–P8 (revisão das Fases 0–1).

private let small = GridSpec(columns: 4, rows: 3)   // capacidade 12

private func apps(_ n: Int) -> [ScannedApp] { (1...n).map { scanned("App \(String(format: "%02d", $0))") } }
private func id(_ layout: Layout, _ name: String) -> UUID { layout.apps.values.first { $0.defaultName == name }!.id }

/// Layout 1 página: [App 01, Pasta(App 02, App 03, App 04), App 05].
private func layoutWithFolder() -> (Layout, [ScannedApp]) {
    let scan = apps(5)
    var layout = Layout.alphabetical(from: scan, grid: small)
    let (i1, i2, i3, i4, i5) = (id(layout, "App 01"), id(layout, "App 02"), id(layout, "App 03"), id(layout, "App 04"), id(layout, "App 05"))
    let folder = Folder(name: "Trio", pages: [[i2, i3, i4]])
    layout.folders[folder.id] = folder
    layout.pages[0].slots = [.app(i1), .folder(folder.id), .app(i5)]
    return (layout, scan)
}

// MARK: - P1

@Suite struct P1MissingAppTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func briefDisappearanceKeepsFolderAliasAndCounters() {
        var (layout, scan) = layoutWithFolder()
        let victim = id(layout, "App 03")
        layout.apps[victim]!.alias = "Meu apelido"
        layout.apps[victim]!.launchCount = 42
        let before = layout

        // o atualizador troca o .app: some do scan por um instante
        let r1 = layout.reconcile(with: scan.filter { $0.name != "App 03" }, grid: small, now: t0, graceInterval: 30)
        #expect(r1.pendingRemoval == ["Meu apelido"])
        #expect(r1.removed.isEmpty && r1.dissolvedFolders.isEmpty)
        #expect(layout.folders.count == 1)                          // pasta intacta, não foi desfeita
        #expect(layout.folders.values.first!.appIDs.count == 3)
        #expect(layout.apps[victim]!.isMissing)

        // outro scan ainda dentro da tolerância: continua pendente
        layout.reconcile(with: scan.filter { $0.name != "App 03" }, grid: small, now: t0.addingTimeInterval(10), graceInterval: 30)
        #expect(layout.apps[victim] != nil)

        // o app volta
        let r2 = layout.reconcile(with: scan, grid: small, now: t0.addingTimeInterval(15), graceInterval: 30)
        #expect(r2.restored == ["Meu apelido"])
        #expect(layout.apps[victim]!.isMissing == false)
        #expect(layout.apps[victim]!.alias == "Meu apelido")
        #expect(layout.apps[victim]!.launchCount == 42)
        #expect(layout.pages == before.pages)                       // mesma posição
        #expect(layout.folders == before.folders)
        #expect(layout.validate(grid: small).isEmpty)
    }

    @Test func removalIsConfirmedOnlyAfterGracePeriod() {
        var (layout, scan) = layoutWithFolder()
        let scanWithout = scan.filter { $0.name != "App 05" }
        layout.reconcile(with: scanWithout, grid: small, now: t0, graceInterval: 30)
        #expect(layout.apps.count == 5)
        let r = layout.reconcile(with: scanWithout, grid: small, now: t0.addingTimeInterval(31), graceInterval: 30)
        #expect(r.removed == ["App 05"])
        #expect(layout.apps.count == 4)
        #expect(layout.tombstones.count == 1)
    }

    @Test func folderIsDissolvedOnlyWhenRemovalIsConfirmed() {
        var (layout, scan) = layoutWithFolder()
        // dois apps da pasta somem: com tolerância, a pasta fica; confirmada a remoção, sobra 1 app e ela dissolve
        let scanWithout = scan.filter { $0.name != "App 03" && $0.name != "App 04" }
        layout.reconcile(with: scanWithout, grid: small, now: t0, graceInterval: 30)
        #expect(layout.folders.count == 1)
        let r = layout.reconcile(with: scanWithout, grid: small, now: t0.addingTimeInterval(60), graceInterval: 30)
        #expect(r.dissolvedFolders.count == 1)
        #expect(layout.folders.isEmpty)
    }

    @Test func tombstoneRestoresHiddenAliasAndCountAfterConfirmedRemoval() {
        var layout = Layout.alphabetical(from: apps(5), grid: small)
        let target = id(layout, "App 02")
        layout.apps[target]!.alias = "Dois"
        layout.apps[target]!.launchCount = 7
        let scan = apps(5)
        let without = scan.filter { $0.name != "App 02" }
        layout.reconcile(with: without, grid: small, now: t0, graceInterval: 0)
        #expect(layout.apps[target] == nil)
        #expect(layout.tombstones.count == 1)

        let r = layout.reconcile(with: scan, grid: small, now: t0.addingTimeInterval(3600), graceInterval: 0)
        #expect(r.restored == ["Dois"])
        #expect(r.added.isEmpty)
        let back = layout.apps[target]
        #expect(back?.alias == "Dois" && back?.launchCount == 7)
        #expect(names(layout)[0][1] == "App 02")                    // voltou à posição 2
        #expect(layout.tombstones.isEmpty)
    }

    @Test func tombstoneRestoresIntoSurvivingFolder() {
        var (layout, scan) = layoutWithFolder()
        let victim = id(layout, "App 04")
        layout.reconcile(with: scan.filter { $0.name != "App 04" }, grid: small, now: t0, graceInterval: 0)
        #expect(layout.folders.values.first!.appIDs.count == 2)
        layout.reconcile(with: scan, grid: small, now: t0.addingTimeInterval(5), graceInterval: 0)
        #expect(layout.folders.values.first!.appIDs.contains(victim))
        #expect(layout.folders.values.first!.appIDs.count == 3)
    }

    @Test func hiddenFlagSurvivesRemovalAndReturn() {
        var layout = Layout.alphabetical(from: apps(3), grid: small)
        let target = id(layout, "App 02")
        layout.setHidden(true, appID: target, grid: small)
        let scan = apps(3)
        layout.reconcile(with: scan.filter { $0.name != "App 02" }, grid: small, now: t0, graceInterval: 0)
        layout.reconcile(with: scan, grid: small, now: t0.addingTimeInterval(1), graceInterval: 0)
        #expect(layout.apps[target]?.hidden == true)
        #expect(layout.placedAppIDs().contains(target) == false)
        #expect(layout.validate(grid: small).isEmpty)
    }

    @Test func emptyScanIsTreatedAsFailureAndRemovesNothing() {
        var layout = Layout.alphabetical(from: apps(4), grid: small)
        let r = layout.reconcile(with: [], grid: small, now: t0, graceInterval: 0)
        #expect(r.removed.isEmpty)
        #expect(layout.apps.count == 4)
    }

    @Test func tombstonesExpireAndRoundTripThroughJSON() throws {
        var layout = Layout.alphabetical(from: apps(3), grid: small)
        layout.reconcile(with: Array(apps(3).dropLast()), grid: small, now: t0, graceInterval: 0)
        #expect(layout.tombstones.count == 1)
        let data = try LayoutPersistence.encoder().encode(layout)
        let back = try LayoutPersistence.decoder().decode(Layout.self, from: data)
        #expect(back == layout)
        layout.reconcile(with: Array(apps(3).dropLast()), grid: small, now: t0.addingTimeInterval(40 * 86400), graceInterval: 0)
        #expect(layout.tombstones.isEmpty)
    }

    @MainActor @Test func storeKeepsFolderWhileAppIsTemporarilyGone() {
        let (layout, scan) = layoutWithFolder()
        let store = LayoutStore(fileURL: nil, grid: small, layout: layout)   // tolerância padrão (30 s)
        let report = store.reconcile(with: scan.filter { $0.name != "App 03" }, now: t0)
        #expect(report.pendingRemoval.count == 1)
        #expect(store.layout.folders.count == 1)
        store.reconcile(with: scan, now: t0.addingTimeInterval(2))
        #expect(store.layout == layout)
    }
}

// MARK: - P2

@Suite struct P2InvisibleCharactersTests {
    @Test func softHyphenAndZeroWidthDoNotBreakSearch() {
        let sys = SearchCandidate(id: UUID(), displayName: "Compartilha\u{00AD}mento de Tela", defaultName: "Compartilha\u{00AD}mento de Tela")
        let zw = SearchCandidate(id: UUID(), displayName: "Vis\u{200B}ual Studio\u{2060} Code", defaultName: "Vis\u{200B}ual Studio\u{2060} Code")
        #expect(FuzzyMatcher.bestMatch(query: "compartilhamento", candidate: sys)?.kind == .prefix)
        #expect(FuzzyMatcher.bestMatch(query: "compartilhamento de", candidate: sys) != nil)
        #expect(FuzzyMatcher.bestMatch(query: "visual", candidate: zw)?.kind == .prefix)
        #expect(FuzzyMatcher.bestMatch(query: "vsc", candidate: zw)?.kind == .initials)
        #expect(FuzzyMatcher.fold("a\u{200C}b\u{200D}c\u{FEFF}") == "abc")
        // consulta digitada com caractere invisível também funciona
        #expect(FuzzyMatcher.bestMatch(query: "saf\u{200B}ari", candidate: SearchCandidate(id: UUID(), displayName: "Safari", defaultName: "Safari")) != nil)
    }
}

// MARK: - P3 / P5 / P7

@MainActor
@Suite struct P3PersistenceTests {
    private func corruptFiles(in dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("layout.corrupt-") }
    }

    @Test func unreadableMainAndBackupAreQuarantinedNotOverwritten() throws {
        let t = TempDir()
        let url = t.url.appendingPathComponent("layout.json")
        let bak = LayoutPersistence.backupURL(for: url)
        try Data("{ principal quebrado".utf8).write(to: url)
        try Data("{ backup quebrado".utf8).write(to: bak)
        let store = LayoutStore(fileURL: url, grid: small)
        #expect(throws: (any Error).self) { try store.load() }
        #expect(store.loadNotice != nil)
        // nada foi tocado até agora
        #expect(try String(contentsOf: url, encoding: .utf8) == "{ principal quebrado")

        store.mutate { $0 = Layout.alphabetical(from: apps(2), grid: small) }
        store.flush()
        let kept = corruptFiles(in: t.url)
        #expect(kept.count == 2)
        let contents = try kept.map { try String(contentsOf: $0, encoding: .utf8) }.sorted()
        #expect(contents == ["{ backup quebrado", "{ principal quebrado"])
        #expect(try LayoutPersistence.read(from: url) != nil)      // o novo principal é válido
    }

    @Test func newerMainVersionDoesNotFallBackToOlderBackupAndIsPreserved() throws {
        let t = TempDir()
        let url = t.url.appendingPathComponent("layout.json")
        try LayoutPersistence.write(Layout.alphabetical(from: apps(3), grid: small), to: url)
        try LayoutPersistence.write(Layout.alphabetical(from: apps(3), grid: small), to: url)   // cria o .bak (versão atual)
        var newer = Layout.alphabetical(from: apps(4), grid: small)
        newer.version = Layout.currentVersion + 3
        try LayoutPersistence.write(newer, to: url, rotateBackup: false)
        let newerBytes = try Data(contentsOf: url)

        let store = LayoutStore(fileURL: url, grid: small)
        #expect(throws: LayoutPersistence.LoadError.self) { try store.load() }
        #expect(store.loadedFromBackup == false)

        store.mutate { $0 = Layout.alphabetical(from: apps(1), grid: small) }
        store.flush()
        let preserved = corruptFiles(in: t.url).first { !$0.lastPathComponent.contains(".bak") }
        #expect(preserved != nil)
        #expect(try Data(contentsOf: preserved!) == newerBytes)
    }

    @Test func fallbackToBackupIsExposedAndCorruptMainPreserved() throws {
        let t = TempDir()
        let url = t.url.appendingPathComponent("layout.json")
        let good = Layout.alphabetical(from: apps(3), grid: small)
        try LayoutPersistence.write(good, to: url)
        try LayoutPersistence.write(good, to: url)
        try Data("{ quebrado".utf8).write(to: url)
        let store = LayoutStore(fileURL: url, grid: small)
        #expect(try store.load())
        #expect(store.loadedFromBackup)
        #expect(store.loadNotice?.contains("cópia de segurança") == true)
        #expect(store.layout == good)

        store.mutate { $0.pages[0].slots.reverse() }
        store.flush()
        #expect(corruptFiles(in: t.url).count == 1)
        #expect(FileManager.default.fileExists(atPath: LayoutPersistence.backupURL(for: url).path))   // .bak intacto
    }

    @Test func loadNormalizesTheLayout() throws {
        let t = TempDir()
        let url = t.url.appendingPathComponent("layout.json")
        var broken = Layout.alphabetical(from: apps(3), grid: small)
        broken.pages = []                                  // apps visíveis fora da grade
        try LayoutPersistence.write(broken, to: url, rotateBackup: false)
        let store = LayoutStore(fileURL: url, grid: small)
        #expect(try store.load())
        #expect(store.layout.pages.count == 1 && store.layout.pages[0].slots.count == 3)
        #expect(store.layout.validate(grid: small).isEmpty)
    }

    @Test func undoReconcilesWithLastScan() {
        let scan = apps(4)
        let store = LayoutStore(fileURL: nil, grid: small, layout: Layout.alphabetical(from: scan, grid: small), missingGrace: 0)
        store.reconcile(with: scan)
        // operação destrutiva (snapshot guarda App 01..04)
        store.replace(with: Layout.alphabetical(from: [scanned("Outro")], grid: small))
        // enquanto isso o disco muda: App 04 some, "Novo" é instalado
        let newScan = Array(scan.dropLast()) + [scanned("Novo")]
        store.reconcile(with: newScan)
        #expect(store.undo())
        let all = Set(store.layout.apps.values.map(\.defaultName))
        #expect(all == ["App 01", "App 02", "App 03", "Novo"])      // sem o App 04 que já não existe, com o Novo
        #expect(store.layout.validate(grid: small).isEmpty)
    }

    @Test func backupIsRotatedOncePerSessionAndBeforeDestructiveOps() async throws {
        let t = TempDir()
        let url = t.url.appendingPathComponent("layout.json")
        let bak = LayoutPersistence.backupURL(for: url)
        let store = LayoutStore(fileURL: url, grid: small, layout: Layout.alphabetical(from: apps(3), grid: small))
        store.flush()                                               // 1ª gravação: nada para rotacionar
        for _ in 0..<5 { store.mutate { $0.pages[0].slots.reverse() }; store.flush() }
        #expect(!FileManager.default.fileExists(atPath: bak.path))  // gravações comuns não criam .bak
        let beforeDestructive = store.layout

        store.replace(with: Layout.alphabetical(from: apps(2), grid: small))
        store.flush()
        #expect(FileManager.default.fileExists(atPath: bak.path))
        let saved = try LayoutPersistence.decoder().decode(Layout.self, from: Data(contentsOf: bak))
        #expect(saved == beforeDestructive)                         // o .bak guarda o "antes"

        // gravações seguintes não sobrescrevem o .bak
        for _ in 0..<3 { store.mutate { $0.pages[0].slots.reverse() }; store.flush() }
        #expect(try LayoutPersistence.decoder().decode(Layout.self, from: Data(contentsOf: bak)) == beforeDestructive)
    }

    @Test func destructiveOpFlushesPendingEditsBeforeRotating() throws {
        let t = TempDir()
        let url = t.url.appendingPathComponent("layout.json")
        let store = LayoutStore(fileURL: url, grid: small, layout: Layout.alphabetical(from: apps(3), grid: small),
                                debounce: .seconds(30))
        store.flush()
        store.mutate { $0.pages[0].slots.reverse() }                // pendente (debounce longo)
        let pending = store.layout
        store.replace(with: Layout.alphabetical(from: apps(2), grid: small))
        store.flush()
        let bak = try LayoutPersistence.decoder().decode(Layout.self, from: Data(contentsOf: LayoutPersistence.backupURL(for: url)))
        #expect(bak == pending)
    }
}

// MARK: - P4

@Suite struct P4WatcherTests {
    final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var _v = false
        var value: Bool { lock.lock(); defer { lock.unlock() }; return _v }
        func set() { lock.lock(); _v = true; lock.unlock() }
    }
    final class Holder: @unchecked Sendable { var watcher: FSWatcher? }

    @Test func stopCalledFromInsideTheHandlerDoesNotDeadlock() async throws {
        let t = TempDir()
        let dir = t.sub("W")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let flag = Flag(), holder = Holder()
        let w = FSWatcher(paths: [dir.path], latency: 0.1) { _ in
            holder.watcher?.stop()          // dentro da própria fila
            holder.watcher?.stop()          // idempotente
            flag.set()
        }
        holder.watcher = w
        #expect(w.start())
        try await Task.sleep(for: .milliseconds(400))
        t.makeApp("W/X.app", bundleID: "t.x")
        for _ in 0..<60 where !flag.value { try await Task.sleep(for: .milliseconds(100)) }
        #expect(flag.value)
        if flag.value { w.stop() }          // só chama se não travou
    }
}

// MARK: - P6

@Suite struct P6JSONValueTests {
    @Test func doubleWithIntegralValueSurvivesRoundTripSemantically() throws {
        let settings: [String: JSONValue] = ["opacity": .double(1.0), "scale": .double(2.0), "x": .double(0.5)]
        let layout = Layout.alphabetical(from: apps(2), grid: small)
        let back = try BackupCodec.decode(BackupCodec.encode(BackupContents(layout: layout, settings: settings)))
        #expect(back.settings == settings)                          // igualdade numérica
        #expect(back.settings["opacity"]?.doubleValue == 1.0)
        #expect(back.settings["scale"]?.intValue == 2)
        #expect(back.settings["x"]?.doubleValue == 0.5)
        #expect(back.settings["x"]?.intValue == nil)
        #expect(JSONValue.int(1) == .double(1.0))
        #expect(JSONValue.int(1) != .double(1.5))
        #expect(JSONValue.string("1") != .int(1))
    }
}

// MARK: - P8

@Suite struct P8ValidateTests {
    @Test func detectsPageAboveCapacity() {
        var layout = Layout.alphabetical(from: apps(12), grid: small)
        #expect(layout.validate(grid: small).isEmpty)
        let extra = AppItem(bundleID: "x.extra", path: "/Applications/Extra.app", defaultName: "Extra")
        layout.apps[extra.id] = extra
        layout.pages[0].slots.append(.app(extra.id))                // 13 > 12
        #expect(layout.validate(grid: small).contains { $0.contains("acima da capacidade") })
        #expect(layout.validate().isEmpty)                          // sem grade, não há como saber
    }

    @Test func detectsOrphanFolderAndOversizedFolderPage() {
        var (layout, _) = layoutWithFolder()
        let fid = layout.folders.keys.first!
        let ids = layout.folders[fid]!.appIDs
        // pasta com página interna acima da capacidade
        let tiny = GridSpec(columns: 4, rows: 3)
        layout.folders[fid]!.pages = [ids + (0..<10).map { _ in UUID() }]
        #expect(layout.validate(grid: tiny).contains { $0.contains("pasta Trio") && $0.contains("acima da capacidade") })
        // pasta órfã
        var l2 = layoutWithFolder().0
        let orphan = Folder(name: "Órfã", pages: [[]])
        l2.folders[orphan.id] = orphan
        #expect(l2.validate(grid: small).contains { $0.contains("órfã") })
    }

    @Test func healthyLayoutPasses() {
        #expect(layoutWithFolder().0.validate(grid: small).isEmpty)
    }
}

// MARK: - Datas com fração de segundo

@Suite struct DateRoundTripTests {
    @Test func subSecondDatesSurviveLayoutAndBackupRoundTrip() throws {
        var layout = Layout.alphabetical(from: apps(2), grid: small)
        let id = layout.apps.keys.first!
        layout.apps[id]!.lastUsed = Date(timeIntervalSince1970: 1_700_000_000.123456)
        layout.apps[id]!.dateAdded = Date(timeIntervalSince1970: 1_600_000_000.5)
        let back = try LayoutPersistence.decoder().decode(Layout.self, from: LayoutPersistence.encoder().encode(layout))
        #expect(back == layout)
        let viaBackup = try BackupCodec.decode(BackupCodec.encode(BackupContents(layout: layout))).layout
        #expect(viaBackup == layout)
    }

    @Test func readsOldFilesWrittenWithPlainISO8601() throws {
        let json = #"{"version":1,"pages":[],"apps":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","path":"/A.app","defaultName":"A","hidden":false,"launchCount":0,"isAlias":false,"lastUsed":"2026-11-09T20:15:30Z"}],"folders":[]}"#
        let layout = try LayoutPersistence.decoder().decode(Layout.self, from: Data(json.utf8))
        #expect(layout.apps.values.first?.lastUsed == ISO8601DateFormatter().date(from: "2026-11-09T20:15:30Z"))
    }
}
