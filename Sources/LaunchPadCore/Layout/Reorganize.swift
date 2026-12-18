import Foundation

public enum FolderOrder: Equatable, Sendable { case mixed, beforeApps, afterApps }

public extension Layout {
    /// Reorganiza o layout com critérios transparentes. A chamada fica dentro de `LayoutStore.mutateDestructive` na UI.
    mutating func reorganize(by mode: LauncherSortMode, ascending: Bool, grid: GridSpec,
                             sortFolders: Bool = false, fillEmptySlots: Bool = true,
                             unpackFolders: Bool = false, folderOrder: FolderOrder = .mixed) {
        if unpackFolders {
            for id in Array(folders.keys).sorted(by: { $0.uuidString < $1.uuidString }) { dissolveFolder(id, grid: grid) }
        }

        func members(_ slot: Slot) -> [AppItem] {
            switch slot {
            case .app(let id): return apps[id].map { [$0] } ?? []
            case .folder(let id): return (folders[id]?.appIDs ?? []).compactMap { apps[$0] }
            case .empty: return []
            }
        }
        func displayName(_ slot: Slot) -> String {
            switch slot {
            case .app(let id): return apps[id]?.displayName ?? ""
            case .folder(let id): return folders[id]?.name ?? ""
            case .empty: return ""
            }
        }
        func ordered(_ left: Slot, _ right: Slot) -> Bool {
            if folderOrder != .mixed {
                let leftFolder: Bool = { if case .folder = left { true } else { false } }()
                let rightFolder: Bool = { if case .folder = right { true } else { false } }()
                if leftFolder != rightFolder { return folderOrder == .beforeApps ? leftFolder : !leftFolder }
            }
            let a = members(left), b = members(right)
            let comparison: ComparisonResult
            switch mode {
            case .manual: return false
            case .name: comparison = displayName(left).localizedStandardCompare(displayName(right))
            case .dateAdded: comparison = (a.compactMap(\.dateAdded).max() ?? .distantPast).compare(b.compactMap(\.dateAdded).max() ?? .distantPast)
            case .lastUsed: comparison = (a.compactMap(\.lastUsed).max() ?? .distantPast).compare(b.compactMap(\.lastUsed).max() ?? .distantPast)
            case .frequency:
                let ac = a.reduce(0) { $0 + $1.launchCount }, bc = b.reduce(0) { $0 + $1.launchCount }
                if ac != bc { return ascending ? ac < bc : ac > bc }
                comparison = displayName(left).localizedStandardCompare(displayName(right))
            case .category: comparison = (a.first?.category ?? "").localizedStandardCompare(b.first?.category ?? "")
            }
            if comparison == .orderedSame { return displayName(left).localizedStandardCompare(displayName(right)) == .orderedAscending }
            return ascending ? comparison == .orderedAscending : comparison == .orderedDescending
        }

        let original = pages.flatMap(\.slots)
        let items: [Slot]
        if fillEmptySlots {
            items = mode == .manual ? original.filter { $0 != .empty } : original.filter { $0 != .empty }.sorted(by: ordered)
        } else {
            let occupiedIndices = original.indices.filter { original[$0] != .empty }
            let occupied = occupiedIndices.map { original[$0] }.sorted(by: ordered)
            var preserved = original
            for (index, slot) in zip(occupiedIndices, occupied) { preserved[index] = slot }
            items = preserved
        }
        let pageIDs = pages.map(\.id)
        pages = stride(from: 0, to: items.count, by: grid.capacity).map {
            Page(id: $0 / grid.capacity < pageIDs.count ? pageIDs[$0 / grid.capacity] : UUID(), slots: Array(items[$0..<min($0 + grid.capacity, items.count)]))
        }
        if pages.isEmpty { pages = [Page()] }

        if sortFolders && mode != .manual {
            for id in Array(folders.keys) {
                guard var folder = folders[id] else { continue }
                let ids = folder.appIDs
                let sortedIDs = ids.sorted { ordered(.app($0), .app($1)) }
                folder.pages = stride(from: 0, to: sortedIDs.count, by: grid.capacity).map {
                    Array(sortedIDs[$0..<min($0 + grid.capacity, sortedIDs.count)])
                }
                folders[id] = folder
            }
        }
        removeEmptyPages()
        if pages.isEmpty { pages = [Page()] }
        repaginate(grid: grid)
    }
}

extension Layout {
    /// Ordena só os apps de uma pasta por nome (menu da pasta), mantendo a pasta onde está.
    @discardableResult
    public mutating func sortFolderByName(_ folderID: UUID, grid: GridSpec) -> Bool {
        guard var folder = folders[folderID] else { return false }
        let ids = folder.appIDs.sorted {
            (apps[$0]?.displayName ?? "").localizedStandardCompare(apps[$1]?.displayName ?? "") == .orderedAscending
        }
        let pages = stride(from: 0, to: ids.count, by: grid.capacity).map { Array(ids[$0..<min($0 + grid.capacity, ids.count)]) }
        guard pages != folder.pages else { return false }
        folder.pages = pages
        folders[folderID] = folder
        return true
    }
}
