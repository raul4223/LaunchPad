import Foundation

// Operações puras sobre `Layout`. A UI e o `LayoutStore` só orquestram; as regras ficam aqui para serem testáveis.

public struct DissolvedFolder: Equatable, Sendable {
    public let name: String
    public let appCount: Int
}

extension Layout {
    // MARK: - Consultas

    /// Ids de apps que aparecem na grade ou dentro de pastas (na grade ainda ligada às páginas).
    public func placedAppIDs() -> Set<UUID> {
        var ids = Set<UUID>()
        for page in pages {
            for slot in page.slots {
                switch slot {
                case .app(let id): ids.insert(id)
                case .folder(let fid): if let f = folders[fid] { ids.formUnion(f.appIDs) }
                case .empty: break
                }
            }
        }
        return ids
    }

    /// Quantidade de apps na grade e em pastas.
    public var placedAppCount: Int { placedAppIDs().count }

    /// Apps ocultos (fora da grade).
    public var hiddenApps: [AppItem] { apps.values.filter(\.hidden) }

    /// Itens (apps + pastas) distribuídos nas páginas, ignorando espaços vazios.
    public var topLevelItemCount: Int {
        pages.reduce(0) { $0 + $1.slots.filter { $0 != .empty }.count }
    }

    // MARK: - Mutações

    /// Coloca o app no fim da última página; cria uma página nova se ela estiver cheia.
    public mutating func appendToEnd(_ appID: UUID, grid: GridSpec) {
        if var last = pages.last {
            // usa o primeiro espaço vazio no fim, se existir; senão acrescenta
            if let emptyIdx = last.slots.lastIndex(of: .empty), emptyIdx == last.slots.count - 1 {
                var i = emptyIdx
                while i > 0 && last.slots[i - 1] == .empty { i -= 1 }
                last.slots[i] = .app(appID)
                pages[pages.count - 1] = last
                return
            }
            if last.slots.count < grid.capacity {
                last.slots.append(.app(appID))
                pages[pages.count - 1] = last
                return
            }
        }
        pages.append(Page(slots: [.app(appID)]))
    }

    /// Remove o app de qualquer posição (grade/pastas) e do dicionário.
    public mutating func removeApp(_ appID: UUID) {
        removePlacement(of: appID)
        apps[appID] = nil
    }

    /// Tira o app da grade/pastas, mantendo-o em `apps`.
    public mutating func removePlacement(of appID: UUID) {
        for pi in pages.indices {
            pages[pi].slots.removeAll { $0 == .app(appID) }
        }
        for fid in Array(folders.keys) {
            guard var folder = folders[fid] else { continue }
            folder.pages = folder.pages.map { $0.filter { $0 != appID } }
            folders[fid] = folder
        }
    }

    /// Oculta (sai da grade) ou reexibe (vai para o fim).
    public mutating func setHidden(_ hidden: Bool, appID: UUID, grid: GridSpec) {
        guard var app = apps[appID], app.hidden != hidden else { return }
        app.hidden = hidden
        apps[appID] = app
        if hidden {
            removePlacement(of: appID)
            _ = normalize(grid: grid)
        } else {
            appendToEnd(appID, grid: grid)
        }
    }

    /// Dissolve uma pasta: os apps tomam o lugar dela (em seguida), transbordando para a página seguinte se necessário.
    public mutating func dissolveFolder(_ folderID: UUID, grid: GridSpec) {
        guard let folder = folders[folderID] else { return }
        for pi in pages.indices {
            if let si = pages[pi].slots.firstIndex(of: .folder(folderID)) {
                pages[pi].slots.replaceSubrange(si...si, with: folder.appIDs.map { Slot.app($0) })
                break
            }
        }
        folders[folderID] = nil
        repaginate(grid: grid)
    }

    /// Dissolve pastas com 0 ou 1 app (regra automática do plano: "pasta que fica com 1 app → dissolve").
    @discardableResult
    public mutating func dissolveSmallFolders() -> [DissolvedFolder] {
        var dissolved: [DissolvedFolder] = []
        for (fid, folder) in folders.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            let ids = folder.appIDs.filter { apps[$0] != nil }
            guard ids.count <= 1 else { continue }
            for pi in pages.indices {
                guard let si = pages[pi].slots.firstIndex(of: .folder(fid)) else { continue }
                if let only = ids.first {
                    pages[pi].slots[si] = .app(only)
                } else {
                    pages[pi].slots.remove(at: si)
                }
                break
            }
            folders[fid] = nil
            dissolved.append(DissolvedFolder(name: folder.name, appCount: ids.count))
        }
        return dissolved
    }

    /// Remove páginas sem nenhum item (apenas espaços vazios contam como vazia).
    public mutating func removeEmptyPages() {
        pages.removeAll { $0.slots.allSatisfy { $0 == .empty } }
    }

    /// Faz transbordar para a página seguinte o que passar da capacidade de cada página; pastas internas idem.
    public mutating func repaginate(grid: GridSpec) {
        let cap = grid.capacity
        var carry: [Slot] = []
        var i = 0
        while i < pages.count || !carry.isEmpty {
            if i == pages.count { pages.append(Page()) }
            var slots = carry + pages[i].slots
            // espaços vazios sobrando no fim não precisam transbordar
            while slots.count > cap, slots.last == .empty { slots.removeLast() }
            if slots.count > cap {
                carry = Array(slots[cap...])
                slots = Array(slots[..<cap])
            } else {
                carry = []
            }
            pages[i].slots = slots
            i += 1
        }
        for fid in Array(folders.keys) {
            guard var folder = folders[fid] else { continue }
            // só reagrupa se alguma página interna estourou ou ficou vazia
            guard folder.pages.contains(where: { $0.count > cap || $0.isEmpty }) else { continue }
            let flat = folder.appIDs
            folder.pages = stride(from: 0, to: flat.count, by: cap).map { Array(flat[$0..<min($0 + cap, flat.count)]) }
            folders[fid] = folder
        }
    }

    /// Garante os invariantes: referências existentes, nenhum app duplicado, ocultos fora da grade,
    /// nenhum app visível esquecido, pastas órfãs removidas. Devolve os nomes de pastas dissolvidas.
    @discardableResult
    public mutating func normalize(grid: GridSpec) -> [DissolvedFolder] {
        var seen = Set<UUID>()
        var usedFolders = Set<UUID>()

        func accept(_ id: UUID) -> Bool {
            guard let app = apps[id], !app.hidden, !seen.contains(id) else { return false }
            seen.insert(id)
            return true
        }

        for pi in pages.indices {
            var out: [Slot] = []
            for slot in pages[pi].slots {
                switch slot {
                case .app(let id):
                    if accept(id) { out.append(slot) }
                case .folder(let fid):
                    guard folders[fid] != nil, !usedFolders.contains(fid) else { continue }
                    usedFolders.insert(fid)
                    var folder = folders[fid]!
                    folder.pages = folder.pages
                        .map { $0.filter { accept($0) } }
                        .filter { !$0.isEmpty }
                    folders[fid] = folder
                    out.append(slot)
                case .empty:
                    out.append(slot)
                }
            }
            pages[pi].slots = out
        }
        for fid in Array(folders.keys) where !usedFolders.contains(fid) { folders[fid] = nil }

        // apps visíveis que não estão em lugar nenhum vão para o fim
        let orphans = apps.values.filter { !$0.hidden && !seen.contains($0.id) }
            .sorted { $0.defaultName.localizedStandardCompare($1.defaultName) == .orderedAscending }
        for app in orphans { appendToEnd(app.id, grid: grid) }

        let dissolved = dissolveSmallFolders()
        removeEmptyPages()
        repaginate(grid: grid)
        return dissolved
    }

    /// Verifica os invariantes sem alterar nada; devolve problemas encontrados (vazio = íntegro).
    /// Com `grid`, confere também páginas (e páginas internas de pasta) acima da capacidade.
    public func validate(grid: GridSpec? = nil) -> [String] {
        var problems: [String] = []
        var seen = Set<UUID>()
        func visit(_ id: UUID, context: String) {
            guard let app = apps[id] else { problems.append("\(context): app \(id) inexistente"); return }
            if app.hidden { problems.append("\(context): app oculto \(app.defaultName) está na grade") }
            if !seen.insert(id).inserted { problems.append("\(context): app \(app.defaultName) duplicado") }
        }
        var usedFolders = Set<UUID>()
        for (pi, page) in pages.enumerated() {
            if let grid, page.slots.count > grid.capacity {
                problems.append("página \(pi + 1) acima da capacidade (\(page.slots.count) > \(grid.capacity))")
            }
            for slot in page.slots {
                switch slot {
                case .app(let id): visit(id, context: "página \(pi + 1)")
                case .folder(let fid):
                    guard let f = folders[fid] else { problems.append("página \(pi + 1): pasta \(fid) inexistente"); continue }
                    if !usedFolders.insert(fid).inserted { problems.append("pasta \(f.name) duplicada") }
                    if f.appIDs.count < 2 { problems.append("pasta \(f.name) com menos de 2 apps") }
                    if let grid {
                        for (fi, fp) in f.pages.enumerated() where fp.count > grid.capacity {
                            problems.append("pasta \(f.name): página \(fi + 1) acima da capacidade (\(fp.count) > \(grid.capacity))")
                        }
                    }
                    for id in f.appIDs { visit(id, context: "pasta \(f.name)") }
                case .empty: break
                }
            }
        }
        for app in apps.values where !app.hidden && !seen.contains(app.id) {
            problems.append("app visível fora do layout: \(app.defaultName)")
        }
        for f in folders.values where !usedFolders.contains(f.id) {
            problems.append("pasta órfã (não está em nenhuma página): \(f.name)")
        }
        return problems
    }
}

// MARK: - Reconciliação com o scan

public struct ReconcileReport: Equatable, Sendable {
    public var added: [String] = []
    public var removed: [String] = []
    public var dissolvedFolders: [DissolvedFolder] = []
    public var updated: Int = 0
    /// Apps que voltaram (do período de tolerância ou do registro de removidos).
    public var restored: [String] = []
    /// Apps que sumiram do scan agora mas continuam no layout, aguardando confirmação.
    public var pendingRemoval: [String] = []

    public var hasChanges: Bool { !added.isEmpty || !removed.isEmpty || !dissolvedFolders.isEmpty || !restored.isEmpty }
}

extension Layout {
    /// Período (em segundos) em que um app sumido do scan continua no layout antes de ser removido.
    public static let defaultMissingGrace: TimeInterval = 30
    /// Quanto tempo o registro de um app removido fica guardado para restauração.
    public static let defaultTombstoneTTL: TimeInterval = 30 * 24 * 3600
    static let maxTombstones = 300

    /// Reconciliação a cada scan (plano 3.3): app novo → fim da última página (cria página se cheia);
    /// app removido do disco → sai do layout; pasta que fica com 1 app → dissolve.
    ///
    /// Para não perder o que o usuário organizou quando um app some por instantes (atualizador trocando o `.app`,
    /// disco externo desmontado), a remoção só se confirma depois de `graceInterval` segundos: nesse período o app
    /// continua no lugar (marcado `missingSince`) e nenhuma pasta é desfeita. Quando a remoção é confirmada, o app
    /// vira um `Tombstone` e, se voltar, é restaurado com apelido, `hidden`, `launchCount` e a posição/pasta de antes.
    /// Um scan vazio com layout não vazio é tratado como falha do scan: nada é removido.
    @discardableResult
    public mutating func reconcile(with scanned: [ScannedApp], grid: GridSpec, now: Date = Date(),
                                   graceInterval: TimeInterval = Layout.defaultMissingGrace,
                                   tombstoneTTL: TimeInterval = Layout.defaultTombstoneTTL) -> ReconcileReport {
        var report = ReconcileReport()
        var byKey: [String: ScannedApp] = [:]
        for s in scanned where byKey[s.identityKey] == nil { byKey[s.identityKey] = s }
        let scanLooksBroken = scanned.isEmpty && !apps.isEmpty

        tombstones.removeAll { now.timeIntervalSince($0.removedAt) > tombstoneTTL }
        if tombstones.count > Self.maxTombstones { tombstones.removeFirst(tombstones.count - Self.maxTombstones) }

        // 1. apps existentes: atualizar os presentes; os sumidos esperam a tolerância antes de sair
        var existingKeys = Set<String>()
        for (id, app) in apps.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            if let s = byKey[app.identityKey], !existingKeys.contains(app.identityKey) {
                existingKeys.insert(app.identityKey)
                var updated = app
                updated.path = s.path
                updated.defaultName = s.name
                updated.category = s.category
                updated.isAlias = s.isAlias
                updated.bundleID = s.bundleID
                if updated.dateAdded == nil { updated.dateAdded = s.dateAdded }
                if updated.missingSince != nil {
                    updated.missingSince = nil
                    report.restored.append(updated.displayName)
                }
                if updated != app { apps[id] = updated; report.updated += 1 }
            } else if existingKeys.contains(app.identityKey) {
                // duplicata da mesma identidade: descarta sem registro
                removeApp(id)
            } else if scanLooksBroken {
                continue
            } else {
                var gone = app
                if graceInterval > 0 {
                    if gone.missingSince == nil {
                        gone.missingSince = now
                        apps[id] = gone
                        report.pendingRemoval.append(gone.displayName)
                        continue
                    }
                    if now.timeIntervalSince(gone.missingSince!) < graceInterval {
                        report.pendingRemoval.append(gone.displayName)
                        continue
                    }
                }
                gone.missingSince = nil
                recordTombstone(for: gone, now: now)
                report.removed.append(app.displayName)
                removeApp(id)
            }
        }
        report.removed.sort { $0.localizedStandardCompare($1) == .orderedAscending }

        // 2. apps novos (ou de volta depois de removidos), em ordem alfabética, no fim
        let fresh = scanned
            .filter { !existingKeys.contains($0.identityKey) }
            .reduce(into: [String: ScannedApp]()) { if $0[$1.identityKey] == nil { $0[$1.identityKey] = $1 } }
            .values
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        for s in fresh {
            if let ti = tombstones.firstIndex(where: { $0.app.identityKey == s.identityKey }) {
                let tomb = tombstones.remove(at: ti)
                var item = tomb.app
                item.path = s.path
                item.defaultName = s.name
                item.category = s.category
                item.isAlias = s.isAlias
                item.bundleID = s.bundleID
                item.missingSince = nil
                apps[item.id] = item
                if !item.hidden { placeRestored(item.id, from: tomb, grid: grid) }
                report.restored.append(item.displayName)
            } else {
                let item = s.makeAppItem()
                apps[item.id] = item
                appendToEnd(item.id, grid: grid)
                report.added.append(item.displayName)
            }
        }

        // 3. invariantes, pastas pequenas, páginas vazias, estouro de página
        report.dissolvedFolders = normalize(grid: grid)
        return report
    }

    /// Onde o app está agora: página/slot na grade, ou a pasta que o contém.
    func location(of appID: UUID) -> (pageIndex: Int, slotIndex: Int, folderID: UUID?) {
        for (pi, page) in pages.enumerated() {
            for (si, slot) in page.slots.enumerated() {
                switch slot {
                case .app(let id) where id == appID: return (pi, si, nil)
                case .folder(let fid) where folders[fid]?.appIDs.contains(appID) == true: return (pi, si, fid)
                default: break
                }
            }
        }
        return (pages.count, 0, nil)
    }

    private mutating func recordTombstone(for app: AppItem, now: Date) {
        let loc = location(of: app.id)
        tombstones.removeAll { $0.app.identityKey == app.identityKey }
        tombstones.append(Tombstone(app: app, removedAt: now, pageIndex: loc.pageIndex, slotIndex: loc.slotIndex,
                                    folderID: loc.folderID, folderName: loc.folderID.flatMap { folders[$0]?.name }))
    }

    private mutating func placeRestored(_ appID: UUID, from tomb: Tombstone, grid: GridSpec) {
        if let fid = tomb.folderID, var folder = folders[fid] {
            if var last = folder.pages.last, last.count < grid.capacity {
                last.append(appID)
                folder.pages[folder.pages.count - 1] = last
            } else {
                folder.pages.append([appID])
            }
            folders[fid] = folder
            return
        }
        if tomb.pageIndex < pages.count {
            let idx = min(tomb.slotIndex, pages[tomb.pageIndex].slots.count)
            pages[tomb.pageIndex].slots.insert(.app(appID), at: idx)
            return
        }
        appendToEnd(appID, grid: grid)
    }

    /// Layout padrão: todos os apps em ordem alfabética (Restaurar padrão, H3).
    public static func alphabetical(from scanned: [ScannedApp], grid: GridSpec) -> Layout {
        var layout = Layout()
        layout.reconcile(with: scanned, grid: grid, graceInterval: 0)
        return layout
    }
}
