import Foundation
import CoreGraphics

/// Margens reservadas nas bordas da área da janela (Dock, barra de menus).
public struct GridInsets: Equatable, Sendable {
    public var top: CGFloat
    public var left: CGFloat
    public var bottom: CGFloat
    public var right: CGFloat
    public init(top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0) {
        self.top = top; self.left = left; self.bottom = bottom; self.right = right
    }
    public static let zero = GridInsets()
}

/// Geometria da grade (plano F5: tamanho automático). Coordenadas com origem no canto superior esquerdo (y para baixo).
/// As posições de célula são "locais à página": a página `i` fica deslocada de `(i - pageOffset) * container.width`.
public struct GridMetrics: Equatable, Sendable {
    public let container: CGSize
    public let columns: Int
    public let rows: Int
    public let insets: GridInsets
    public let topBarHeight: CGFloat
    public let bottomBarHeight: CGFloat
    /// Retângulo (local à página) ocupado pelas células.
    public let gridRect: CGRect
    public let cellSize: CGSize
    public let iconSize: CGFloat

    public static let labelGap: CGFloat = 8
    public static let labelHeight: CGFloat = 18
    public static let searchBarSize = CGSize(width: 260, height: 36)

    public init(container: CGSize, columns: Int, rows: Int, insets: GridInsets = .zero,
                topBarHeight: CGFloat = 96, bottomBarHeight: CGFloat = 56,
                maxContentWidth: CGFloat = 1480, sideMarginFraction: CGFloat = 0.06,
                minIconSize: CGFloat = 40, maxIconSize: CGFloat = 128) {
        self.container = container
        self.columns = max(1, columns)
        self.rows = max(1, rows)
        self.insets = insets
        self.topBarHeight = topBarHeight
        self.bottomBarHeight = bottomBarHeight

        let availW = max(1, container.width - insets.left - insets.right)
        let availH = max(1, container.height - insets.top - insets.bottom - topBarHeight - bottomBarHeight)
        let contentW = min(availW * (1 - 2 * sideMarginFraction), maxContentWidth)
        gridRect = CGRect(x: insets.left + (availW - contentW) / 2, y: insets.top + topBarHeight, width: contentW, height: availH)
        cellSize = CGSize(width: contentW / CGFloat(self.columns), height: availH / CGFloat(self.rows))
        let byWidth = cellSize.width * 0.74
        let byHeight = cellSize.height - (Self.labelGap + Self.labelHeight) - 14
        iconSize = max(minIconSize, min(maxIconSize, min(byWidth, byHeight))).rounded(.down)
    }

    public init(container: CGSize, grid: GridSpec, insets: GridInsets = .zero,
                topBarHeight: CGFloat = 96, bottomBarHeight: CGFloat = 56) {
        self.init(container: container, columns: grid.columns, rows: grid.rows, insets: insets,
                  topBarHeight: topBarHeight, bottomBarHeight: bottomBarHeight)
    }

    public var capacity: Int { columns * rows }

    public func cellFrame(_ slot: Int) -> CGRect {
        let col = slot % columns, row = slot / columns
        return CGRect(x: gridRect.minX + CGFloat(col) * cellSize.width,
                      y: gridRect.minY + CGFloat(row) * cellSize.height,
                      width: cellSize.width, height: cellSize.height)
    }

    /// Altura do conjunto ícone + espaço + rótulo.
    public var blockHeight: CGFloat { iconSize + Self.labelGap + Self.labelHeight }

    public var itemHighlightWidth: CGFloat { min(cellSize.width - 8, iconSize + 30) }

    public func iconFrame(_ slot: Int) -> CGRect {
        let c = cellFrame(slot)
        return CGRect(x: c.midX - iconSize / 2, y: c.minY + (c.height - blockHeight) / 2, width: iconSize, height: iconSize)
    }

    public func labelFrame(_ slot: Int) -> CGRect {
        let i = iconFrame(slot), c = cellFrame(slot)
        let width = max(1, itemHighlightWidth - 16)
        return CGRect(x: c.midX - width / 2, y: i.maxY + Self.labelGap, width: width, height: Self.labelHeight)
    }

    /// Célula sob o ponto (coordenadas locais à página); `nil` fora da grade.
    public func slotIndex(at p: CGPoint) -> Int? {
        guard gridRect.contains(p) else { return nil }
        let col = min(columns - 1, Int((p.x - gridRect.minX) / cellSize.width))
        let row = min(rows - 1, Int((p.y - gridRect.minY) / cellSize.height))
        return row * columns + col
    }

    /// Slot numa grade vertical cujo número de linhas pode exceder o viewport.
    public func verticalSlotIndex(at p: CGPoint) -> Int? {
        guard p.x >= gridRect.minX, p.x < gridRect.maxX, p.y >= gridRect.minY else { return nil }
        let col = min(columns - 1, Int((p.x - gridRect.minX) / cellSize.width))
        let row = Int((p.y - gridRect.minY) / cellSize.height)
        return row * columns + col
    }

    /// Célula mais próxima, mesmo fora da grade.
    public func nearestSlot(to p: CGPoint) -> Int {
        let col = min(columns - 1, max(0, Int(floor((p.x - gridRect.minX) / cellSize.width))))
        let row = min(rows - 1, max(0, Int(floor((p.y - gridRect.minY) / cellSize.height))))
        return row * columns + col
    }

    public var searchBarFrame: CGRect {
        let availW = container.width - insets.left - insets.right
        return CGRect(x: insets.left + (availW - Self.searchBarSize.width) / 2, y: insets.top + 34,
                      width: Self.searchBarSize.width, height: Self.searchBarSize.height)
    }

    /// Centro dos pontinhos de página (centralizados acima do Dock).
    public var dotsCenter: CGPoint {
        CGPoint(x: insets.left + (container.width - insets.left - insets.right) / 2,
                y: container.height - insets.bottom - 26)
    }

    public static let dotSpacing: CGFloat = 22

    /// Centro do pontinho `i` entre `count`.
    public func dotCenter(_ i: Int, count: Int) -> CGPoint {
        CGPoint(x: dotsCenter.x + (CGFloat(i) - CGFloat(count - 1) / 2) * Self.dotSpacing, y: dotsCenter.y)
    }

    /// Pontinho sob o ponto (área de clique generosa: 22 × 32 pt); `nil` se não houver.
    public func dotIndex(at p: CGPoint, count: Int) -> Int? {
        guard count > 1, abs(p.y - dotsCenter.y) <= 16 else { return nil }
        for i in 0..<count where abs(p.x - dotCenter(i, count: count).x) <= Self.dotSpacing / 2 { return i }
        return nil
    }

    /// Posição horizontal da página `i` quando o deslocamento contínuo é `offset` (em páginas).
    public func pageOriginX(_ page: Int, offset: CGFloat) -> CGFloat { (CGFloat(page) - offset) * container.width }
}

/// Tamanho do painel de uma pasta aberta (E6): cresce com o conteúdo, sem passar da grade.
public enum FolderSizing {
    /// Colunas do painel para `count` apps (ou a grade inteira quando a pasta tem várias páginas).
    public static func columns(forCount count: Int, maxColumns: Int) -> Int {
        let c = Int(ceil(sqrt(Double(max(count, 1)) * 1.6)))
        return min(max(c, 3), max(3, maxColumns))
    }
    public static func rows(forCount count: Int, columns: Int, maxRows: Int) -> Int {
        min(max(1, Int(ceil(Double(max(count, 1)) / Double(columns)))), maxRows)
    }
    /// Colunas × linhas do painel de `folder`.
    public static func dimensions(for folder: Folder, grid: GridSpec) -> (columns: Int, rows: Int) {
        let n = folder.pages.count > 1 ? grid.capacity : (folder.pages.first?.count ?? 0)
        let c = columns(forCount: n, maxColumns: grid.columns)
        return (c, rows(forCount: n, columns: c, maxRows: grid.rows))
    }
}
