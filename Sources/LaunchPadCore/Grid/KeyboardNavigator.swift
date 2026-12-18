import Foundation

public struct GridPosition: Hashable, Sendable {
    public var page: Int
    public var slot: Int
    public init(page: Int, slot: Int) { self.page = page; self.slot = slot }
}

public enum NavDirection: Sendable { case left, right, up, down }

/// Navegação por teclado (C1, C2): o destaque só para em slots ocupados.
/// `occupied[p][s]` diz se o slot `s` da página `p` tem item.
public enum KeyboardNavigator {
    public static func first(occupied: [[Bool]]) -> GridPosition? {
        for (p, page) in occupied.enumerated() { if let s = page.firstIndex(of: true) { return GridPosition(page: p, slot: s) } }
        return nil
    }

    public static func last(occupied: [[Bool]]) -> GridPosition? {
        for p in occupied.indices.reversed() { if let s = occupied[p].lastIndex(of: true) { return GridPosition(page: p, slot: s) } }
        return nil
    }

    /// Setas. Sem destaque atual, a primeira seta seleciona o primeiro item.
    public static func move(_ pos: GridPosition?, _ dir: NavDirection, occupied: [[Bool]], columns: Int) -> GridPosition? {
        guard let pos, occupied.indices.contains(pos.page) else { return first(occupied: occupied) }
        let page = occupied[pos.page]
        switch dir {
        case .right:
            if let s = (pos.slot + 1 ..< max(page.count, pos.slot + 1)).first(where: { page[$0] }) { return GridPosition(page: pos.page, slot: s) }
            // passar do fim da página vira a página (C2)
            for p in (pos.page + 1)..<max(occupied.count, pos.page + 1) {
                if let s = occupied[p].firstIndex(of: true) { return GridPosition(page: p, slot: s) }
            }
            return pos
        case .left:
            if pos.slot > 0, let s = (0 ..< pos.slot).last(where: { page[$0] }) { return GridPosition(page: pos.page, slot: s) }
            for p in stride(from: pos.page - 1, through: 0, by: -1) {
                if let s = occupied[p].lastIndex(of: true) { return GridPosition(page: p, slot: s) }
            }
            return pos
        case .down:
            return vertical(pos, rowDelta: 1, page: page, columns: columns)
        case .up:
            return vertical(pos, rowDelta: -1, page: page, columns: columns)
        }
    }

    private static func vertical(_ pos: GridPosition, rowDelta: Int, page: [Bool], columns: Int) -> GridPosition {
        let row = pos.slot / columns, col = pos.slot % columns
        let target = row + rowDelta
        guard target >= 0 else { return pos }
        let start = target * columns
        guard start < page.count else { return pos }
        let rowSlots = start ..< min(start + columns, page.count)
        guard rowSlots.contains(where: { page[$0] }) else { return pos }
        if col < rowSlots.count, page[start + col] { return GridPosition(page: pos.page, slot: start + col) }
        // coluna vazia nessa linha: o ocupado mais próximo
        let best = rowSlots.filter { page[$0] }.min { abs(($0 - start) - col) < abs(($1 - start) - col) }!
        return GridPosition(page: pos.page, slot: best)
    }

    /// ⌘← / ⌘→: vai para a página vizinha, mantendo a coluna/linha quando possível.
    public static func pageStep(_ pos: GridPosition?, delta: Int, occupied: [[Bool]]) -> GridPosition? {
        guard let pos else { return first(occupied: occupied) }
        let p = pos.page + delta
        guard occupied.indices.contains(p) else { return pos }
        let page = occupied[p]
        if pos.slot < page.count, page[pos.slot] { return GridPosition(page: p, slot: pos.slot) }
        if let s = page.indices.filter({ page[$0] }).min(by: { abs($0 - pos.slot) < abs($1 - pos.slot) }) {
            return GridPosition(page: p, slot: s)
        }
        // página sem itens: tenta a seguinte nesse sentido
        return pageStep(GridPosition(page: p, slot: pos.slot), delta: delta, occupied: occupied).flatMap { $0.page == p ? pos : $0 }
    }
}
