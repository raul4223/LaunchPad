import Foundation

/// Um `.app` encontrado no disco, antes de entrar no layout.
public struct ScannedApp: Hashable, Sendable {
    public var path: String            // caminho onde foi encontrado (pode ser um alias/symlink)
    public var resolvedPath: String    // caminho real, depois de resolver symlinks/aliases
    public var bundleID: String?
    public var name: String
    public var category: String?
    public var dateAdded: Date?
    public var lastUsed: Date?
    public var isAlias: Bool
    public var isBackgroundOnly: Bool

    public init(path: String, resolvedPath: String? = nil, bundleID: String?, name: String,
                category: String? = nil, dateAdded: Date? = nil, lastUsed: Date? = nil,
                isAlias: Bool = false, isBackgroundOnly: Bool = false) {
        self.path = path
        self.resolvedPath = resolvedPath ?? path
        self.bundleID = bundleID
        self.name = name
        self.category = category
        self.dateAdded = dateAdded
        self.lastUsed = lastUsed
        self.isAlias = isAlias
        self.isBackgroundOnly = isBackgroundOnly
    }

    /// Mesma chave de `AppItem.identityKey`.
    public var identityKey: String { bundleID ?? "path:" + path }

    public func makeAppItem() -> AppItem {
        AppItem(bundleID: bundleID, path: path, defaultName: name, category: category,
                dateAdded: dateAdded, lastUsed: lastUsed, isAlias: isAlias)
    }
}
