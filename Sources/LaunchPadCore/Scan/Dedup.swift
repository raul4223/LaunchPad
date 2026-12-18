import Foundation

/// Deduplicação (H5): por caminho real resolvido e por bundle id; ignora `.app` dentro de outro `.app`.
/// A ordem de entrada define a prioridade: a primeira ocorrência vence.
public enum Dedup {
    public static func apply(_ apps: [ScannedApp]) -> [ScannedApp] {
        // 1ª passada: por caminho real. Um alias nunca vence o app de verdade que aponta para o mesmo lugar.
        var byPath: [String: Int] = [:]
        var unique: [ScannedApp] = []
        for app in apps {
            if isNestedInAnotherApp(app.resolvedPath) { continue }
            if let idx = byPath[app.resolvedPath] {
                if unique[idx].isAlias && !app.isAlias { unique[idx] = app }
                continue
            }
            byPath[app.resolvedPath] = unique.count
            unique.append(app)
        }
        // 2ª passada: por bundle id (a primeira ocorrência, na ordem de prioridade das fontes, vence)
        var seenBundleIDs = Set<String>()
        var result: [ScannedApp] = []
        for app in unique {
            if let id = app.bundleID {
                guard seenBundleIDs.insert(id).inserted else { continue }
            }
            result.append(app)
        }
        return result
    }

    /// `true` se algum componente do caminho (exceto o último) termina em `.app`.
    public static func isNestedInAnotherApp(_ path: String) -> Bool {
        let comps = (path as NSString).pathComponents
        guard comps.count > 1 else { return false }
        return comps.dropLast().contains { $0.lowercased().hasSuffix(".app") }
    }
}
