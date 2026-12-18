import Foundation

/// Codificação de datas em JSON. O `.iso8601` padrão descarta frações de segundo e o layout relido deixaria de ser
/// idêntico ao da memória (ex.: `lastUsed`); por isso as datas vão como segundos desde 2001 (`Double` do próprio `Date`, ida e volta exata).
/// Na leitura, aceita também texto ISO 8601 (arquivos gravados por versões anteriores).
enum JSONDates {
    static func encoder(pretty: Bool = true) -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        e.dateEncodingStrategy = .deferredToDate
        return e
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { dec in
            let c = try dec.singleValueContainer()
            if let seconds = try? c.decode(Double.self) { return Date(timeIntervalSinceReferenceDate: seconds) }
            let text = try c.decode(String.self)
            let plain = ISO8601DateFormatter()
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = plain.date(from: text) ?? fractional.date(from: text) { return date }
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "data inválida: \(text)")
        }
        return d
    }
}
