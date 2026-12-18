import Foundation

/// Busca sobre o layout inteiro (C6, C7): apps na grade e dentro de pastas; ocultos só se pedido.
public enum LauncherSearch {
    public static func results(query: String, layout: Layout, includeHidden: Bool = false) -> [UUID] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        let candidates = layout.apps.values
            .filter { includeHidden || !$0.hidden }
            .filter { !$0.isMissing }
            .map(SearchCandidate.init)
        return FuzzyMatcher.rank(query: trimmed, in: candidates).map(\.id)
    }
}
