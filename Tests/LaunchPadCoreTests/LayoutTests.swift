import Testing
import Foundation
@testable import LaunchPadCore

private let small = GridSpec(columns: 4, rows: 3)   // capacidade 12

private func apps(_ n: Int, prefix: String = "App") -> [ScannedApp] {
    (1...n).map { scanned("\(prefix) \(String(format: "%02d", $0))") }
}

@Suite struct ReconcileTests {
    @Test func firstScanBuildsAlphabeticalLayoutAcrossPages() {
        let layout = Layout.alphabetical(from: apps(14).shuffled(), grid: small)
        #expect(layout.pages.count == 2)
        #expect(layout.pages[0].slots.count == 12)
        #expect(layout.pages[1].slots.count == 2)
        #expect(names(layout)[0].first == "App 01")
        #expect(names(layout)[1] == ["App 13", "App 14"])
        #expect(layout.validate().isEmpty)
    }

    @Test func newAppGoesToEndOfLastPage() {
        var layout = Layout.alphabetical(from: apps(5), grid: small)
        let report = layout.reconcile(with: apps(5) + [scanned("Zeta")], grid: small)
        #expect(report.added == ["Zeta"])
        #expect(names(layout) == [["App 01", "App 02", "App 03", "App 04", "App 05", "Zeta"]])
    }

    @Test func newAppCreatesPageWhenLastIsFull() {
        var layout = Layout.alphabetical(from: apps(12), grid: small)
        #expect(layout.pages.count == 1)
        layout.reconcile(with: apps(12) + [scanned("Extra")], grid: small)
        #expect(layout.pages.count == 2)
        #expect(names(layout)[1] == ["Extra"])
    }

    @Test func removedAppLeavesLayoutAndEmptyPageDisappears() {
        var layout = Layout.alphabetical(from: apps(13), grid: small)
        #expect(layout.pages.count == 2)
        let report = layout.reconcile(with: Array(apps(13).dropLast()), grid: small, graceInterval: 0)
        #expect(report.removed == ["App 13"])
        #expect(layout.pages.count == 1)
        #expect(layout.apps.count == 12)
        #expect(layout.validate().isEmpty)
    }

    @Test func secondReconcileIsANoOp() {
        let scan = apps(8)
        var layout = Layout.alphabetical(from: scan, grid: small)
        let before = layout
        let report = layout.reconcile(with: scan, grid: small)
        #expect(!report.hasChanges)
        #expect(report.updated == 0)
        #expect(layout == before)
    }

    @Test func keepsUserDataWhenAppUpdates() {
        let scan = apps(3)
        var layout = Layout.alphabetical(from: scan, grid: small)
        let id = layout.apps.values.first { $0.defaultName == "App 02" }!.id
        layout.apps[id]!.alias = "Meu app"
        layout.apps[id]!.launchCount = 7
        var moved = scan
        moved[1].path = "/Users/u/Applications/App 02.app"
        layout.reconcile(with: moved, grid: small)
        #expect(layout.apps[id]?.alias == "Meu app")
        #expect(layout.apps[id]?.launchCount == 7)
        #expect(layout.apps[id]?.path == "/Users/u/Applications/App 02.app")
    }

    @Test func appsWithoutBundleIDAreIdentifiedByPath() {
        let a = ScannedApp(path: "/Applications/Solta.app", bundleID: nil, name: "Solta")
        var layout = Layout.alphabetical(from: [a], grid: small)
        let id = layout.apps.keys.first!
        layout.reconcile(with: [a], grid: small)
        #expect(layout.apps.keys.first == id)
    }

    @Test func folderLeftWithOneAppDissolvesInPlace() {
        let scan = apps(5)
        var layout = Layout.alphabetical(from: scan, grid: small)
        // cria pasta com App 02 e App 03 no lugar do App 02
        let id2 = layout.apps.values.first { $0.defaultName == "App 02" }!.id
        let id3 = layout.apps.values.first { $0.defaultName == "App 03" }!.id
        let folder = Folder(name: "Duo", pages: [[id2, id3]])
        layout.folders[folder.id] = folder
        layout.pages[0].slots = [.app(layout.apps.values.first { $0.defaultName == "App 01" }!.id), .folder(folder.id)]
            + layout.pages[0].slots.filter { slot in
                if case .app(let i) = slot { return i != id2 && i != id3 && layout.apps[i]?.defaultName != "App 01" }
                return false
            }
        #expect(layout.validate().isEmpty)
        #expect(names(layout) == [["App 01", "[Duo: App 02,App 03]", "App 04", "App 05"]])

        // App 03 some do disco → pasta fica com 1 app → dissolve no mesmo lugar
        let report = layout.reconcile(with: scan.filter { $0.name != "App 03" }, grid: small, graceInterval: 0)
        #expect(report.dissolvedFolders == [DissolvedFolder(name: "Duo", appCount: 1)])
        #expect(layout.folders.isEmpty)
        #expect(names(layout) == [["App 01", "App 02", "App 04", "App 05"]])
        #expect(layout.validate().isEmpty)
    }

    @Test func folderLeftEmptyDisappears() {
        let scan = apps(3)
        var layout = Layout.alphabetical(from: scan, grid: small)
        let ids = layout.pages[0].slots.compactMap { slot -> UUID? in if case .app(let i) = slot { return i } else { return nil } }
        let folder = Folder(name: "Vai sumir", pages: [[ids[0], ids[1]]])
        layout.folders[folder.id] = folder
        layout.pages[0].slots = [.folder(folder.id), .app(ids[2])]
        layout.reconcile(with: [scan[2]], grid: small, graceInterval: 0)
        #expect(layout.folders.isEmpty)
        #expect(names(layout) == [["App 03"]])
    }

    @Test func hiddenAppStaysOutOfGridAndComesBackWhenUnhidden() {
        let scan = apps(4)
        var layout = Layout.alphabetical(from: scan, grid: small)
        let id = layout.apps.values.first { $0.defaultName == "App 02" }!.id
        layout.setHidden(true, appID: id, grid: small)
        #expect(names(layout) == [["App 01", "App 03", "App 04"]])
        layout.reconcile(with: scan, grid: small)
        #expect(names(layout) == [["App 01", "App 03", "App 04"]])   // reconcile não a traz de volta
        #expect(layout.hiddenApps.count == 1)
        layout.setHidden(false, appID: id, grid: small)
        #expect(names(layout) == [["App 01", "App 03", "App 04", "App 02"]])
        #expect(layout.validate().isEmpty)
    }

    @Test func repairsDuplicatesAndDanglingReferences() {
        let scan = apps(3)
        var layout = Layout.alphabetical(from: scan, grid: small)
        let first = layout.pages[0].slots[0]
        layout.pages[0].slots.append(first)                 // duplicado
        layout.pages[0].slots.append(.app(UUID()))          // referência solta
        layout.pages[0].slots.append(.folder(UUID()))       // pasta inexistente
        #expect(!layout.validate().isEmpty)
        layout.normalize(grid: small)
        #expect(layout.validate().isEmpty)
        #expect(layout.pages[0].slots.count == 3)
    }

    @Test func dissolveFolderManuallyPutsAppsWhereTheFolderWas() {
        let scan = apps(6)
        var layout = Layout.alphabetical(from: scan, grid: small)
        let ids = layout.pages[0].slots.compactMap { slot -> UUID? in if case .app(let i) = slot { return i } else { return nil } }
        let f = Folder(name: "Trio", pages: [[ids[1], ids[2], ids[3]]])
        layout.folders[f.id] = f
        layout.pages[0].slots = [.app(ids[0]), .folder(f.id), .app(ids[4]), .app(ids[5])]
        layout.dissolveFolder(f.id, grid: small)
        #expect(names(layout) == [["App 01", "App 02", "App 03", "App 04", "App 05", "App 06"]])
    }

    @Test func overflowFlowsToNextPage() {
        var layout = Layout.alphabetical(from: apps(12), grid: small)
        let id = layout.apps.values.first { $0.defaultName == "App 12" }!.id
        // força estouro inserindo um item extra no início
        let extra = scanned("Intruso").makeAppItem()
        layout.apps[extra.id] = extra
        layout.pages[0].slots.insert(.app(extra.id), at: 0)
        layout.repaginate(grid: small)
        #expect(layout.pages.count == 2)
        #expect(layout.pages[0].slots.count == 12)
        #expect(layout.pages[1].slots == [.app(id)])
    }

    @Test func layoutJSONRoundTrip() throws {
        var layout = Layout.alphabetical(from: apps(5), grid: small)
        let ids = layout.pages[0].slots.compactMap { slot -> UUID? in if case .app(let i) = slot { return i } else { return nil } }
        let f = Folder(name: "Pasta", pages: [[ids[0], ids[1]]])
        layout.folders[f.id] = f
        layout.pages[0].slots = [.folder(f.id), .empty] + ids.dropFirst(2).map { Slot.app($0) }
        let data = try LayoutPersistence.encoder().encode(layout)
        let back = try LayoutPersistence.decoder().decode(Layout.self, from: data)
        #expect(back == layout)
    }
}

@MainActor
@Suite struct LayoutStoreTests {
    @Test func undoRestoresPreviousLayouts() {
        let store = LayoutStore(fileURL: nil, grid: small, layout: Layout.alphabetical(from: apps(4), grid: small))
        let original = store.layout
        #expect(!store.canUndo)
        store.replace(with: Layout.alphabetical(from: apps(2, prefix: "Outro"), grid: small))
        #expect(store.canUndo)
        #expect(store.layout != original)
        #expect(store.undo())
        #expect(store.layout == original)
        #expect(!store.canUndo)
        #expect(!store.undo())   // pilha vazia
    }

    @Test func undoKeepsSeveralLevelsUpToLimit() {
        let store = LayoutStore(fileURL: nil, grid: small, layout: Layout.alphabetical(from: apps(4), grid: small))
        let original = store.layout
        let second = Layout.alphabetical(from: apps(2, prefix: "B"), grid: small)
        store.replace(with: second)
        store.replace(with: Layout.alphabetical(from: apps(3, prefix: "C"), grid: small))
        #expect(store.undo())
        #expect(store.layout == second)
        #expect(store.canUndo)
        #expect(store.undo())
        #expect(store.layout == original)
        #expect(!store.canUndo)
        for i in 0..<(LayoutStore.undoLimit + 5) { store.replace(with: Layout.alphabetical(from: apps(1 + i % 3, prefix: "L\(i)"), grid: small)) }
        var steps = 0
        while store.undo() { steps += 1 }
        #expect(steps == LayoutStore.undoLimit)
    }

    @Test func plainMutationDoesNotCreateUndo() {
        let store = LayoutStore(fileURL: nil, grid: small, layout: Layout.alphabetical(from: apps(3), grid: small))
        store.mutate { $0.pages[0].slots.reverse() }
        #expect(!store.canUndo)
    }

    @Test func storeReconcileAddsAndRemoves() {
        let store = LayoutStore(fileURL: nil, grid: small, layout: Layout.alphabetical(from: apps(3), grid: small), missingGrace: 0)
        let report = store.reconcile(with: [scanned("App 01"), scanned("Novo")])
        #expect(report.added == ["Novo"])
        #expect(report.removed == ["App 02", "App 03"])
        #expect(names(store.layout) == [["App 01", "Novo"]])
    }

    @Test func savesWithDebounceAndRotatesBackup() async throws {
        let t = TempDir()
        let url = t.url.appendingPathComponent("Support/layout.json")
        let store = LayoutStore(fileURL: url, grid: small, layout: Layout.alphabetical(from: apps(3), grid: small),
                                debounce: .milliseconds(80))
        store.mutate { $0.pages[0].slots.reverse() }
        store.mutate { $0.pages[0].slots.reverse() }
        #expect(!FileManager.default.fileExists(atPath: url.path))   // ainda dentro do debounce
        try await Task.sleep(for: .milliseconds(400))
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(!FileManager.default.fileExists(atPath: LayoutPersistence.backupURL(for: url).path))

        store.replace(with: Layout.alphabetical(from: apps(2, prefix: "Segundo"), grid: small))
        store.flush()
        #expect(FileManager.default.fileExists(atPath: LayoutPersistence.backupURL(for: url).path))

        let reloaded = LayoutStore(fileURL: url, grid: small)
        #expect(try reloaded.load())
        #expect(reloaded.layout == store.layout)
    }

    @Test func fallsBackToBackupWhenMainFileIsCorrupted() throws {
        let t = TempDir()
        let url = t.url.appendingPathComponent("layout.json")
        let good = Layout.alphabetical(from: apps(3), grid: small)
        try LayoutPersistence.write(good, to: url)
        try LayoutPersistence.write(good, to: url)          // cria o .bak
        try Data("{ quebrado".utf8).write(to: url)
        let store = LayoutStore(fileURL: url, grid: small)
        #expect(try store.load())
        #expect(store.layout == good)
    }

    @Test func loadReturnsFalseOnFirstRun() throws {
        let t = TempDir()
        let store = LayoutStore(fileURL: t.url.appendingPathComponent("nada.json"))
        #expect(try store.load() == false)
    }

    @Test func refusesNewerLayoutVersion() throws {
        let t = TempDir()
        let url = t.url.appendingPathComponent("layout.json")
        var newer = Layout()
        newer.version = Layout.currentVersion + 5
        try LayoutPersistence.write(newer, to: url)
        let store = LayoutStore(fileURL: url)
        #expect(throws: LayoutPersistence.LoadError.self) { try store.load() }
    }
}
