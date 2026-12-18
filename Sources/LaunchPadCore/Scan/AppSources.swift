import Foundation

/// Uma pasta onde procurar apps.
public struct AppSource: Hashable, Sendable {
    public let url: URL
    /// Níveis de subpasta a percorrer (0 = só a própria pasta). Plano H5: até 2 níveis.
    public let maxDepth: Int

    public init(url: URL, maxDepth: Int = 2) {
        self.url = url
        self.maxDepth = maxDepth
    }
}

public enum AppSources {
    /// Fontes padrão (plano H4). A ordem é a prioridade de deduplicação.
    public static func defaults(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [AppSource] {
        [
            AppSource(url: URL(fileURLWithPath: "/Applications")),
            AppSource(url: URL(fileURLWithPath: "/System/Applications")),
            AppSource(url: URL(fileURLWithPath: "/System/Applications/Utilities")),
            AppSource(url: home.appendingPathComponent("Applications")),
            AppSource(url: URL(fileURLWithPath: "/System/Library/CoreServices/Applications")),
        ]
    }
}
