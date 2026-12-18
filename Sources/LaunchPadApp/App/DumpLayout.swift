import Foundation
import LaunchPadCore

/// `LaunchPad --dump-layout [--db <caminho>] [--grid CxL]`
/// Faz o scan, lê o banco do Launchpad do sistema (a partir de uma CÓPIA temporária), monta o layout
/// e imprime páginas/pastas/apps, comparando com o número de apps achados no scan. Não grava nada.
enum DumpLayout {
    static func run(arguments: [String]) -> Int32 {
        var dbURL: URL? = SystemLaunchpadImporter.systemDatabaseURL()
        var grid = GridSpec.standard
        var i = 0
        while i < arguments.count {
            switch arguments[i] {
            case "--db" where i + 1 < arguments.count:
                dbURL = URL(fileURLWithPath: arguments[i + 1]); i += 1
            case "--grid" where i + 1 < arguments.count:
                let parts = arguments[i + 1].lowercased().split(separator: "x").compactMap { Int($0) }
                if parts.count == 2 { grid = GridSpec(columns: parts[0], rows: parts[1]) }
                i += 1
            default: break
            }
            i += 1
        }

        let scanner = AppScanner()
        let scan = scanner.scan()
        print("== Scan de apps")
        for source in scanner.sources {
            print("   fonte: \(source.url.path) (até \(source.maxDepth) níveis)")
        }
        print("   apps encontrados (após deduplicação): \(scan.count)")
        print("   por alias/symlink: \(scan.filter(\.isAlias).count)")
        if arguments.contains("--list-scan") {
            for a in scan { print("   scan: \(a.name) | \(a.bundleID ?? "-") | \(a.path)\(a.path == a.resolvedPath ? "" : " -> " + a.resolvedPath)\(a.isAlias ? " [alias]" : "")") }
        }

        guard let dbURL else {
            print("erro: não encontrei o diretório de usuário do sistema.")
            return 1
        }
        print("\n== Banco do Launchpad do sistema")
        print("   origem (nunca aberta diretamente, só copiada): \(dbURL.path)")

        let result: (layout: Layout, report: ImportReport, imported: ImportedLaunchpad)
        do {
            result = try SystemLaunchpadImporter.importSystemLaunchpad(scanned: scan, grid: grid, databaseURL: dbURL)
        } catch {
            print("erro: \(error.localizedDescription)")
            return 1
        }
        let (layout, report, imported) = result

        print("   no banco: \(imported.pages.count) páginas, \(imported.folderCount) pastas, \(imported.appCount) apps")
        print("\n== Layout importado (grade \(grid.columns)×\(grid.rows))")
        for (pi, page) in layout.pages.enumerated() {
            print("   Página \(pi + 1) (\(page.slots.count) itens)")
            for slot in page.slots {
                switch slot {
                case .app(let id):
                    if let a = layout.apps[id] { print("      · \(a.displayName)  [\(a.bundleID ?? "sem bundle id")]") }
                case .folder(let fid):
                    guard let f = layout.folders[fid] else { continue }
                    print("      ▸ Pasta \"\(f.name)\" (\(f.appIDs.count) apps, \(f.pages.count) pág.)")
                    for aid in f.appIDs {
                        if let a = layout.apps[aid] { print("           - \(a.displayName)  [\(a.bundleID ?? "sem bundle id")]") }
                    }
                case .empty: print("      · (vazio)")
                }
            }
        }

        let inFolders = layout.folders.values.reduce(0) { $0 + $1.appIDs.count }
        let onGrid = layout.placedAppCount - inFolders
        print("\n== Contagens")
        print("   páginas:                     \(layout.pages.count)")
        print("   pastas:                      \(layout.folders.count)")
        print("   apps na grade:               \(onGrid)")
        print("   apps dentro de pastas:       \(inFolders)")
        print("   apps no layout (total):      \(layout.placedAppCount)")
        print("   apps encontrados no scan:    \(scan.count)")
        print("   do banco, casaram no scan:   \(report.matchedApps)")
        print("   do banco, já não instalados: \(report.droppedTitles.count)")
        print("   instalados fora do banco:    \(report.appendedTitles.count) (foram para o fim)")
        print("   bundle ids repetidos no BD:  \(report.duplicateBundleIDs.count)")
        let consistent = layout.placedAppCount == scan.count && layout.validate(grid: grid).isEmpty
        print("   coerência (layout == scan, sem violações): \(consistent ? "SIM" : "NÃO")")

        if !report.droppedTitles.isEmpty { print("\n   descartados (não instalados): \(report.droppedTitles.joined(separator: ", "))") }
        if !report.appendedTitles.isEmpty { print("   adicionados ao fim: \(report.appendedTitles.joined(separator: ", "))") }
        if !report.dissolvedFolders.isEmpty {
            print("   pastas desfeitas: " + report.dissolvedFolders.map { "\($0.name) (\($0.appCount) app)" }.joined(separator: ", "))
        }
        for w in report.warnings { print("   aviso: \(w)") }
        let problems = layout.validate(grid: grid)
        if !problems.isEmpty { print("\n   VIOLAÇÕES DE INTEGRIDADE:"); problems.forEach { print("     - \($0)") } }
        return consistent ? 0 : 2
    }
}
