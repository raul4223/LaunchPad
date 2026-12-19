import Foundation

public enum LauncherDisplayMode: String, Codable, Sendable, CaseIterable { case fullscreen, window }
public enum LauncherNavigationMode: String, Codable, Sendable, CaseIterable { case paged, vertical }
public enum LauncherSortMode: String, Codable, Sendable, CaseIterable {
    case manual, name, dateAdded, lastUsed, frequency, category
    public var defaultAscending: Bool { self == .manual || self == .name || self == .category }
}
public enum LauncherScreenChoice: String, Codable, Sendable, CaseIterable { case cursor, main, active, dock }
/// Fundo do launcher. `wallpaper` usa o papel de parede do Mac (desfocado ou não, conforme `blurWallpaper`);
/// `custom` usa uma cor sólida ou um degradê do próprio usuário (`customBackground`);
/// `image` usa uma foto (ou um quadro de vídeo) escolhida pelo usuário, desfocada ou não (`blurCustomImage`).
/// O antigo modo "glass" deixava a mesa (pastas e arquivos) aparecer por trás e é migrado para `wallpaper`.
public enum LauncherBackgroundMode: String, Codable, Sendable, CaseIterable {
    case wallpaper, custom, image
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = LauncherBackgroundMode(rawValue: raw) ?? .wallpaper
    }
}

/// Os três fundos oferecidos nos Ajustes.
public enum LauncherBackgroundChoice: String, Sendable, CaseIterable {
    case blurredWallpaper, wallpaper, image, custom
}

public enum CustomBackgroundStyle: String, Codable, Sendable, CaseIterable { case solid, linear, radial }

/// Cor RGB guardada como texto hexadecimal (`#RRGGBB`), fácil de ler e editar no JSON.
public struct RGBColor: Equatable, Sendable {
    public var red: Double, green: Double, blue: Double
    public init(red: Double, green: Double, blue: Double) {
        self.red = min(max(red, 0), 1); self.green = min(max(green, 0), 1); self.blue = min(max(blue, 0), 1)
    }
    public init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        if text.count == 3 { text = text.map { "\($0)\($0)" }.joined() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
    public var hex: String {
        func byte(_ v: Double) -> Int { Int((v * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }
}

/// Fundo personalizado: cor sólida (usa a 1ª cor) ou degradê linear/radial com 2 ou 3 cores.
public struct CustomBackground: Codable, Equatable, Sendable {
    public static let maxColors = 3
    public var style: CustomBackgroundStyle = .linear
    public var colors: [String] = ["#1C2541", "#5B2A86"]
    /// Ângulo do degradê linear em graus (0 = da esquerda para a direita, 90 = de baixo para cima).
    public var angle: Double = 135

    public init(style: CustomBackgroundStyle = .linear, colors: [String] = ["#1C2541", "#5B2A86"], angle: Double = 135) {
        self.style = style
        self.colors = colors
        self.angle = angle
        normalize()
    }

    /// Cores válidas, já limitadas a 1…3 (sólido usa só a primeira).
    public var rgbColors: [RGBColor] {
        let parsed = colors.compactMap(RGBColor.init(hex:))
        let list = parsed.isEmpty ? [RGBColor(red: 0.11, green: 0.15, blue: 0.25)] : parsed
        return style == .solid ? [list[0]] : Array((list.count == 1 ? list + list : list).prefix(Self.maxColors))
    }

    public mutating func normalize() {
        colors = colors.compactMap { RGBColor(hex: $0)?.hex }
        if colors.isEmpty { colors = ["#1C2541"] }
        if colors.count > Self.maxColors { colors = Array(colors.prefix(Self.maxColors)) }
        if !angle.isFinite { angle = 135 }
        angle = angle.truncatingRemainder(dividingBy: 360)
        if angle < 0 { angle += 360 }
    }

    /// Pontos inicial e final (0…1, origem no canto superior esquerdo) do degradê linear para o ângulo atual.
    public var linearPoints: (start: (x: Double, y: Double), end: (x: Double, y: Double)) {
        let radians = angle * .pi / 180
        let dx = cos(radians) / 2, dy = -sin(radians) / 2
        return ((0.5 - dx, 0.5 - dy), (0.5 + dx, 0.5 + dy))
    }

    private enum CodingKeys: String, CodingKey { case style, colors, angle }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        style = (try? c.decodeIfPresent(CustomBackgroundStyle.self, forKey: .style)) ?? .linear
        colors = (try? c.decodeIfPresent([String].self, forKey: .colors)) ?? ["#1C2541", "#5B2A86"]
        angle = (try? c.decodeIfPresent(Double.self, forKey: .angle)) ?? 135
        normalize()
    }
}
public enum LauncherDockMenuMode: String, Codable, Sendable, CaseIterable { case disabled, all, recent }
public enum LauncherIconAppearance: String, Codable, Sendable, CaseIterable { case system, dark, light }
/// Logo do app. Só existe a logo LP (variante clara e escura); estilos antigos gravados
/// ("classic", "colorful", "purple") viram `.lp` ao carregar.
public enum LauncherLogoStyle: String, Codable, Sendable, CaseIterable {
    case lp
    public init(from decoder: Decoder) throws {
        _ = try? decoder.singleValueContainer().decode(String.self)
        self = .lp
    }
    public func resourceName(dark: Bool) -> String { dark ? "LogoLPDark" : "LogoLPLight" }
}
public enum LauncherRememberPosition: String, Codable, Sendable, CaseIterable { case alwaysFirst, resume, timeout }

/// Preferências persistentes do LaunchPad. Chaves novas preservam o padrão ao carregar arquivos antigos.
public struct LauncherSettings: Codable, Equatable, Sendable {
    public var hotKey: HotKeySpec = .optionSpace
    public var gridColumns: Int = GridSpec.standard.columns
    public var gridRows: Int = GridSpec.standard.rows
    public var closeOnEmptyClick: Bool = true
    public var hideAppNames: Bool = false
    public var hideFolderNames: Bool = false
    public var showMenuBarIcon: Bool = true
    public var showDockIcon: Bool = false
    public var dockPresenceVersion: Int = 1
    public var blurWallpaper: Bool = true
    public var showHiddenAppsInSearch: Bool = false
    public var displayMode: LauncherDisplayMode = .fullscreen
    public var navigationMode: LauncherNavigationMode = .paged
    public var screenChoice: LauncherScreenChoice = .cursor
    public var rememberPosition: LauncherRememberPosition = .alwaysFirst
    public var rememberTimeoutSeconds: Int = 15
    public var sortMode: LauncherSortMode = .manual
    public var sortAscending: Bool = true
    public var sortFolders: Bool = false
    public var backgroundMode: LauncherBackgroundMode = .wallpaper
    public var customBackground = CustomBackground()
    /// Cópia da imagem escolhida, guardada na pasta de dados do app (o original pode ser apagado ou movido).
    public var customImagePath: String?
    public var blurCustomImage: Bool = true
    /// Véu escuro sobre o fundo (0…0,7). `nil` = padrão do modo escolhido (`defaultDim`).
    public var backgroundDim: Double?
    public var hideDockWhileVisible: Bool = false
    public var dockMenuMode: LauncherDockMenuMode = .disabled
    public var startAtLogin: Bool = false
    public var logoStyle: LauncherLogoStyle = .lp
    public var iconAppearance: LauncherIconAppearance = .system
    public var menuIconSymbol: String = "square.grid.3x3.fill"
    public var additionalAppSources: [String] = []
    /// Ordenações automáticas (uso/data) são reaplicadas a cada abertura do launcher.
    public var sortOnOpen: Bool = true
    /// Boas-vindas já vistas. Instalações antigas (arquivo sem a chave) contam como vistas.
    public var onboardingDone: Bool = false

    public init() {}

    public var grid: GridSpec { GridSpec(columns: gridColumns, rows: gridRows) }

    public var backgroundChoice: LauncherBackgroundChoice {
        get {
            switch backgroundMode {
            case .custom: return .custom
            case .image: return .image
            case .wallpaper: return blurWallpaper ? .blurredWallpaper : .wallpaper
            }
        }
        set {
            switch newValue {
            case .blurredWallpaper: backgroundMode = .wallpaper; blurWallpaper = true
            case .wallpaper: backgroundMode = .wallpaper; blurWallpaper = false
            case .custom: backgroundMode = .custom
            case .image: backgroundMode = .image
            }
        }
    }

    /// Escurecimento padrão de cada fundo: o desfocado ganha um véu para os nomes ficarem legíveis;
    /// o papel de parede original e o personalizado aparecem como são.
    public static func defaultDim(for choice: LauncherBackgroundChoice) -> Double {
        choice == .blurredWallpaper ? 0.26 : 0
    }

    public var effectiveBackgroundDim: Double {
        let fallback = backgroundChoice == .image ? (blurCustomImage ? 0.26 : 0) : Self.defaultDim(for: backgroundChoice)
        return min(0.7, max(0, backgroundDim ?? fallback))
    }

    /// Fundo feito a partir de uma imagem (papel de parede do Mac ou imagem escolhida) e se é desfocado.
    public var usesImageBackground: Bool { backgroundMode == .wallpaper || backgroundMode == .image }
    public var backgroundImageBlurred: Bool { backgroundMode == .image ? blurCustomImage : blurWallpaper }

    public static let defaultsKey = "settings.v1"

    public static func load(from defaults: UserDefaults = .standard) -> LauncherSettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let s = try? JSONDecoder().decode(LauncherSettings.self, from: data) else { return LauncherSettings() }
        return s
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }

    private enum CodingKeys: String, CodingKey {
        case dockPresenceVersion
        case hotKey, gridColumns, gridRows, closeOnEmptyClick, hideAppNames, hideFolderNames, showMenuBarIcon, showDockIcon, blurWallpaper
        case showHiddenAppsInSearch, displayMode, navigationMode, screenChoice, rememberPosition, rememberTimeoutSeconds
        case sortMode, sortAscending, sortFolders, backgroundMode, customBackground, backgroundDim, customImagePath, blurCustomImage, hideDockWhileVisible, dockMenuMode
        case startAtLogin, logoStyle, iconAppearance, menuIconSymbol, additionalAppSources, sortOnOpen, onboardingDone
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hotKey = try c.decodeIfPresent(HotKeySpec.self, forKey: .hotKey) ?? hotKey
        gridColumns = min(12, max(4, try c.decodeIfPresent(Int.self, forKey: .gridColumns) ?? gridColumns))
        gridRows = min(8, max(3, try c.decodeIfPresent(Int.self, forKey: .gridRows) ?? gridRows))
        closeOnEmptyClick = try c.decodeIfPresent(Bool.self, forKey: .closeOnEmptyClick) ?? closeOnEmptyClick
        hideAppNames = try c.decodeIfPresent(Bool.self, forKey: .hideAppNames) ?? hideAppNames
        hideFolderNames = try c.decodeIfPresent(Bool.self, forKey: .hideFolderNames) ?? hideFolderNames
        showMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? showMenuBarIcon
        // Migra instalações antigas para o modo utilitário sem indicador de execução.
        if c.contains(.dockPresenceVersion) {
            showDockIcon = try c.decodeIfPresent(Bool.self, forKey: .showDockIcon) ?? showDockIcon
        }
        blurWallpaper = try c.decodeIfPresent(Bool.self, forKey: .blurWallpaper) ?? blurWallpaper
        showHiddenAppsInSearch = try c.decodeIfPresent(Bool.self, forKey: .showHiddenAppsInSearch) ?? showHiddenAppsInSearch
        displayMode = try c.decodeIfPresent(LauncherDisplayMode.self, forKey: .displayMode) ?? displayMode
        navigationMode = try c.decodeIfPresent(LauncherNavigationMode.self, forKey: .navigationMode) ?? navigationMode
        screenChoice = try c.decodeIfPresent(LauncherScreenChoice.self, forKey: .screenChoice) ?? screenChoice
        rememberPosition = try c.decodeIfPresent(LauncherRememberPosition.self, forKey: .rememberPosition) ?? rememberPosition
        rememberTimeoutSeconds = max(5, try c.decodeIfPresent(Int.self, forKey: .rememberTimeoutSeconds) ?? rememberTimeoutSeconds)
        sortMode = try c.decodeIfPresent(LauncherSortMode.self, forKey: .sortMode) ?? sortMode
        sortAscending = try c.decodeIfPresent(Bool.self, forKey: .sortAscending) ?? sortAscending
        sortFolders = try c.decodeIfPresent(Bool.self, forKey: .sortFolders) ?? sortFolders
        backgroundMode = try c.decodeIfPresent(LauncherBackgroundMode.self, forKey: .backgroundMode) ?? backgroundMode
        customBackground = (try? c.decodeIfPresent(CustomBackground.self, forKey: .customBackground)) ?? customBackground
        customImagePath = (try? c.decodeIfPresent(String.self, forKey: .customImagePath)).flatMap { $0 }
        blurCustomImage = (try? c.decodeIfPresent(Bool.self, forKey: .blurCustomImage)).flatMap { $0 } ?? blurCustomImage
        backgroundDim = (try? c.decodeIfPresent(Double.self, forKey: .backgroundDim)).flatMap { $0 }.map { min(0.7, max(0, $0)) }
        hideDockWhileVisible = try c.decodeIfPresent(Bool.self, forKey: .hideDockWhileVisible) ?? hideDockWhileVisible
        dockMenuMode = try c.decodeIfPresent(LauncherDockMenuMode.self, forKey: .dockMenuMode) ?? dockMenuMode
        startAtLogin = try c.decodeIfPresent(Bool.self, forKey: .startAtLogin) ?? startAtLogin
        logoStyle = try c.decodeIfPresent(LauncherLogoStyle.self, forKey: .logoStyle) ?? logoStyle
        iconAppearance = try c.decodeIfPresent(LauncherIconAppearance.self, forKey: .iconAppearance) ?? iconAppearance
        menuIconSymbol = try c.decodeIfPresent(String.self, forKey: .menuIconSymbol) ?? menuIconSymbol
        additionalAppSources = try c.decodeIfPresent([String].self, forKey: .additionalAppSources) ?? additionalAppSources
        sortOnOpen = try c.decodeIfPresent(Bool.self, forKey: .sortOnOpen) ?? sortOnOpen
        onboardingDone = try c.decodeIfPresent(Bool.self, forKey: .onboardingDone) ?? true
    }
}
