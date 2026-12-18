import Foundation

/// Nome sugerido para uma pasta nova a partir da categoria do primeiro app (E1); senão "Sem título".
public enum FolderNaming {
    public static let untitled = "Sem título"

    private static let names: [String: String] = [
        "business": "Negócios", "developer-tools": "Desenvolvimento", "education": "Educação",
        "entertainment": "Entretenimento", "finance": "Finanças", "games": "Jogos",
        "graphics-design": "Design", "healthcare-fitness": "Saúde e fitness", "lifestyle": "Estilo de vida",
        "medical": "Medicina", "music": "Música", "news": "Notícias", "photography": "Fotografia",
        "productivity": "Produtividade", "reference": "Referência", "social-networking": "Social",
        "sports": "Esportes", "travel": "Viagens", "utilities": "Utilitários", "video": "Vídeo",
        "weather": "Clima", "action-games": "Jogos", "adventure-games": "Jogos", "arcade-games": "Jogos",
        "board-games": "Jogos", "card-games": "Jogos", "casino-games": "Jogos", "puzzle-games": "Jogos",
        "racing-games": "Jogos", "role-playing-games": "Jogos", "simulation-games": "Jogos",
        "sports-games": "Jogos", "strategy-games": "Jogos", "trivia-games": "Jogos", "word-games": "Jogos",
    ]

    /// `public.app-category.productivity` → "Produtividade".
    public static func name(forCategory category: String?) -> String {
        guard let category else { return untitled }
        let key = category.replacingOccurrences(of: "public.app-category.", with: "")
        return names[key] ?? untitled
    }
}
