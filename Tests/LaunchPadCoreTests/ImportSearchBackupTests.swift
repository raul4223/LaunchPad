import Testing
import Foundation
@testable import LaunchPadCore

@Suite struct SystemImporterTests {
    /// Banco de exemplo: 2 páginas; a 1ª tem um app, uma pasta e um app que não existe mais.
    private func makeSample(_ t: TempDir) -> SampleLaunchpadDB {
        let db = SampleLaunchpadDB(in: t)
        let p1 = db.page(ordering: 1)
        let p2 = db.page(ordering: 2)
        db.app(page: p1, ordering: 0, title: "Safari", bundle: "com.apple.Safari")
        db.app(page: p1, ordering: 1, title: "Sumiu", bundle: "com.gone.app")
        let f = db.folder(page: p1, ordering: 2, title: "Jogos")
        let fp = db.page(parent: f, ordering: 0)
        db.app(page: fp, ordering: 0, title: "Xadrez", bundle: "com.apple.Chess")
        db.app(page: fp, ordering: 1, title: "Steam", bundle: "com.valve.steam")
        db.app(page: p2, ordering: 0, title: "Notas", bundle: "com.apple.Notes")
        db.app(page: p2, ordering: 1, title: "Safari de novo", bundle: "com.apple.Safari")   // duplicado no banco
        // pasta com apenas 1 app instalado (o outro foi removido): deve dissolver
        let f2 = db.folder(page: p2, ordering: 2, title: "Quase vazia")
        let fp2 = db.page(parent: f2, ordering: 0)
        db.app(page: fp2, ordering: 0, title: "Calc", bundle: "com.apple.calculator")
        db.app(page: fp2, ordering: 1, title: "Removido", bundle: "com.removed")
        // item de página "holding" (recém-instalado): ignorado
        let holding = db.page(parent: 6, ordering: 0)
        db.app(page: holding, ordering: 0, title: "Holding", bundle: "com.holding.app")
        return db
    }

    private let installed = [
        scanned("Safari", bundle: "com.apple.Safari"), scanned("Xadrez", bundle: "com.apple.Chess"),
        scanned("Steam", bundle: "com.valve.steam"), scanned("Notas", bundle: "com.apple.Notes"),
        scanned("Calculadora", bundle: "com.apple.calculator"),
        scanned("Novo App", bundle: "com.novo.app"), scanned("Holding", bundle: "com.holding.app"),
    ]

    @Test func readsHierarchyIgnoringHoldingPages() throws {
        let t = TempDir()
        let db = makeSample(t)
        let imported = try SystemLaunchpadImporter.readCopy(at: db.url)
        #expect(imported.pages.count == 2)
        #expect(imported.folderCount == 2)
        // Safari, Sumiu, (Xadrez, Steam) | Notas, Safari de novo, (Calc, Removido)
        #expect(imported.appCount == 8)
        #expect(imported.pages[0].count == 3)
    }

    @Test func buildLayoutMapsByBundleIDDropsMissingAndAppendsNew() throws {
        let t = TempDir()
        let db = makeSample(t)
        let imported = try SystemLaunchpadImporter.readCopy(at: db.url)
        let (layout, report) = SystemLaunchpadImporter.buildLayout(from: imported, scanned: installed, grid: .standard)

        // pasta "Quase vazia" ficou com 1 app e dissolveu; os novos vão para o fim, em ordem alfabética
        #expect(names(layout) == [
            ["Safari", "[Jogos: Xadrez,Steam]"],
            ["Notas", "Calculadora", "Holding", "Novo App"],
        ])
        #expect(layout.folders.count == 1)
        #expect(report.droppedTitles.sorted() == ["Removido", "Sumiu"])
        #expect(report.duplicateBundleIDs == ["com.apple.Safari"])
        #expect(report.appendedTitles == ["Holding", "Novo App"])
        #expect(report.dissolvedFolders == [DissolvedFolder(name: "Quase vazia", appCount: 1)])
        #expect(report.matchedApps == 5)
        #expect(layout.validate().isEmpty)
        #expect(layout.apps.count == installed.count)
    }

    @Test func redistributesAndWarnsWhenPageExceedsGrid() throws {
        let t = TempDir()
        let db = SampleLaunchpadDB(in: t)
        let p = db.page(ordering: 1)
        var scan: [ScannedApp] = []
        for i in 1...20 {
            db.app(page: p, ordering: i, title: "A\(i)", bundle: "b.\(i)")
            scan.append(scanned("A\(i)", bundle: "b.\(i)"))
        }
        let imported = try SystemLaunchpadImporter.readCopy(at: db.url)
        let (layout, report) = SystemLaunchpadImporter.buildLayout(from: imported, scanned: scan, grid: GridSpec(columns: 4, rows: 3))
        #expect(layout.pages.map { $0.slots.count } == [12, 8])
        #expect(report.warnings.contains { $0.contains("20") && $0.contains("4×3") })
        // a ordem original foi preservada
        #expect(names(layout)[0].first == "A1")
        #expect(names(layout)[1].last == "A20")
    }

    @Test func readSnapshotWorksOnACopyAndLeavesOriginalUntouched() throws {
        let t = TempDir()
        let db = makeSample(t)
        let before = try Data(contentsOf: db.url)
        let tmpBefore = try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)
            .filter { $0.hasPrefix("launchpad-import-") }
        let imported = try SystemLaunchpadImporter.readSnapshot(databaseURL: db.url)
        #expect(imported.appCount == 8)
        #expect(try Data(contentsOf: db.url) == before)
        let tmpAfter = try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)
            .filter { $0.hasPrefix("launchpad-import-") }
        #expect(tmpAfter.count == tmpBefore.count)   // a cópia temporária foi apagada
    }

    @Test func missingDatabaseGivesPortugueseError() {
        let url = URL(fileURLWithPath: "/nao/existe/db")
        #expect(throws: SystemLaunchpadImporter.ImportError.self) { try SystemLaunchpadImporter.readSnapshot(databaseURL: url) }
    }

    @Test func rejectsFileThatIsNotALaunchpadDatabase() throws {
        let t = TempDir()
        let url = t.url.appendingPathComponent("lixo")
        try Data("isto não é sqlite".utf8).write(to: url)
        #expect(throws: (any Error).self) { try SystemLaunchpadImporter.readCopy(at: url) }
    }
}

@Suite struct FuzzyMatcherTests {
    private func cands(_ names: [String], alias: [String: String] = [:]) -> [SearchCandidate] {
        names.map { SearchCandidate(id: UUID(), displayName: alias[$0] ?? $0, defaultName: $0, alias: alias[$0]) }
    }
    private func ranked(_ q: String, _ c: [SearchCandidate]) -> [String] {
        FuzzyMatcher.rank(query: q, in: c).map { m in c.first { $0.id == m.id }!.defaultName }
    }

    @Test func initialsFindVisualStudioCode() {
        let c = cands(["Safari", "Visual Studio Code", "Vivaldi"])
        #expect(ranked("vsc", c) == ["Visual Studio Code"])
    }

    @Test func prefixBeatsInitialsBeatsWordStartBeatsSubstring() {
        let c = cands(["Estudio Sonoro", "Visual Studio Code", "Studio One", "Pro Studio", "Fotostudio X"])
        // "studio": prefixo (Studio One) > início de palavra (Visual Studio Code, Pro Studio) > substring (Fotostudio X)
        let r = ranked("studio", c)
        #expect(r.first == "Studio One")
        #expect(Set(r[1...2]) == ["Visual Studio Code", "Pro Studio"])
        #expect(r.last == "Fotostudio X")
        // "es": prefixo (Estudio Sonoro) > iniciais (Visual... não) ...
        #expect(ranked("es", c).first == "Estudio Sonoro")
    }

    @Test func initialsRankAbovePlainWordStart() {
        let c = cands(["Studio Visual Code", "Visual Studio Code"])
        // "vsc" só casa por iniciais com Visual Studio Code
        #expect(ranked("vsc", c) == ["Visual Studio Code"])
        // "vs": iniciais de "Visual Studio Code" (tipo 1) vencem início de palavra em "Studio Visual Code" (tipo 2: "visual")
        let c2 = cands(["Studio Visual Code", "Visual Studio Code"])
        #expect(ranked("vs", c2).first == "Visual Studio Code")
    }

    @Test func camelCaseHumpsMatch() {
        let c = cands(["GarageBand", "Brand Manager Pro", "Hyperband"])
        let r = ranked("band", c)
        #expect(r.first == "GarageBand")          // início de corcova camelCase
        #expect(r.last == "Hyperband")            // substring
        #expect(!r.isEmpty)
        #expect(ranked("gb", c).first == "GarageBand")   // iniciais das corcovas
    }

    @Test func ignoresAccentsAndCase() {
        let c = cands(["Calendário", "Relógio", "Conversão"])
        #expect(ranked("CALENDARIO", c) == ["Calendário"])
        #expect(ranked("relogio", c) == ["Relógio"])
        #expect(ranked("conv", c) == ["Conversão"])
    }

    @Test func matchesAliasAndDefaultName() {
        let id = UUID()
        let c = SearchCandidate(id: id, displayName: "Navegador", defaultName: "Brave Browser", alias: "Navegador")
        #expect(FuzzyMatcher.bestMatch(query: "nav", candidate: c)?.kind == .prefix)
        #expect(FuzzyMatcher.bestMatch(query: "brave", candidate: c)?.kind == .prefix)   // nome padrão ainda casa
        #expect(FuzzyMatcher.bestMatch(query: "zzz", candidate: c) == nil)
    }

    @Test func safEnterOpensSafariFirst() {
        let c = cands(["Safari", "Samsung Magician", "Spotify", "Isafe", "Notas"])
        #expect(ranked("saf", c).first == "Safari")
        #expect(ranked("saf", c).contains("Isafe"))   // substring, mas por último
        #expect(ranked("saf", c).last == "Isafe")
    }

    @Test func shorterNameWinsInsideSameTier() {
        let c = cands(["Safari Technology Preview", "Safari"])
        #expect(ranked("saf", c) == ["Safari", "Safari Technology Preview"])
    }

    @Test func emptyQueryMatchesNothing() {
        #expect(FuzzyMatcher.rank(query: "  ", in: cands(["A"])).isEmpty)
    }

    @Test func wordSplitting() {
        #expect(FuzzyMatcher.words("GarageBand") == ["Garage", "Band"])
        #expect(FuzzyMatcher.words("XMLParser") == ["XML", "Parser"])
        #expect(FuzzyMatcher.words("Visual Studio Code") == ["Visual", "Studio", "Code"])
        #expect(FuzzyMatcher.words("iMovie") == ["i", "Movie"])
        #expect(FuzzyMatcher.words("Geekbench 6") == ["Geekbench", "6"])
    }
}

@Suite struct BackupCodecTests {
    private func sampleLayout() -> Layout {
        var layout = Layout.alphabetical(from: (1...5).map { scanned("App \($0)") }, grid: .standard)
        let ids = layout.pages[0].slots.compactMap { slot -> UUID? in if case .app(let i) = slot { return i } else { return nil } }
        let f = Folder(name: "Pasta", pages: [[ids[0], ids[1]]])
        layout.folders[f.id] = f
        layout.pages[0].slots = [.folder(f.id)] + ids.dropFirst(2).map { Slot.app($0) }
        let hid = ids[4]
        layout.apps[hid]!.alias = "Apelido"
        layout.setHidden(true, appID: hid, grid: .standard)
        return layout
    }

    @Test func roundTripPreservesEverything() throws {
        let contents = BackupContents(
            layout: sampleLayout(),
            settings: ["gridColumns": .int(7), "theme": .string("escuro"), "blur": .bool(true), "opacity": .double(0.25),
                       "nested": .object(["a": .array([.int(1), .null])])],
            createdAt: Date(timeIntervalSince1970: 1_800_000_000), appVersion: "0.1")
        let data = try BackupCodec.encode(contents)
        let back = try BackupCodec.decode(data)
        #expect(back == contents)
        #expect(back.layout.validate().isEmpty)
    }

    @Test func rejectsFilesThatAreNotBackups() {
        #expect(throws: BackupError.notABackup) { try BackupCodec.decode(Data("{}".utf8)) }
        #expect(throws: BackupError.notABackup) { try BackupCodec.decode(Data("lixo".utf8)) }
        #expect(throws: BackupError.notABackup) { try BackupCodec.decode(Data(#"{"format":"outro"}"#.utf8)) }
    }

    @Test func rejectsNewerFormat() {
        let json = #"{"format":"launchpad-backup","formatVersion":99}"#
        #expect(throws: BackupError.newerFormat(99)) { try BackupCodec.decode(Data(json.utf8)) }
    }

    @Test func rejectsCorruptedLayout() throws {
        var layout = sampleLayout()
        layout.pages[0].slots.append(.app(UUID()))     // referência inexistente
        let data = try BackupCodec.encode(BackupContents(layout: layout))
        #expect(throws: BackupError.self) { try BackupCodec.decode(data) }
    }

    @Test func errorMessagesArePortuguese() {
        #expect(BackupError.notABackup.errorDescription?.contains("backup do LaunchPad") == true)
    }
}
