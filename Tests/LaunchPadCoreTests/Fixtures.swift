import Foundation
import SQLite3
@testable import LaunchPadCore

/// Diretório temporário que se apaga sozinho no fim do teste.
final class TempDir {
    let url: URL
    init() {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("launchpad-tests-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }

    func sub(_ path: String) -> URL { url.appendingPathComponent(path, isDirectory: true) }

    /// Cria um `.app` falso (Contents/Info.plist) e devolve a URL.
    @discardableResult
    func makeApp(_ relativePath: String, bundleID: String?, extra: [String: Any] = [:]) -> URL {
        let app = url.appendingPathComponent(relativePath, isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try! FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        var plist: [String: Any] = ["CFBundlePackageType": "APPL"]
        if let bundleID { plist["CFBundleIdentifier"] = bundleID }
        for (k, v) in extra { plist[k] = v }
        let data = try! PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try! data.write(to: contents.appendingPathComponent("Info.plist"))
        return app
    }
}

func scanned(_ name: String, bundle: String? = nil, path: String? = nil, resolved: String? = nil, alias: Bool = false,
             category: String? = nil) -> ScannedApp {
    let p = path ?? "/Applications/\(name).app"
    return ScannedApp(path: p, resolvedPath: resolved ?? p, bundleID: bundle ?? "test.\(name.lowercased().replacingOccurrences(of: " ", with: "-"))",
                      name: name, category: category, isAlias: alias)
}

func names(_ layout: Layout) -> [[String]] {
    layout.pages.map { page in
        page.slots.map { slot -> String in
            switch slot {
            case .app(let id): return layout.apps[id]?.defaultName ?? "?"
            case .folder(let id):
                let f = layout.folders[id]
                return "[" + (f?.name ?? "?") + ": " + (f?.appIDs.compactMap { layout.apps[$0]?.defaultName }.joined(separator: ",") ?? "") + "]"
            case .empty: return "_"
            }
        }
    }
}

// MARK: - Banco de exemplo no esquema real do Launchpad

/// Cria um SQLite com o mesmo esquema do banco do Launchpad do sistema (sem os triggers) e popula pela closure.
final class SampleLaunchpadDB {
    let url: URL
    private var db: OpaquePointer?
    private var nextRow: Int64 = 100

    init(in dir: TempDir) {
        url = dir.url.appendingPathComponent("sample-db")
        precondition(sqlite3_open(url.path, &db) == SQLITE_OK)
        for sql in [
            "CREATE TABLE dbinfo (key VARCHAR, value VARCHAR)",
            "CREATE TABLE items (rowid INTEGER PRIMARY KEY ASC, uuid VARCHAR, flags INTEGER, type INTEGER, parent_id INTEGER NOT NULL, ordering INTEGER)",
            "CREATE TABLE apps (item_id INTEGER PRIMARY KEY, title VARCHAR, bundleid VARCHAR, storeid VARCHAR, category_id INTEGER, moddate REAL, bookmark BLOB)",
            "CREATE TABLE groups (item_id INTEGER PRIMARY KEY, category_id INTEGER, title VARCHAR)",
            "INSERT INTO dbinfo VALUES ('launchpad_root','1')",
            // estrutura de sistema, como no banco real
            "INSERT INTO items VALUES (1,'ROOTPAGE',NULL,1,0,0)",
            "INSERT INTO items VALUES (5,'ROOTPAGE_VERS',NULL,1,0,0)",
            "INSERT INTO items VALUES (2,'HOLDINGPAGE',NULL,3,1,0)",
            "INSERT INTO items VALUES (6,'HOLDINGPAGE_VERS',NULL,3,5,0)",
        ] { exec(sql) }
    }
    deinit { sqlite3_close(db) }

    func exec(_ sql: String) {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK { fatalError("sqlite: \(err.map { String(cString: $0) } ?? "?") — \(sql)") }
    }

    private func row() -> Int64 { nextRow += 1; return nextRow }

    @discardableResult
    func page(parent: Int64 = 1, ordering: Int) -> Int64 {
        let r = row()
        exec("INSERT INTO items VALUES (\(r),'page-\(r)',2,3,\(parent),\(ordering))")
        return r
    }
    @discardableResult
    func app(page: Int64, ordering: Int, title: String, bundle: String) -> Int64 {
        let r = row()
        exec("INSERT INTO items VALUES (\(r),'app-\(r)',0,4,\(page),\(ordering))")
        exec("INSERT INTO apps (item_id,title,bundleid) VALUES (\(r),'\(title)','\(bundle)')")
        return r
    }
    @discardableResult
    func folder(page: Int64, ordering: Int, title: String) -> Int64 {
        let r = row()
        exec("INSERT INTO items VALUES (\(r),'group-\(r)',1,2,\(page),\(ordering))")
        exec("INSERT INTO groups (item_id,title) VALUES (\(r),'\(title)')")
        return r
    }
}
