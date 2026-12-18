import Foundation
import CoreGraphics

/// O que acontece se o item arrastado for solto agora.
public enum DropDecision: Equatable, Sendable {
    /// Inserir na posição `index` da página `page` (os vizinhos abrem espaço).
    case reorder(page: Int, index: Int)
    /// Soltar sobre um app: cria uma pasta com os dois (E1).
    case createFolder(page: Int, targetApp: UUID)
    /// Soltar no centro de uma pasta: adiciona o app a ela (E2).
    case intoFolder(page: Int, folder: UUID)
    /// Segurar sobre a pasta: abre para escolher a posição dentro dela (E2).
    case openFolder(folder: UUID)
}

/// Resolve, a cada movimento do cursor, o alvo do arrasto (D4, E1, E2).
///
/// Modelo (como no Launchpad clássico): o item arrastado deixa uma "lacuna" (`gap`) na grade; os vizinhos se
/// acomodam em volta dela. Fora do centro dos ícones o cursor escolhe onde fica a lacuna (reordenar, com
/// histerese de ~30% da célula para não haver saltos de linha). Parado sobre o **centro** de um ícone por um tempo,
/// o alvo vira "criar pasta"/"adicionar à pasta" — sem mexer nos vizinhos (a lacuna fica onde estava).
public struct DropResolver: Sendable {
    public var hysteresis: CGFloat = 0.30
    /// Cobre o corpo real do ícone (88% do diâmetro), evitando a "zona morta" onde o ícone foge antes do cursor entrar no centro.
    public var mergeRadiusFraction: CGFloat = 0.44
    public var appMergeDwell: TimeInterval = 0.28
    public var folderAddDwell: TimeInterval = 0.25
    public var folderOpenDwell: TimeInterval = 0.90

    public private(set) var decision: DropDecision?
    /// Onde está a lacuna (última decisão de reordenar).
    public private(set) var gap: (page: Int, index: Int)?
    private var dwellItem: UUID?
    private var dwellStart: TimeInterval = 0

    public init() {}

    public mutating func reset() { decision = nil; gap = nil; dwellItem = nil }

    /// Início do arrasto: a lacuna fica na posição de origem (quando o item vinha da grade).
    public mutating func begin(page: Int?, index: Int?) {
        reset()
        if let page, let index { gap = (page, index); decision = .reorder(page: page, index: index) }
    }

    /// - Parameters:
    ///   - point: posição do cursor em coordenadas locais à página `page`.
    ///   - slots: slots dessa página **sem** o item arrastado.
    ///   - canMerge: `true` se o item arrastado é um app (pastas não entram em outras pastas).
    /// - Returns: a decisão atual; `nil` enquanto não há alvo (ex.: item vindo de pasta sobre o centro de um ícone).
    @discardableResult
    public mutating func update(point: CGPoint, page: Int, slots: [Slot], metrics: GridMetrics,
                                canMerge: Bool, now: TimeInterval, isDrop: Bool = false) -> DropDecision? {
        guard let hit = metrics.slotIndex(at: point) else {
            dwellItem = nil
            return reorder(page: page, index: min(metrics.nearestSlot(to: point), slots.count), point: point, metrics: metrics, count: slots.count)
        }
        let gapIndex = (gap?.page == page) ? gap?.index : nil

        // item que está visualmente na célula `hit` (a lacuna desloca os da direita)
        var visual: Int?
        if let g = gapIndex { visual = hit == g ? nil : (hit < g ? hit : hit - 1) } else { visual = hit }

        if canMerge, let b = visual, b < slots.count, slots[b] != .empty {
            let c = metrics.iconFrame(hit)
            if hypot(point.x - c.midX, point.y - c.midY) <= metrics.iconSize * mergeRadiusFraction {
                let target = slots[b]
                let key: UUID? = { if case .app(let i) = target { return i }; if case .folder(let i) = target { return i }; return nil }()
                if dwellItem != key {
                    dwellItem = key
                    dwellStart = now
                    // Ao ir direto de um ícone para outro, limpa imediatamente o destaque do alvo anterior.
                    switch decision {
                    case .createFolder?, .intoFolder?, .openFolder?:
                        decision = gap.map { .reorder(page: $0.page, index: $0.index) }
                    default: break
                    }
                }
                let held = now - dwellStart
                switch target {
                case .app(let id) where isDrop || held >= appMergeDwell:
                    decision = .createFolder(page: page, targetApp: id)
                case .folder(let fid) where !isDrop && held >= folderOpenDwell:
                    decision = .openFolder(folder: fid)
                case .folder(let fid) where isDrop || held >= folderAddDwell:
                    decision = .intoFolder(page: page, folder: fid)
                default: break
                }
                return decision          // antes do tempo: mantém o alvo atual
            }
        }
        dwellItem = nil
        return reorder(page: page, index: min(hit, slots.count), point: point, metrics: metrics, count: slots.count)
    }

    /// Escolhe o índice da lacuna. A histerese vale **por eixo**: andar na horizontal não troca a linha enquanto o cursor
    /// continuar a menos de 30% de célula da linha atual (e vice-versa) — é isso que evita saltos de linha.
    private mutating func reorder(page: Int, index: Int, point: CGPoint, metrics: GridMetrics, count: Int) -> DropDecision {
        var chosen = index
        if let g = gap, g.page == page {
            let cols = metrics.columns
            let gi = min(g.index, metrics.capacity - 1)
            let cell = metrics.cellFrame(gi)
            let hx = cell.width * hysteresis, hy = cell.height * hysteresis
            let near = metrics.nearestSlot(to: point)
            var col = near % cols, row = near / cols
            if point.x >= cell.minX - hx && point.x <= cell.maxX + hx { col = gi % cols }
            if point.y >= cell.minY - hy && point.y <= cell.maxY + hy { row = gi / cols }
            chosen = min(row * cols + col, count)
            if index >= count && count <= metrics.capacity { chosen = min(chosen, count) }
        }
        gap = (page, chosen)
        decision = .reorder(page: page, index: chosen)
        return decision!
    }
}
