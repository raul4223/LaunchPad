import AppKit
import LaunchPadCore

/// Campo de busca em cápsula de vidro (260 × 36 pt) e botão de menu circular ao lado (spec seção 8).
@MainActor
final class SearchBarView: NSView, NSTextFieldDelegate {
    let field = NSTextField()
    private let capsule: NSView
    private let menuButtonHost: NSView
    private let menuButton = NSButton()
    private let magnifier = NSImageView()

    var onTextChange: ((String) -> Void)?
    /// Recebe o seletor do comando (moveLeft:, insertNewline:…); devolve `true` se tratou.
    var onCommand: ((Selector) -> Bool)?
    var onMenu: (() -> Void)?

    init(reduceTransparency: Bool) {
        if !reduceTransparency, #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = GridMetrics.searchBarSize.height / 2
            capsule = glass
            let host = NSGlassEffectView()
            host.cornerRadius = GridMetrics.searchBarSize.height / 2
            menuButtonHost = host
        } else {
            capsule = Self.solidCapsule(radius: GridMetrics.searchBarSize.height / 2)
            menuButtonHost = Self.solidCapsule(radius: GridMetrics.searchBarSize.height / 2)
        }
        super.init(frame: .zero)
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) não usado") }

    private static func solidCapsule(radius: CGFloat) -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor(white: 1, alpha: 0.16).cgColor
        v.layer?.cornerRadius = radius
        v.layer?.borderWidth = 0.8
        v.layer?.borderColor = NSColor(white: 1, alpha: 0.22).cgColor
        return v
    }

    private func build() {
        let h = GridMetrics.searchBarSize.height
        // conteúdo da cápsula
        let content = NSView(frame: NSRect(x: 0, y: 0, width: GridMetrics.searchBarSize.width, height: h))
        magnifier.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Buscar")
        magnifier.contentTintColor = NSColor(white: 1, alpha: 0.75)
        magnifier.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        magnifier.frame = NSRect(x: 12, y: (h - 16) / 2, width: 16, height: 16)
        content.addSubview(magnifier)

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 14)
        field.textColor = .white
        field.placeholderAttributedString = NSAttributedString(
            string: String(localized: "search.placeholder", defaultValue: "Buscar", bundle: .main),
            attributes: [.foregroundColor: NSColor(white: 1, alpha: 0.6), .font: NSFont.systemFont(ofSize: 14)])
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        field.frame = NSRect(x: 36, y: (h - 18) / 2, width: GridMetrics.searchBarSize.width - 48, height: 18)
        content.addSubview(field)
        install(content, in: capsule, frame: NSRect(x: 0, y: 0, width: GridMetrics.searchBarSize.width, height: h))
        addSubview(capsule)

        // botão de menu
        let b = NSView(frame: NSRect(x: 0, y: 0, width: h, height: h))
        menuButton.isBordered = false
        menuButton.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "Menu")
        menuButton.contentTintColor = NSColor(white: 1, alpha: 0.85)
        menuButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        menuButton.frame = b.bounds
        menuButton.target = self
        menuButton.action = #selector(menuTapped)
        menuButton.toolTip = "Organizar apps e abrir ajustes"
        field.setAccessibilityLabel("Buscar aplicativos")
        b.addSubview(menuButton)
        install(b, in: menuButtonHost, frame: NSRect(x: GridMetrics.searchBarSize.width + 10, y: 0, width: h, height: h))
        addSubview(menuButtonHost)
    }

    private func install(_ content: NSView, in host: NSView, frame: NSRect) {
        host.frame = frame
        if #available(macOS 26.0, *), let glass = host as? NSGlassEffectView {
            glass.contentView = content
        } else {
            content.frame = host.bounds
            host.addSubview(content)
        }
    }

    @objc private func menuTapped() { onMenu?() }

    override func layout() {
        super.layout()
    }

    func focus() { window?.makeFirstResponder(field) }

    func setText(_ text: String) {
        if field.stringValue != text { field.stringValue = text }
    }

    // MARK: NSTextFieldDelegate

    func controlTextDidChange(_ obj: Notification) { onTextChange?(field.stringValue) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        return onCommand?(commandSelector) ?? false
    }

    /// Cliques no espaço entre a cápsula e o botão não devem ser engolidos.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        if capsule.frame.contains(p) || menuButtonHost.frame.contains(p) { return super.hitTest(point) }
        return nil
    }
}
