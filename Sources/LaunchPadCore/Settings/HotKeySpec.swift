import Foundation

/// Atalho global (A3). Modificadores no formato do Carbon (`cmdKey`, `shiftKey`, `optionKey`, `controlKey`).
public struct HotKeySpec: Codable, Equatable, Hashable, Sendable {
    public static let cmd: UInt32 = 0x0100
    public static let shift: UInt32 = 0x0200
    public static let option: UInt32 = 0x0800
    public static let control: UInt32 = 0x1000

    public var keyCode: UInt32
    public var modifiers: UInt32

    public init(keyCode: UInt32, modifiers: UInt32) { self.keyCode = keyCode; self.modifiers = modifiers }

    /// Padrão do plano: ⌥Espaço.
    public static let optionSpace = HotKeySpec(keyCode: 49, modifiers: option)

    private static let keyCodes: [String: UInt32] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
        "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "return": 36,
        "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
        "tab": 48, "space": 49, "`": 50, "delete": 51, "esc": 53,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109,
        "f11": 103, "f12": 111, "f13": 105, "f14": 107, "f15": 113, "f16": 106, "f17": 64, "f18": 79, "f19": 80, "f20": 90,
    ]

    /// Lê "opt+space", "ctrl+opt+l", "cmd+shift+f1"… `nil` se inválido ou sem modificador.
    public init?(parsing text: String) {
        var mods: UInt32 = 0
        var key: UInt32?
        for raw in text.lowercased().split(separator: "+") {
            let part = raw.trimmingCharacters(in: .whitespaces)
            switch part {
            case "cmd", "command", "⌘": mods |= Self.cmd
            case "shift", "⇧": mods |= Self.shift
            case "opt", "option", "alt", "⌥": mods |= Self.option
            case "ctrl", "control", "⌃": mods |= Self.control
            case "espaço", "espaco": key = 49
            default:
                guard let k = Self.keyCodes[part] else { return nil }
                key = k
            }
        }
        guard let key, mods != 0 else { return nil }
        self.init(keyCode: key, modifiers: mods)
    }

    /// Texto para mostrar ao usuário, ex.: "⌃⌥⇧⌘Espaço".
    public var displayString: String {
        var s = ""
        if modifiers & Self.control != 0 { s += "⌃" }
        if modifiers & Self.option != 0 { s += "⌥" }
        if modifiers & Self.shift != 0 { s += "⇧" }
        if modifiers & Self.cmd != 0 { s += "⌘" }
        let name = Self.keyCodes.first { $0.value == keyCode }?.key ?? "?"
        switch name {
        case "space": s += "Espaço"
        case "return": s += "Return"
        case "tab": s += "Tab"
        case "delete": s += "Apagar"
        case "esc": s += "Esc"
        default: s += name.uppercased()
        }
        return s
    }
}
