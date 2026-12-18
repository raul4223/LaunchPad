import Foundation

/// Item que ocupa um slot da grade.
public enum ItemRef: Hashable, Sendable {
    case app(UUID)
    case folder(UUID)

    public var slot: Slot {
        switch self { case .app(let id): return .app(id); case .folder(let id): return .folder(id) }
    }
    public init?(_ slot: Slot) {
        switch slot { case .app(let id): self = .app(id); case .folder(let id): self = .folder(id); case .empty: return nil }
    }
}

/// Edições do usuário sobre o layout: mover, criar pasta, adicionar a pasta, sair da pasta, renomear.
/// São funções puras sobre `Layout` — a UI usa as mesmas para a prévia do arrasto e para confirmar o soltar.
extension Layout {
    // MARK: Consultas

    /// Página/slot de um item na grade (de nível superior).
    public func position(of item: ItemRef) -> (page: Int, slot: Int)? {
        for (pi, page) in pages.enumerated() {
            if let si = page.slots.firstIndex(of: item.slot) { return (pi, si) }
        }
        return nil
    }

    /// Pasta que contém o app, se houver.
    public func folderID(containing appID: UUID) -> UUID? {
        folders.first { $0.value.appIDs.contains(appID) }?.key
    }

    // MARK: Base e prévia do arrasto

    /// Layout "base" de um arrasto: o item sai de onde estava (da grade ou da pasta), sem limpar nada
    /// (páginas vazias e pastas pequenas só são arrumadas ao confirmar).
    public func removingForDrag(_ item: ItemRef) -> Layout {
        var l = self
        switch item {
        case .app(let id):
            l.removePlacement(of: id)
        case .folder(let id):
            for pi in l.pages.indices { l.pages[pi].slots.removeAll { $0 == .folder(id) } }
        }
        return l
    }

    /// Aplica a decisão de soltar. `self` deve ser o layout **base** (item já removido de onde estava).
    /// Devolve o layout resultante, já arrumado (`tidy`; com `preview` só reflui as páginas). `nil` se não puder ser aplicada.
    public func applyingDrop(_ decision: DropDecision, item: ItemRef, grid: GridSpec, folderName: String? = nil,
                             preview: Bool = false) -> Layout? {
        var l = self
        switch decision {
        case .reorder(let page, let index):
            l.insert(item, page: page, index: index)
        case .createFolder(_, let targetApp):
            guard case .app(let dragged) = item, dragged != targetApp,
                  l.apps[targetApp] != nil, l.apps[dragged] != nil,
                  l.folderID(containing: targetApp) == nil else { return nil }
            guard let at = l.position(of: .app(targetApp)) else { return nil }
            let name = folderName ?? FolderNaming.name(forCategory: l.apps[targetApp]?.category)
            let folder = Folder(name: name, pages: [[targetApp, dragged]])
            l.folders[folder.id] = folder
            l.pages[at.page].slots[at.slot] = .folder(folder.id)
        case .intoFolder(_, let fid), .openFolder(let fid):
            guard case .app(let dragged) = item, var folder = l.folders[fid] else { return nil }
            if var last = folder.pages.last, last.count < grid.capacity {
                last.append(dragged)
                folder.pages[folder.pages.count - 1] = last
            } else {
                folder.pages.append([dragged])
            }
            l.folders[fid] = folder
        }
        // prévia: só faz o que passa da capacidade transbordar; ao confirmar, arruma tudo
        if preview { l.repaginate(grid: grid) } else { l.tidy(grid: grid) }
        return l
    }

    /// Insere o item na página/posição (cria páginas se `page` passar do fim). Um `.empty` na posição é ocupado.
    mutating func insert(_ item: ItemRef, page: Int, index: Int) {
        while pages.count <= page { pages.append(Page()) }
        let slot = item.slot
        let i = min(max(index, 0), pages[page].slots.count)
        if i < pages[page].slots.count, pages[page].slots[i] == .empty {
            pages[page].slots[i] = slot
        } else {
            pages[page].slots.insert(slot, at: i)
        }
    }

    /// Arruma o layout depois de uma edição: pastas com menos de 2 apps dissolvem, páginas vazias somem,
    /// o que passa da capacidade transborda para a página seguinte.
    public mutating func tidy(grid: GridSpec) {
        dissolveSmallFolders()
        removeEmptyPages()
        repaginate(grid: grid)
    }

    // MARK: Operações diretas (sem prévia)

    /// Move um item para `page`/`index` (a grade ou, se o app estava numa pasta, para fora dela). Atalho de base + drop.
    @discardableResult
    public mutating func move(_ item: ItemRef, toPage page: Int, index: Int, grid: GridSpec) -> Bool {
        let base = removingForDrag(item)
        guard let result = base.applyingDrop(.reorder(page: page, index: index), item: item, grid: grid) else { return false }
        self = result
        return true
    }

    /// Cria uma pasta com `dragged` solto sobre `target`.
    @discardableResult
    public mutating func createFolder(dragging dragged: UUID, onto target: UUID, grid: GridSpec, name: String? = nil) -> UUID? {
        let before = Set(folders.keys)
        let base = removingForDrag(.app(dragged))
        guard let result = base.applyingDrop(.createFolder(page: 0, targetApp: target), item: .app(dragged), grid: grid, folderName: name)
        else { return nil }
        self = result
        return folders.keys.first { !before.contains($0) }
    }

    /// Agrupa uma coleção de apps visíveis em uma pasta, preservando a ordem informada.
    @discardableResult
    public mutating func groupApps(_ ids: [UUID], name: String, grid: GridSpec) -> UUID? {
        var seen = Set<UUID>()
        let eligible = ids.filter { id in
            guard seen.insert(id).inserted, apps[id] != nil, apps[id]?.hidden == false, folderID(containing: id) == nil else { return false }
            return position(of: .app(id)) != nil
        }
        guard eligible.count >= 2,
              let folderID = createFolder(dragging: eligible[1], onto: eligible[0], grid: grid, name: name) else { return nil }
        for id in eligible.dropFirst(2) { _ = add(app: id, toFolder: folderID, grid: grid) }
        return folderID
    }

    /// Adiciona o app a uma pasta existente.
    @discardableResult
    public mutating func add(app appID: UUID, toFolder fid: UUID, grid: GridSpec) -> Bool {
        let base = removingForDrag(.app(appID))
        guard let result = base.applyingDrop(.intoFolder(page: 0, folder: fid), item: .app(appID), grid: grid) else { return false }
        self = result
        return true
    }

    /// Reordena um app dentro da própria pasta (E2/E6): posição `index` na página interna `page`.
    public mutating func moveWithinFolder(app appID: UUID, folder fid: UUID, toPage page: Int, index: Int, grid: GridSpec) {
        guard let folder = folders[fid], folder.appIDs.contains(appID) else { return }
        insert(app: appID, intoFolder: fid, page: page, index: index, grid: grid)
    }

    /// Coloca o app (que pode vir da grade ou de outra pasta) numa posição da pasta. O app sai de onde estava.
    /// A pasta é reflowada em páginas de `grid.capacity`.
    public mutating func insert(app appID: UUID, intoFolder fid: UUID, page: Int, index: Int, grid: GridSpec) {
        guard folders[fid] != nil, apps[appID] != nil else { return }
        // posição relativa, calculada antes de tirar o app (se ele já estava na pasta, índices contam sem ele)
        removePlacement(of: appID)
        var folder = folders[fid]!
        folder.pages = folder.pages.map { $0.filter { $0 != appID } }
        while folder.pages.count <= page { folder.pages.append([]) }
        let i = min(max(index, 0), folder.pages[page].count)
        folder.pages[page].insert(appID, at: i)
        let flat = folder.pages.flatMap { $0 }
        folder.pages = stride(from: 0, to: flat.count, by: grid.capacity).map { Array(flat[$0 ..< min($0 + grid.capacity, flat.count)]) }
        folders[fid] = folder
    }

    /// Renomeia a pasta (nome vazio vira "Sem título").
    public mutating func renameFolder(_ fid: UUID, to name: String) {
        guard var f = folders[fid] else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        f.name = trimmed.isEmpty ? FolderNaming.untitled : trimmed
        folders[fid] = f
    }

    /// Define o apelido do app (D8); vazio volta ao nome padrão.
    public mutating func setAlias(_ alias: String?, for appID: UUID) {
        guard var a = apps[appID] else { return }
        let trimmed = alias?.trimmingCharacters(in: .whitespacesAndNewlines)
        a.alias = (trimmed?.isEmpty ?? true) || trimmed == a.defaultName ? nil : trimmed
        apps[appID] = a
    }

    /// Registra a abertura de um app (frequência e último uso).
    public mutating func recordLaunch(of appID: UUID, at date: Date = Date()) {
        guard var a = apps[appID] else { return }
        a.launchCount += 1
        a.lastUsed = date
        apps[appID] = a
    }
}
