import Foundation

/// Valor JSON genérico, para guardar os ajustes no backup sem acoplar o Core aos tipos da UI.
public enum JSONValue: Codable, Equatable, Sendable {
    // O JSON não distingue 1 de 1.0: o decodificador devolve `.int(1)` para `.double(1.0)`. Por isso a igualdade
    // compara números pelo valor, e quem lê ajustes deve usar `doubleValue`/`intValue`, que aceitam as duas formas.
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public static func == (a: JSONValue, b: JSONValue) -> Bool {
        switch (a, b) {
        case (.null, .null): return true
        case (.bool(let x), .bool(let y)): return x == y
        case (.int(let x), .int(let y)): return x == y
        case (.double(let x), .double(let y)): return x == y
        case (.int(let x), .double(let y)), (.double(let y), .int(let x)): return Double(x) == y
        case (.string(let x), .string(let y)): return x == y
        case (.array(let x), .array(let y)): return x == y
        case (.object(let x), .object(let y)): return x == y
        default: return false
        }
    }

    /// Valor numérico, venha como inteiro ou decimal.
    public var doubleValue: Double? {
        switch self {
        case .int(let v): return Double(v)
        case .double(let v): return v
        default: return nil
        }
    }

    /// Valor inteiro; aceita decimal sem parte fracionária (`.double(2.0)`).
    public var intValue: Int? {
        switch self {
        case .int(let v): return v
        case .double(let v): return v.rounded() == v && abs(v) < 9e15 ? Int(v) : nil
        default: return nil
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
}

/// Conteúdo de um arquivo `.launchpadbackup`.
public struct BackupContents: Equatable, Sendable {
    public var layout: Layout
    public var settings: [String: JSONValue]
    public var createdAt: Date
    public var appVersion: String

    public init(layout: Layout, settings: [String: JSONValue] = [:], createdAt: Date = Date(), appVersion: String = "0") {
        self.layout = layout
        self.settings = settings
        self.createdAt = createdAt
        self.appVersion = appVersion
    }
}

public enum BackupError: Error, LocalizedError, Equatable {
    case notABackup
    case newerFormat(Int)
    case corrupted(String)

    public var errorDescription: String? {
        switch self {
        case .notABackup: return "Este arquivo não é um backup do LaunchPad."
        case .newerFormat(let v): return "Este backup foi criado por uma versão mais nova do LaunchPad (formato \(v))."
        case .corrupted(let why): return "O backup está corrompido: \(why)"
        }
    }
}

/// Backup exportar/importar (H2): JSON com layout + ajustes + versão.
public enum BackupCodec {
    public static let formatName = "launchpad-backup"
    public static let formatVersion = 1
    public static let fileExtension = "launchpadbackup"

    private struct Envelope: Codable {
        var format: String
        var formatVersion: Int
        var appVersion: String
        var createdAt: Date
        var layout: Layout
        var settings: [String: JSONValue]
    }

    public static func encode(_ contents: BackupContents) throws -> Data {
        return try JSONDates.encoder().encode(Envelope(format: formatName, formatVersion: formatVersion, appVersion: contents.appVersion,
                                     createdAt: contents.createdAt, layout: contents.layout, settings: contents.settings))
    }

    public static func decode(_ data: Data) throws -> BackupContents {
        let d = JSONDates.decoder()
        // 1º: identificar o arquivo antes de exigir o resto da estrutura
        struct Header: Decodable { var format: String?; var formatVersion: Int? }
        guard let header = try? d.decode(Header.self, from: data), header.format == formatName else {
            throw BackupError.notABackup
        }
        if let v = header.formatVersion, v > formatVersion { throw BackupError.newerFormat(v) }
        let env: Envelope
        do { env = try d.decode(Envelope.self, from: data) } catch { throw BackupError.corrupted(error.localizedDescription) }
        if env.layout.version > Layout.currentVersion { throw BackupError.newerFormat(env.layout.version) }
        let problems = env.layout.validate().filter { !$0.contains("menos de 2 apps") }
        if !problems.isEmpty { throw BackupError.corrupted(problems.prefix(3).joined(separator: "; ")) }
        return BackupContents(layout: env.layout, settings: env.settings, createdAt: env.createdAt, appVersion: env.appVersion)
    }
}
