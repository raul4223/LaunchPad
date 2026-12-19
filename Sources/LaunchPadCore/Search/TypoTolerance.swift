import Foundation

/// Tolerância a erros de digitação: distância de edição (Damerau-Levenshtein) com pesos do teclado.
/// Trocar por uma tecla vizinha, dobrar uma tecla ou inverter duas letras custa menos que um erro qualquer.
/// O "dicionário" são os próprios nomes dos apps instalados (nome exibido, nome padrão e apelido).
public enum TypoTolerance {
    /// Linhas de letras do teclado QWERTY (vale para o ABNT2). Números ficam de fora de propósito:
    /// "App 4" no lugar de "App 3" é outro app, não um erro de digitação.
    private static let rows: [[Character]] = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map(Array.init)
    private static let position: [Character: (row: Int, col: Int)] = {
        var map: [Character: (Int, Int)] = [:]
        for (r, row) in rows.enumerated() { for (c, ch) in row.enumerated() { map[ch] = (r, c) } }
        return map
    }()

    /// Teclas vizinhas no teclado (mesma linha lado a lado, ou na linha de cima/baixo, considerando o deslocamento).
    public static func adjacent(_ a: Character, _ b: Character) -> Bool {
        guard a != b, let p = position[a], let q = position[b] else { return false }
        if p.row == q.row { return abs(p.col - q.col) == 1 }
        if q.row == p.row + 1 { return q.col == p.col || q.col == p.col - 1 }
        if q.row == p.row - 1 { return q.col == p.col || q.col == p.col + 1 }
        return false
    }

    static func substitutionCost(_ a: Character, _ b: Character) -> Double {
        a == b ? 0 : (adjacent(a, b) ? 0.5 : 1)
    }

    /// Distância entre a consulta e o melhor *começo* do texto (a pessoa ainda pode estar digitando).
    /// Os dois já devem vir dobrados (sem acento/caixa) e sem espaços.
    public static func prefixDistance(_ query: String, _ text: String) -> Double {
        let q = Array(query), t = Array(text)
        guard !q.isEmpty else { return 0 }
        guard !t.isEmpty else { return Double(q.count) }
        let n = q.count, m = t.count
        // custo de uma letra a mais na consulta: metade se for tecla repetida ou vizinha da anterior/seguinte
        func extraCost(_ i: Int) -> Double {
            let ch = q[i]
            let near = (i > 0 && (q[i - 1] == ch || adjacent(q[i - 1], ch)))
                || (i + 1 < n && (q[i + 1] == ch || adjacent(q[i + 1], ch)))
            return near ? 0.5 : 1
        }
        var d = Array(repeating: Array(repeating: 0.0, count: m + 1), count: n + 1)
        for i in 1...n { d[i][0] = d[i - 1][0] + extraCost(i - 1) }
        for j in 1...m { d[0][j] = Double(j) }
        for i in 1...n {
            for j in 1...m {
                var best = min(d[i - 1][j] + extraCost(i - 1),            // letra a mais digitada
                               d[i][j - 1] + 1,                            // letra esquecida
                               d[i - 1][j - 1] + substitutionCost(q[i - 1], t[j - 1]))
                if i > 1, j > 1, q[i - 1] == t[j - 2], q[i - 2] == t[j - 1] {
                    best = min(best, d[i - 2][j - 2] + 0.75)               // duas letras invertidas
                }
                d[i][j] = best
            }
        }
        // a consulta pode corresponder a um começo um pouco maior ou menor do nome
        let lo = max(1, n - 2), hi = min(m, n + 2)
        guard lo <= hi else { return d[n][m] }
        return (lo...hi).map { d[n][$0] }.min() ?? d[n][m]
    }

    /// Quanto erro é aceito para uma consulta deste tamanho (consultas curtas aceitam quase nada).
    public static func allowedDistance(forLength length: Int) -> Double {
        switch length {
        case ..<3: return 0
        case 3: return 0.5
        case 4...5: return 1
        case 6...8: return 1.5
        default: return 2
        }
    }
}
