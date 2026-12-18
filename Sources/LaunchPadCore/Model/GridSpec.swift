import Foundation

/// Tamanho da grade (colunas × linhas). Colunas 4–12, linhas 3–8 (plano, F4); padrão 7×5.
public struct GridSpec: Codable, Equatable, Hashable, Sendable {
    public static let columnRange = 4...12
    public static let rowRange = 3...8
    public static let standard = GridSpec(columns: 7, rows: 5)

    public let columns: Int
    public let rows: Int

    public init(columns: Int, rows: Int) {
        self.columns = min(max(columns, Self.columnRange.lowerBound), Self.columnRange.upperBound)
        self.rows = min(max(rows, Self.rowRange.lowerBound), Self.rowRange.upperBound)
    }

    /// Quantidade de itens que cabem em uma página.
    public var capacity: Int { columns * rows }
}
