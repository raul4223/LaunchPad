// CoreCheck: verificação rápida do núcleo por asserts, sem depender de `swift test`.
// A suíte completa está em Tests/LaunchPadCoreTests (rode `swift test`); aqui ficam só as regras principais.
import Foundation
import LaunchPadCore

var checks = 0
@MainActor func check(_ cond: @autoclosure () -> Bool, _ what: String, line: Int = #line) {
    checks += 1
    if cond() { print("ok   \(what)") } else { print("FALHOU (linha \(line)): \(what)"); exit(1) }
}
func app(_ name: String, path: String? = nil, resolved: String? = nil) -> ScannedApp {
    let p = path ?? "/Applications/\(name).app"
    return ScannedApp(path: p, resolvedPath: resolved ?? p, bundleID: "check.\(name.lowercased())", name: name)
}

let grid = GridSpec(columns: 4, rows: 3)

// dedup
check(Dedup.apply([app("A", resolved: "/r/A.app"), app("B", resolved: "/r/A.app")]).count == 1, "dedup por caminho real")
check(Dedup.apply([app("H"), app("I", path: "/Applications/H.app/Contents/I.app")]).count == 1, ".app dentro de .app é ignorado")

// reconciliação
let scan = (1...13).map { app("App \(String(format: "%02d", $0))") }
var layout = Layout.alphabetical(from: scan, grid: grid)
check(layout.pages.count == 2 && layout.validate().isEmpty, "layout inicial alfabético em 2 páginas, íntegro")
var report = layout.reconcile(with: Array(scan.dropLast()), grid: grid, graceInterval: 0)
check(report.removed == ["App 13"] && layout.pages.count == 1, "app removido sai; página vazia some")
report = layout.reconcile(with: scan + [app("Zeta")], grid: grid)
check(Set(report.added + report.restored) == ["App 13", "Zeta"], "apps novos (e o que voltou) entram")

// pasta com 1 app dissolve
var l2 = Layout.alphabetical(from: Array(scan.prefix(3)), grid: grid)
let ids = l2.pages[0].slots.compactMap { s -> UUID? in if case .app(let i) = s { return i } else { return nil } }
let folder = Folder(name: "Duo", pages: [[ids[0], ids[1]]])
l2.folders[folder.id] = folder
l2.pages[0].slots = [.folder(folder.id), .app(ids[2])]
check(l2.validate().isEmpty, "layout com pasta é íntegro")
l2.reconcile(with: [scan[0], scan[2]], grid: grid, graceInterval: 0)
check(l2.folders.isEmpty && l2.pages[0].slots.count == 2, "pasta que fica com 1 app dissolve")

// busca
let cands = ["Safari", "Visual Studio Code", "Notas"].map { SearchCandidate(id: UUID(), displayName: $0, defaultName: $0) }
func top(_ q: String) -> String? { FuzzyMatcher.rank(query: q, in: cands).first.flatMap { m in cands.first { $0.id == m.id }?.defaultName } }
check(top("saf") == "Safari", "busca: saf → Safari")
check(top("vsc") == "Visual Studio Code", "busca: vsc → Visual Studio Code")

// backup
let data = try BackupCodec.encode(BackupContents(layout: layout, settings: ["x": .int(1)]))
let restored = try BackupCodec.decode(data)
check(restored.layout == layout, "backup ida e volta idêntico")

print("CoreCheck: \(checks) verificações OK")
