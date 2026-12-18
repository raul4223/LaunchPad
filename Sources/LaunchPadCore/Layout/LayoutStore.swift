import Foundation
import Observation

/// Persistência do layout: JSON com escrita atômica + backup rotativo (`layout.bak.json`).
public enum LayoutPersistence {
    public enum LoadError: Error, LocalizedError {
        case newerVersion(Int)
        public var errorDescription: String? {
            switch self {
            case .newerVersion(let v): return "O layout salvo é de uma versão mais nova (\(v)) do que este LaunchPad entende."
            }
        }
    }

    public static func defaultURL() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LaunchPad", isDirectory: true)
            .appendingPathComponent("layout.json")
    }

    public static func backupURL(for url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent("layout.bak.json")
    }

    static func encoder() -> JSONEncoder { JSONDates.encoder() }

    static func decoder() -> JSONDecoder { JSONDates.decoder() }

    /// Grava de forma atômica. Com `rotateBackup`, o arquivo atual vira `.bak` antes de ser substituído.
    /// O `LayoutStore` só pede a rotação uma vez por sessão e antes de operações destrutivas (P7): rotacionar a cada
    /// gravação faria o `.bak` virar uma cópia quase idêntica do principal e inútil para recuperação.
    public static func write(_ layout: Layout, to url: URL, rotateBackup: Bool = true) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try encoder().encode(layout)
        if rotateBackup, fm.fileExists(atPath: url.path) {
            let bak = backupURL(for: url)
            try? fm.removeItem(at: bak)
            try? fm.copyItem(at: url, to: bak)
        }
        try data.write(to: url, options: .atomic)
    }

    public struct LoadResult: Sendable {
        public let layout: Layout
        /// `true` se o principal não pôde ser lido e o layout veio do `.bak`.
        public let usedBackup: Bool
    }

    /// Lê o layout. Regras (P3):
    /// - principal legível e de versão aceita → usa o principal;
    /// - principal de versão **mais nova** → erro, sem cair para o `.bak` (o `.bak` seria mais antigo e perderia dados);
    /// - principal ilegível → tenta o `.bak` (e avisa em `usedBackup`);
    /// - nada legível → erro. `nil` se não existir nenhum arquivo.
    public static func load(from url: URL) throws -> LoadResult? {
        let fm = FileManager.default
        let bak = backupURL(for: url)
        var mainError: Error?
        if fm.fileExists(atPath: url.path) {
            do {
                return LoadResult(layout: try decodeChecked(url), usedBackup: false)
            } catch let e as LoadError {
                throw e
            } catch {
                mainError = error
            }
        }
        var bakError: Error?
        if fm.fileExists(atPath: bak.path) {
            do {
                return LoadResult(layout: try decodeChecked(bak), usedBackup: true)
            } catch {
                bakError = error
            }
        }
        if let e = mainError ?? bakError { throw e }
        return nil
    }

    private static func decodeChecked(_ url: URL) throws -> Layout {
        let layout = try decoder().decode(Layout.self, from: Data(contentsOf: url))
        if layout.version > Layout.currentVersion { throw LoadError.newerVersion(layout.version) }
        return layout
    }

    /// Compatibilidade: só o layout (ou `nil`).
    public static func read(from url: URL) throws -> Layout? { try load(from: url)?.layout }

    /// Renomeia arquivos ilegíveis/de versão nova para `layout.corrupt-<data>.json` (e `.bak.json`), preservando os bytes.
    @discardableResult
    public static func quarantine(_ urls: [URL], stamp: Date = Date()) -> [URL] {
        let fm = FileManager.default
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let tag = f.string(from: stamp)
        var moved: [URL] = []
        for u in urls where fm.fileExists(atPath: u.path) {
            let isBak = u.lastPathComponent.contains(".bak")
            var dest = u.deletingLastPathComponent().appendingPathComponent("layout.corrupt-\(tag)\(isBak ? ".bak" : "").json")
            var n = 2
            while fm.fileExists(atPath: dest.path) {
                dest = u.deletingLastPathComponent().appendingPathComponent("layout.corrupt-\(tag)-\(n)\(isBak ? ".bak" : "").json")
                n += 1
            }
            if (try? fm.moveItem(at: u, to: dest)) != nil { moved.append(dest) }
        }
        return moved
    }
}

/// Única fonte de verdade do layout (plano 3.3). Gravação com debounce de 300 ms e undo de vários níveis
/// para operações destrutivas (reorganizar, importar, desagrupar tudo).
@MainActor
@Observable
public final class LayoutStore {
    public private(set) var layout: Layout
    public private(set) var canUndo = false
    public var grid: GridSpec
    /// `true` se `load()` precisou usar o `.bak` porque o principal estava ilegível (a UI deve avisar).
    public private(set) var loadedFromBackup = false
    /// Mensagem (pt-BR) sobre a última leitura problemática; `nil` se tudo certo.
    public private(set) var loadNotice: String?
    /// Segundos que um app sumido do scan espera antes de ser removido do layout.
    public var missingGrace: TimeInterval

    @ObservationIgnored private let fileURL: URL?
    @ObservationIgnored private var undoStack: [Layout] = []
    /// Quantos passos de desfazer ficam guardados.
    public static let undoLimit = 20
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private var lastScan: [ScannedApp]?
    /// Arquivos ilegíveis a renomear (`layout.corrupt-…`) antes da próxima gravação.
    @ObservationIgnored private var pendingQuarantine: [URL] = []
    /// Rotaciona o `.bak` na próxima gravação (1ª da sessão e depois de operações destrutivas).
    @ObservationIgnored private var needsBackupRotation = true
    /// Último erro de gravação (para a UI mostrar em pt-BR).
    public private(set) var lastSaveError: String?

    /// - Parameter fileURL: onde persistir; `nil` mantém tudo só em memória (testes).
    public init(fileURL: URL? = LayoutPersistence.defaultURL(), grid: GridSpec = .standard,
                layout: Layout = .empty, debounce: Duration = .milliseconds(300),
                missingGrace: TimeInterval = Layout.defaultMissingGrace) {
        self.fileURL = fileURL
        self.grid = grid
        self.layout = layout
        self.debounce = debounce
        self.missingGrace = missingGrace
    }

    /// Carrega do disco. Devolve `false` quando não há arquivo (primeira execução).
    /// Se o arquivo estiver ilegível ou for de versão mais nova, lança o erro e **não sobrescreve**: os arquivos são
    /// renomeados para `layout.corrupt-<data>.json` antes da primeira gravação. Roda `normalize` após carregar.
    @discardableResult
    public func load() throws -> Bool {
        guard let fileURL else { return false }
        loadedFromBackup = false
        loadNotice = nil
        let bak = LayoutPersistence.backupURL(for: fileURL)
        do {
            guard let result = try LayoutPersistence.load(from: fileURL) else { return false }
            layout = result.layout
            layout.normalize(grid: grid)
            if result.usedBackup {
                loadedFromBackup = true
                loadNotice = "O layout principal estava ilegível; foi restaurada a cópia de segurança anterior."
                pendingQuarantine = [fileURL]      // o principal ilegível é preservado, o .bak segue intacto
            }
            return true
        } catch {
            pendingQuarantine = [fileURL, bak]
            loadNotice = error.localizedDescription + " Os arquivos serão preservados como layout.corrupt-…"
            throw error
        }
    }

    // MARK: - Mutações

    /// Alteração comum (mover, renomear...): grava com debounce, sem undo.
    public func mutate(_ change: (inout Layout) -> Void) {
        change(&layout)
        scheduleSave()
    }

    /// Operação destrutiva: guarda o estado anterior para `undo()` (até `undoLimit` níveis).
    public func mutateDestructive(_ change: (inout Layout) -> Void) {
        // grava o estado anterior (se havia gravação pendente) e pede a rotação do .bak: ele passa a guardar o "antes"
        if saveTask != nil { flush() }
        needsBackupRotation = true
        undoStack.append(layout)
        if undoStack.count > Self.undoLimit { undoStack.removeFirst(undoStack.count - Self.undoLimit) }
        canUndo = true
        change(&layout)
        scheduleSave()
    }

    /// Substitui o layout inteiro (importar, restaurar padrão), com undo.
    public func replace(with newLayout: Layout) {
        mutateDestructive { $0 = newLayout }
    }

    @discardableResult
    public func undo() -> Bool {
        guard let snapshot = undoStack.popLast() else { return false }
        layout = snapshot
        canUndo = !undoStack.isEmpty
        // apps instalados/removidos desde o snapshot: acerta com o último scan (P5)
        if let lastScan { layout.reconcile(with: lastScan, grid: grid, graceInterval: 0) }
        scheduleSave()
        return true
    }

    /// Aplica o resultado de um scan. Não é destrutivo (não entra no undo).
    @discardableResult
    public func reconcile(with scanned: [ScannedApp], now: Date = Date()) -> ReconcileReport {
        var report = ReconcileReport()
        lastScan = scanned
        let g = grid, grace = missingGrace
        mutate { report = $0.reconcile(with: scanned, grid: g, now: now, graceInterval: grace) }
        return report
    }

    // MARK: - Gravação

    private func scheduleSave() {
        guard fileURL != nil else { return }
        saveTask?.cancel()
        let delay = debounce
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// Grava agora (usar ao encerrar o app).
    public func flush() {
        saveTask?.cancel()
        saveTask = nil
        guard let fileURL else { return }
        do {
            if !pendingQuarantine.isEmpty {
                LayoutPersistence.quarantine(pendingQuarantine)
                pendingQuarantine = []
            }
            try LayoutPersistence.write(layout, to: fileURL, rotateBackup: needsBackupRotation)
            needsBackupRotation = false
            lastSaveError = nil
        } catch {
            lastSaveError = "Não foi possível salvar o layout: \(error.localizedDescription)"
        }
    }
}
