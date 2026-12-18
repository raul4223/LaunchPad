import Foundation

/// Um aplicativo conhecido pelo LaunchPad.
public struct AppItem: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var bundleID: String?
    public var path: String
    public var defaultName: String
    public var alias: String?
    public var hidden: Bool
    public var category: String?          // LSApplicationCategoryType
    public var dateAdded: Date?
    public var lastUsed: Date?
    public var launchCount: Int
    public var isAlias: Bool
    /// Quando o app deixou de aparecer no scan. Enquanto durar a tolerância, ele continua no layout (no mesmo lugar,
    /// na mesma pasta); se voltar, o campo é limpo. Evita perder pasta/apelido/contagem num atualizador que troca o `.app`.
    public var missingSince: Date?

    public init(id: UUID = UUID(), bundleID: String?, path: String, defaultName: String,
                alias: String? = nil, hidden: Bool = false, category: String? = nil,
                dateAdded: Date? = nil, lastUsed: Date? = nil, launchCount: Int = 0, isAlias: Bool = false,
                missingSince: Date? = nil) {
        self.id = id
        self.bundleID = bundleID
        self.path = path
        self.defaultName = defaultName
        self.alias = alias
        self.hidden = hidden
        self.category = category
        self.dateAdded = dateAdded
        self.lastUsed = lastUsed
        self.launchCount = launchCount
        self.isAlias = isAlias
        self.missingSince = missingSince
    }

    /// `true` enquanto o app está sumido do disco (dentro do período de tolerância).
    public var isMissing: Bool { missingSince != nil }

    /// Nome exibido: o apelido (se houver e não for vazio) ou o nome padrão.
    public var displayName: String {
        if let alias, !alias.trimmingCharacters(in: .whitespaces).isEmpty { return alias }
        return defaultName
    }

    /// Chave de identidade entre scans: bundle id, ou o caminho quando o app não tem bundle id.
    public var identityKey: String { bundleID ?? "path:" + path }
}

/// Pasta de apps. `pages` guarda ids de `AppItem`, divididos em páginas internas.
public struct Folder: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var pages: [[UUID]]

    public init(id: UUID = UUID(), name: String, pages: [[UUID]]) {
        self.id = id
        self.name = name
        self.pages = pages
    }

    public var appIDs: [UUID] { pages.flatMap { $0 } }
}

public enum Slot: Codable, Hashable, Sendable {
    case app(UUID)
    case folder(UUID)
    case empty

    private enum CodingKeys: String, CodingKey { case kind, id }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "app": self = .app(try c.decode(UUID.self, forKey: .id))
        case "folder": self = .folder(try c.decode(UUID.self, forKey: .id))
        case "empty": self = .empty
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "slot desconhecido: \(other)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .app(let id): try c.encode("app", forKey: .kind); try c.encode(id, forKey: .id)
        case .folder(let id): try c.encode("folder", forKey: .kind); try c.encode(id, forKey: .id)
        case .empty: try c.encode("empty", forKey: .kind)
        }
    }
}

public struct Page: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var slots: [Slot]

    public init(id: UUID = UUID(), slots: [Slot] = []) {
        self.id = id
        self.slots = slots
    }
}

/// Registro de um app removido há pouco, para restaurá-lo (com pasta, apelido, `hidden`, contagem) se voltar.
public struct Tombstone: Codable, Hashable, Sendable {
    public var app: AppItem
    public var removedAt: Date
    public var pageIndex: Int
    public var slotIndex: Int
    public var folderID: UUID?
    public var folderName: String?

    public init(app: AppItem, removedAt: Date, pageIndex: Int, slotIndex: Int, folderID: UUID? = nil, folderName: String? = nil) {
        self.app = app
        self.removedAt = removedAt
        self.pageIndex = pageIndex
        self.slotIndex = slotIndex
        self.folderID = folderID
        self.folderName = folderName
    }
}

/// O layout inteiro. Um app aparece uma única vez: na grade ou dentro de uma pasta.
/// Apps ocultos ficam em `apps`, mas fora de `pages`/`folders`.
public struct Layout: Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var pages: [Page]
    public var apps: [UUID: AppItem]
    public var folders: [UUID: Folder]
    /// Apps removidos recentemente (ver `Tombstone`).
    public var tombstones: [Tombstone]

    public init(version: Int = Layout.currentVersion, pages: [Page] = [],
                apps: [UUID: AppItem] = [:], folders: [UUID: Folder] = [:], tombstones: [Tombstone] = []) {
        self.version = version
        self.pages = pages
        self.apps = apps
        self.folders = folders
        self.tombstones = tombstones
    }

    public static let empty = Layout()
}

// JSON legível: dicionários com chave UUID viram listas ordenadas (JSONEncoder codifica chaves não-String como array alternado).
extension Layout: Codable {
    private enum CodingKeys: String, CodingKey { case version, pages, apps, folders, tombstones }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        pages = try c.decode([Page].self, forKey: .pages)
        let appList = try c.decode([AppItem].self, forKey: .apps)
        let folderList = try c.decode([Folder].self, forKey: .folders)
        apps = Dictionary(appList.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        folders = Dictionary(folderList.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        tombstones = try c.decodeIfPresent([Tombstone].self, forKey: .tombstones) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(pages, forKey: .pages)
        try c.encode(apps.values.sorted { $0.id.uuidString < $1.id.uuidString }, forKey: .apps)
        try c.encode(folders.values.sorted { $0.id.uuidString < $1.id.uuidString }, forKey: .folders)
        if !tombstones.isEmpty { try c.encode(tombstones, forKey: .tombstones) }
    }
}
