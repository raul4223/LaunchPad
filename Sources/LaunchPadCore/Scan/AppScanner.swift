import Foundation
import CoreServices

/// Varre as fontes e devolve a lista de apps, já deduplicada (H4–H6).
public struct AppScanner: Sendable {
    public var sources: [AppSource]
    /// Bundle ids que nunca entram na lista (o próprio LaunchPad, como no Launchpad clássico).
    public var excludedBundleIDs: Set<String>
    public var includeBackgroundOnly: Bool

    public init(sources: [AppSource] = AppSources.defaults(),
                excludedBundleIDs: Set<String> = ["dev.raul.launchpad"],
                includeBackgroundOnly: Bool = false) {
        self.sources = sources
        self.excludedBundleIDs = excludedBundleIDs
        self.includeBackgroundOnly = includeBackgroundOnly
    }

    public func scan() -> [ScannedApp] {
        var found: [ScannedApp] = []
        for source in sources {
            walk(source.url, depth: 0, maxDepth: source.maxDepth, into: &found)
        }
        return Dedup.apply(found).filter { app in
            if let id = app.bundleID, excludedBundleIDs.contains(id) { return false }
            if app.isBackgroundOnly && !includeBackgroundOnly { return false }
            return true
        }
    }

    // MARK: - Varredura

    private func walk(_ dir: URL, depth: Int, maxDepth: Int, into found: inout [ScannedApp]) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isAliasFileKey],
            // NÃO usar .skipsHiddenFiles: no macOS 26 o symlink /Applications/Safari.app (cryptex) tem a flag
            // "hidden" e some da listagem. Só ignoramos nomes que começam com ponto.
            options: []
        ) else { return }

        for entry in entries.filter({ !$0.lastPathComponent.hasPrefix(".") }).sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isAliasFileKey])
            if entry.pathExtension.lowercased() == "app" {
                if let app = Self.inspectApp(at: entry, values: values) { found.append(app) }
                continue   // nunca entra em dentro de um .app
            }
            // subpasta comum (não segue symlinks de pasta, para evitar ciclos)
            if values?.isDirectory == true, values?.isSymbolicLink != true, depth < maxDepth {
                walk(entry, depth: depth + 1, maxDepth: maxDepth, into: &found)
            }
        }
    }

    /// Lê um `.app` (ou o alias/symlink para um). `nil` se não for um bundle de aplicativo válido.
    static func inspectApp(at entry: URL, values: URLResourceValues?) -> ScannedApp? {
        let fm = FileManager.default
        var target = entry
        var isAlias = false

        if values?.isAliasFile == true {
            // alias do Finder
            guard let resolved = try? URL(resolvingAliasFileAt: entry, options: [.withoutUI]) else { return nil }
            target = resolved
            isAlias = true
        } else if values?.isSymbolicLink == true {
            target = entry.resolvingSymlinksInPath()
        }
        target = target.standardizedFileURL.resolvingSymlinksInPath()

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: target.path, isDirectory: &isDir), isDir.boolValue else { return nil }
        guard target.pathExtension.lowercased() == "app" || isAlias || values?.isSymbolicLink == true else { return nil }

        let plistURL = target.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else { return nil }

        // Não filtramos por CFBundlePackageType: o Senhas (Passwords.app) declara "XPC!" no macOS 27 e é um app normal.

        // symlinks para o sistema (ex.: /Applications/Safari.app → cryptex) não são "alias" do usuário
        if values?.isSymbolicLink == true, target.path.hasPrefix("/System/") { isAlias = false }
        else if values?.isSymbolicLink == true { isAlias = true }

        let bundleID = (plist["CFBundleIdentifier"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let created = (try? target.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        let metadata = MDItemCreate(kCFAllocatorDefault, target.path as CFString)
        let added = metadata.flatMap { MDItemCopyAttribute($0, kMDItemDateAdded) as? Date } ?? created
        let lastUsed = metadata.flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
        return ScannedApp(
            path: entry.path,
            resolvedPath: target.path,
            bundleID: bundleID,
            name: displayName(for: target, plist: plist),
            category: plist["LSApplicationCategoryType"] as? String,
            dateAdded: added,
            lastUsed: lastUsed,
            isAlias: isAlias,
            isBackgroundOnly: (plist["LSBackgroundOnly"] as? Bool) ?? ((plist["LSBackgroundOnly"] as? String) == "1")
        )
    }

    /// Nome como o Finder mostra (localizado, sem ".app"); cai para o nome do arquivo se vier vazio.
    static func displayName(for appURL: URL, plist: [String: Any]) -> String {
        var name = FileManager.default.displayName(atPath: appURL.path)
        if name.lowercased().hasSuffix(".app") { name = String(name.dropLast(4)) }
        if name.trimmingCharacters(in: .whitespaces).isEmpty {
            name = (plist["CFBundleDisplayName"] as? String)
                ?? (plist["CFBundleName"] as? String)
                ?? appURL.deletingPathExtension().lastPathComponent
        }
        return name
    }
}
