import Foundation

/// Candidato à busca: nome exibido, nome padrão e apelido (C7).
public struct SearchCandidate: Hashable, Sendable {
    public let id: UUID
    public let displayName: String
    public let defaultName: String
    public let alias: String?

    public init(id: UUID, displayName: String, defaultName: String, alias: String? = nil) {
        self.id = id
        self.displayName = displayName
        self.defaultName = defaultName
        self.alias = alias
    }

    public init(_ app: AppItem) {
        self.init(id: app.id, displayName: app.displayName, defaultName: app.defaultName, alias: app.alias)
    }
}

/// Qualidade do casamento, da melhor para a pior (plano C7): prefixo > iniciais > camelCase/palavra > substring.
public enum MatchKind: Int, Comparable, Sendable {
    case prefix = 0
    case initials = 1
    case wordStart = 2      // início de uma palavra ou "corcova" camelCase no meio do nome
    case substring = 3
    case typo = 4           // casou só tolerando erro de digitação (posição = distância × 100)

    public static func < (a: MatchKind, b: MatchKind) -> Bool { a.rawValue < b.rawValue }
}

public struct FuzzyMatch: Hashable, Sendable {
    public let id: UUID
    public let kind: MatchKind
    /// Posição do casamento no texto (menor é melhor dentro do mesmo `kind`).
    public let position: Int
    /// Nome que casou.
    public let matchedText: String
}

public enum FuzzyMatcher {
    /// Remove caracteres invisíveis (categoria Cf: hífen opcional U+00AD, espaços de largura zero U+200B–U+200D,
    /// U+2060, BOM etc.). Alguns nomes do sistema trazem esses caracteres no meio ("Compartilha\u{00AD}mento").
    public static func stripInvisible(_ s: String) -> String {
        guard s.unicodeScalars.contains(where: { $0.properties.generalCategory == .format }) else { return s }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: s.unicodeScalars.filter { $0.properties.generalCategory != .format })
        return String(view)
    }

    /// Ignora acentos, caixa e caracteres invisíveis.
    public static func fold(_ s: String) -> String {
        stripInvisible(s).folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
    }

    /// Palavras do texto, separando por não-alfanuméricos e por "corcovas" de camelCase
    /// ("GarageBand" → Garage, Band; "XMLParser" → XML, Parser; "iMovie" → i, Movie).
    public static func words(_ text: String) -> [String] {
        var words: [String] = []
        var current: [Character] = []
        let chars = Array(stripInvisible(text))
        func flush() { if !current.isEmpty { words.append(String(current)); current = [] } }
        for (i, ch) in chars.enumerated() {
            guard ch.isLetter || ch.isNumber else { flush(); continue }
            if let prev = current.last {
                let next = i + 1 < chars.count ? chars[i + 1] : nil
                let lowerToUpper = prev.isLowercase && ch.isUppercase
                let acronymEnd = prev.isUppercase && ch.isUppercase && (next?.isLowercase ?? false)
                let letterDigit = (prev.isLetter && ch.isNumber) || (prev.isNumber && ch.isLetter)
                if lowerToUpper || acronymEnd || letterDigit { flush() }
            }
            current.append(ch)
        }
        flush()
        return words
    }

    /// Avalia um texto contra a consulta (já dobrada). `nil` se não casa.
    static func evaluate(query q: String, text: String) -> (kind: MatchKind, position: Int)? {
        guard !q.isEmpty else { return nil }
        let t = fold(text)
        if t.hasPrefix(q) { return (.prefix, 0) }

        let ws = words(text).map(fold)
        if ws.count > 1 {
            // iniciais: "vsc" → Visual Studio Code (a consulta é prefixo da sequência de iniciais)
            let initials = String(ws.compactMap { $0.first })
            if initials.hasPrefix(q) { return (.initials, 0) }
        }
        // início de palavra/corcova no meio do nome, inclusive várias palavras coladas ("studio c")
        var offset = 0
        var wordPositions: [Int] = []
        for w in ws { wordPositions.append(offset); offset += w.count }
        let joined = ws.joined()
        for (i, start) in wordPositions.enumerated() where i > 0 {
            if joined.dropFirst(start).hasPrefix(q) { return (.wordStart, start) }
        }
        // início de palavra casando através de espaços ("studio code")
        let spaced = ws.joined(separator: " ")
        if q.contains(" "), let r = spaced.range(of: q), r.lowerBound == spaced.startIndex
            || spaced[spaced.index(before: r.lowerBound)] == " " {
            return (.wordStart, spaced.distance(from: spaced.startIndex, to: r.lowerBound))
        }
        if let r = t.range(of: q) { return (.substring, t.distance(from: t.startIndex, to: r.lowerBound)) }
        return nil
    }

    /// Melhor casamento de um candidato (considera nome exibido, nome padrão e apelido).
    public static func bestMatch(query: String, candidate: SearchCandidate) -> FuzzyMatch? {
        let q = fold(query).trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return nil }
        var texts = [candidate.displayName, candidate.defaultName]
        if let alias = candidate.alias, !alias.isEmpty { texts.append(alias) }
        var best: FuzzyMatch?
        for text in texts {
            guard let r = evaluate(query: q, text: text) else { continue }
            let m = FuzzyMatch(id: candidate.id, kind: r.kind, position: r.position, matchedText: text)
            if let b = best {
                if (m.kind, m.position, m.matchedText.count) < (b.kind, b.position, b.matchedText.count) { best = m }
            } else {
                best = m
            }
        }
        if best == nil { best = typoMatch(query: q, candidate: candidate, texts: texts) }
        return best
    }

    /// Casamento por erro de digitação: compara a consulta com o começo do nome e de cada palavra.
    static func typoMatch(query q: String, candidate: SearchCandidate, texts: [String]) -> FuzzyMatch? {
        let compactQuery = q.filter { !$0.isWhitespace }
        let allowed = TypoTolerance.allowedDistance(forLength: compactQuery.count)
        guard allowed > 0 else { return nil }
        var best: (distance: Double, text: String)?
        for text in texts {
            let ws = words(text).map(fold)
            guard !ws.isEmpty else { continue }
            // o nome inteiro (palavras coladas) e o nome a partir de cada palavra; começar no meio custa um pouco
            for start in ws.indices {
                let tail = ws[start...].joined()
                let raw = TypoTolerance.prefixDistance(compactQuery, tail)
                guard raw <= allowed else { continue }
                let distance = raw + (start == 0 ? 0 : 0.25)   // só para ordenar: começo do nome vence
                if distance < (best?.distance ?? .infinity) { best = (distance, text) }
            }
        }
        guard let best else { return nil }
        return FuzzyMatch(id: candidate.id, kind: .typo, position: Int((best.distance * 100).rounded()), matchedText: best.text)
    }

    /// Resultados ordenados por qualidade: tipo de casamento, posição, tamanho do nome, ordem alfabética.
    /// Casamentos por erro de digitação só entram quando nada casa de verdade, ou quando estão a um toque de tecla
    /// vizinha (distância ≤ 0,5): assim "code" não traz "Node" junto com "Visual Studio Code".
    public static func rank(query: String, in candidates: [SearchCandidate]) -> [FuzzyMatch] {
        let all = candidates.compactMap { bestMatch(query: query, candidate: $0) }
        let hasExact = all.contains { $0.kind != .typo }
        return all
            .filter { !hasExact || $0.kind != .typo || $0.position <= 50 }
            .sorted { a, b in
                if a.kind != b.kind { return a.kind < b.kind }
                if a.position != b.position { return a.position < b.position }
                if a.matchedText.count != b.matchedText.count { return a.matchedText.count < b.matchedText.count }
                return a.matchedText.localizedStandardCompare(b.matchedText) == .orderedAscending
            }
    }
}
