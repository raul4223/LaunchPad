import Foundation
import Testing
@testable import LaunchPadCore

@Suite("Busca tolerante a erros de digitação")
struct TypoToleranceTests {
    let names = ["LaunchPad", "Visual Studio Code", "Google Chrome", "Spotify", "WhatsApp", "Calculadora",
                 "Mail", "Música", "Notas", "Docker", "Ajustes do Sistema", "Node", "Safari", "Fotos"]
    var candidates: [SearchCandidate] { names.map { SearchCandidate(id: UUID(), displayName: $0, defaultName: $0) } }

    func top(_ query: String) -> String? {
        let c = candidates
        guard let id = FuzzyMatcher.rank(query: query, in: c).first?.id else { return nil }
        return c.first { $0.id == id }?.displayName
    }

    @Test func keyboardNeighbours() {
        #expect(TypoTolerance.adjacent("c", "x"))
        #expect(TypoTolerance.adjacent("a", "s"))
        #expect(TypoTolerance.adjacent("q", "a") && TypoTolerance.adjacent("a", "q"))
        #expect(TypoTolerance.adjacent("g", "b"))
        #expect(!TypoTolerance.adjacent("a", "p"))
        #expect(!TypoTolerance.adjacent("q", "z"))
    }

    @Test(arguments: [
        ("LaunxhPsd", "LaunchPad"),   // duas teclas vizinhas
        ("lunchPad", "LaunchPad"),    // letra esquecida
        ("laucnhpad", "LaunchPad"),   // letras invertidas
        ("launcchpad", "LaunchPad"),  // tecla dobrada
        ("spotfy", "Spotify"),
        ("whatsap", "WhatsApp"),
        ("chrme", "Google Chrome"),   // começo de outra palavra
        ("calculafora", "Calculadora"),
        ("vidual studio", "Visual Studio Code"),
        ("musica", "Música"),
        ("sfari", "Safari"),
    ])
    func findsIntendedApp(query: String, expected: String) {
        #expect(top(query) == expected, "\(query) → \(top(query) ?? "nada")")
    }

    @Test func exactMatchesStayFirstAndTyposDontFlood() {
        #expect(top("code") == "Visual Studio Code")
        let c = candidates
        let names = FuzzyMatcher.rank(query: "code", in: c).compactMap { m in c.first { $0.id == m.id }?.displayName }
        #expect(!names.contains("Node"), "\(names)")
        #expect(top("doc") == "Docker")
    }

    @Test func shortOrUnrelatedQueriesDontMatchByTypo() {
        #expect(FuzzyMatcher.rank(query: "zq", in: candidates).isEmpty)
        #expect(FuzzyMatcher.rank(query: "xyzwvk", in: candidates).isEmpty)
        #expect(TypoTolerance.allowedDistance(forLength: 2) == 0)
    }
}
