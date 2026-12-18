import Foundation
import SQLite3

/// Foto do Launchpad do sistema, lida do banco SQLite (esquema verificado na máquina em 2026-11-09):
///
///     items(rowid, uuid, flags, type, parent_id, ordering)
///     apps(item_id, title, bundleid, storeid, category_id, moddate, bookmark)
///     groups(item_id, category_id, title)
///     dbinfo(key, value)   -- 'launchpad_root' = rowid da raiz
///
/// `items.type`: 1 = raiz, 2 = pasta (grupo), 3 = página, 4 = app, 5 = app em download.
/// Hierarquia: raiz → páginas → (app | pasta → páginas → apps), ordenados por `ordering`.
/// Páginas "holding" (uuid HOLDINGPAGE*, filhas de raízes extras) guardam apps recém-instalados/versionamento e são ignoradas.
public struct ImportedLaunchpad: Equatable, Sendable {
    public struct App: Equatable, Sendable {
        public let bundleID: String
        public let title: String
        public init(bundleID: String, title: String) { self.bundleID = bundleID; self.title = title }
    }
    public enum Item: Equatable, Sendable {
        case app(App)
        case folder(title: String, pages: [[App]])
    }
    public var pages: [[Item]]
    public init(pages: [[Item]]) { self.pages = pages }

    public var appCount: Int {
        pages.reduce(0) { total, page in
            total + page.reduce(0) { n, item in
                switch item {
                case .app: return n + 1
                case .folder(_, let fp): return n + fp.reduce(0) { $0 + $1.count }
                }
            }
        }
    }
    public var folderCount: Int {
        pages.reduce(0) { $0 + $1.filter { if case .folder = $0 { return true } else { return false } }.count }
    }
}

public struct ImportReport: Equatable, Sendable {
    /// Apps do banco presentes no scan e posicionados.
    public var matchedApps = 0
    /// Apps do banco que já não existem no disco (descartados).
    public var droppedTitles: [String] = []
    /// Apps instalados que não estavam no banco (foram para o fim).
    public var appendedTitles: [String] = []
    /// Bundle ids repetidos no banco (a 1ª ocorrência vale).
    public var duplicateBundleIDs: [String] = []
    /// Pastas dissolvidas por ficarem com menos de 2 apps.
    public var dissolvedFolders: [DissolvedFolder] = []
    /// Avisos para mostrar ao usuário (pt-BR).
    public var warnings: [String] = []
}

public enum SystemLaunchpadImporter {
    public enum ImportError: Error, LocalizedError {
        case databaseNotFound(String)
        case cannotOpen(String)
        case unexpectedSchema(String)
        case copyFailed(String)

        public var errorDescription: String? {
            switch self {
            case .databaseNotFound(let p): return "Não encontrei o banco do Launchpad do sistema em \(p)."
            case .cannotOpen(let m): return "Não foi possível abrir o banco do Launchpad: \(m)"
            case .unexpectedSchema(let m): return "O banco do Launchpad tem um formato inesperado: \(m)"
            case .copyFailed(let m): return "Não foi possível copiar o banco do Launchpad: \(m)"
            }
        }
    }

    /// `$(getconf DARWIN_USER_DIR)com.apple.dock.launchpad/db/db`
    public static func systemDatabaseURL() -> URL? {
        var buf = [CChar](repeating: 0, count: 1024)
        guard confstr(_CS_DARWIN_USER_DIR, &buf, buf.count) > 0 else { return nil }
        let path = String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return URL(fileURLWithPath: path, isDirectory: true)
            .appendingPathComponent("com.apple.dock.launchpad/db/db")
    }

    // MARK: - Leitura

    /// Copia `db`, `db-wal` e `db-shm` para um diretório temporário, abre a CÓPIA somente leitura e lê a hierarquia.
    /// O banco original nunca é aberto.
    public static func readSnapshot(databaseURL: URL) throws -> ImportedLaunchpad {
        let fm = FileManager.default
        guard fm.fileExists(atPath: databaseURL.path) else { throw ImportError.databaseNotFound(databaseURL.path) }

        let tmp = fm.temporaryDirectory.appendingPathComponent("launchpad-import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let copyURL = tmp.appendingPathComponent("db")
        do {
            for suffix in ["", "-wal", "-shm"] {
                let src = URL(fileURLWithPath: databaseURL.path + suffix)
                if fm.fileExists(atPath: src.path) {
                    try fm.copyItem(at: src, to: URL(fileURLWithPath: copyURL.path + suffix))
                }
            }
        } catch {
            throw ImportError.copyFailed(error.localizedDescription)
        }
        return try readCopy(at: copyURL)
    }

    /// Lê um banco que já é uma cópia (também usado pelos testes com um banco de exemplo).
    public static func readCopy(at url: URL) throws -> ImportedLaunchpad {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "erro desconhecido"
            sqlite3_close(db)
            throw ImportError.cannotOpen(msg)
        }
        defer { sqlite3_close(db) }

        struct Row { var rowid: Int64; var uuid: String; var type: Int; var parent: Int64; var ordering: Int; var title: String?; var bundleID: String? }

        let sql = """
        SELECT i.rowid, IFNULL(i.uuid,''), IFNULL(i.type,0), i.parent_id, IFNULL(i.ordering,0),
               COALESCE(a.title, g.title), a.bundleid
        FROM items i
        LEFT JOIN apps a ON a.item_id = i.rowid
        LEFT JOIN groups g ON g.item_id = i.rowid
        ORDER BY i.parent_id, i.ordering
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw ImportError.unexpectedSchema(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }

        func text(_ col: Int32) -> String? { sqlite3_column_text(stmt, col).map { String(cString: $0) } }
        var rows: [Row] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            rows.append(Row(rowid: sqlite3_column_int64(stmt, 0), uuid: text(1) ?? "", type: Int(sqlite3_column_int(stmt, 2)),
                            parent: sqlite3_column_int64(stmt, 3), ordering: Int(sqlite3_column_int(stmt, 4)),
                            title: text(5), bundleID: text(6)))
        }

        // raiz: dbinfo.launchpad_root, ou o item type=1 de uuid ROOTPAGE
        var rootID: Int64?
        var infoStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT value FROM dbinfo WHERE key='launchpad_root'", -1, &infoStmt, nil) == SQLITE_OK,
           sqlite3_step(infoStmt) == SQLITE_ROW, let v = sqlite3_column_text(infoStmt, 0) {
            rootID = Int64(String(cString: v))
        }
        sqlite3_finalize(infoStmt)
        if rootID == nil { rootID = rows.first { $0.type == 1 && $0.uuid == "ROOTPAGE" }?.rowid }
        guard let rootID else { throw ImportError.unexpectedSchema("raiz do Launchpad não encontrada") }

        let children = Dictionary(grouping: rows, by: \.parent).mapValues { $0.sorted { $0.ordering < $1.ordering } }
        func isHolding(_ r: Row) -> Bool { r.uuid.hasPrefix("HOLDINGPAGE") }
        func app(_ r: Row) -> ImportedLaunchpad.App? {
            guard r.type == 4, let b = r.bundleID, !b.isEmpty else { return nil }
            return .init(bundleID: b, title: r.title ?? b)
        }

        var pages: [[ImportedLaunchpad.Item]] = []
        for page in (children[rootID] ?? []) where page.type == 3 && !isHolding(page) {
            var items: [ImportedLaunchpad.Item] = []
            for child in children[page.rowid] ?? [] {
                switch child.type {
                case 4:
                    if let a = app(child) { items.append(.app(a)) }
                case 2:
                    let folderPages: [[ImportedLaunchpad.App]] = (children[child.rowid] ?? [])
                        .filter { $0.type == 3 }
                        .map { fp in (children[fp.rowid] ?? []).compactMap(app) }
                        .filter { !$0.isEmpty }
                    items.append(.folder(title: child.title ?? "", pages: folderPages))
                default: break
                }
            }
            pages.append(items)
        }
        return ImportedLaunchpad(pages: pages)
    }

    // MARK: - Mapeamento para o layout do LaunchPad

    /// Monta o `Layout` a partir da foto do Launchpad e do scan atual (plano 5.1):
    /// mapeia por bundle id; descarta apps que não existem mais; apps instalados fora do banco vão para o fim;
    /// redistribui se alguma página exceder a grade.
    public static func buildLayout(from imported: ImportedLaunchpad, scanned: [ScannedApp],
                                   grid: GridSpec = .standard) -> (layout: Layout, report: ImportReport) {
        var report = ImportReport()
        var byBundle: [String: ScannedApp] = [:]
        for s in scanned { if let b = s.bundleID, byBundle[b] == nil { byBundle[b] = s } }

        var layout = Layout()
        var used = Set<String>()

        /// Resolve um app do banco para um id de `AppItem` (criando-o), ou `nil` se descartado/duplicado.
        func place(_ a: ImportedLaunchpad.App) -> UUID? {
            guard let s = byBundle[a.bundleID] else { report.droppedTitles.append(a.title); return nil }
            guard used.insert(a.bundleID).inserted else { report.duplicateBundleIDs.append(a.bundleID); return nil }
            let item = s.makeAppItem()
            layout.apps[item.id] = item
            report.matchedApps += 1
            return item.id
        }

        var maxPageSize = 0
        for page in imported.pages {
            maxPageSize = max(maxPageSize, page.count)
            var slots: [Slot] = []
            for item in page {
                switch item {
                case .app(let a):
                    if let id = place(a) { slots.append(.app(id)) }
                case .folder(let title, let fpages):
                    let pages = fpages.map { $0.compactMap(place) }.filter { !$0.isEmpty }
                    guard !pages.isEmpty else { continue }
                    let folder = Folder(name: title.isEmpty ? "Sem título" : title, pages: pages)
                    layout.folders[folder.id] = folder
                    slots.append(.folder(folder.id))
                }
            }
            layout.pages.append(Page(slots: slots))
        }

        if maxPageSize > grid.capacity {
            report.warnings.append("O Launchpad do sistema tem páginas com até \(maxPageSize) itens, mais do que cabe na grade \(grid.columns)×\(grid.rows) (\(grid.capacity)); os itens foram redistribuídos entre as páginas.")
        }

        // apps instalados que não estavam no banco → fim do layout (ordem alfabética); `reconcile` faz o resto
        let reconcile = layout.reconcile(with: scanned, grid: grid)
        report.appendedTitles = reconcile.added
        report.dissolvedFolders = reconcile.dissolvedFolders
        if !report.dissolvedFolders.isEmpty {
            report.warnings.append("\(report.dissolvedFolders.count) pasta(s) ficaram com menos de 2 apps depois da importação e foram desfeitas.")
        }
        return (layout, report)
    }

    /// Atalho: lê o banco real do sistema e monta o layout.
    public static func importSystemLaunchpad(scanned: [ScannedApp], grid: GridSpec = .standard,
                                             databaseURL: URL? = systemDatabaseURL()) throws -> (layout: Layout, report: ImportReport, imported: ImportedLaunchpad) {
        guard let databaseURL else { throw ImportError.databaseNotFound("(diretório de usuário do sistema indisponível)") }
        let imported = try readSnapshot(databaseURL: databaseURL)
        let built = buildLayout(from: imported, scanned: scanned, grid: grid)
        return (built.layout, built.report, imported)
    }
}
