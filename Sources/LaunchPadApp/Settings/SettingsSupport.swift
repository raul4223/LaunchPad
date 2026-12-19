import AppKit
import LaunchPadCore

/// View com y para baixo: usada como documento das páginas roláveis, para o conteúdo começar no topo.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Botão que executa um bloco (linhas de listas montadas em código).
@MainActor
final class ClosureButton: NSButton {
    private var handler: () -> Void = {}

    convenience init(title: String, handler: @escaping () -> Void) {
        self.init(frame: .zero)
        self.title = title
        bezelStyle = .rounded
        self.handler = handler
        target = self
        action = #selector(run)
    }

    @objc private func run() { handler() }
}

/// Miniatura da grade (colunas × linhas) mostrada antes de aplicar a mudança.
final class GridPreviewView: NSView {
    var columns = 7 { didSet { needsDisplay = true } }
    var rows = 5 { didSet { needsDisplay = true } }

    override var intrinsicContentSize: NSSize { NSSize(width: 168, height: 104) }

    override func draw(_ dirtyRect: NSRect) {
        let frame = bounds.insetBy(dx: 1, dy: 1)
        let plate = NSBezierPath(roundedRect: frame, xRadius: 10, yRadius: 10)
        NSColor.controlAccentColor.withAlphaComponent(0.10).setFill()
        plate.fill()
        NSColor.separatorColor.setStroke()
        plate.lineWidth = 0.5
        plate.stroke()
        let inner = frame.insetBy(dx: 12, dy: 12)
        let gap: CGFloat = 4
        let w = (inner.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let h = (inner.height - gap * CGFloat(rows - 1)) / CGFloat(rows)
        let side = max(2, min(w, h))
        let totalW = side * CGFloat(columns) + gap * CGFloat(columns - 1)
        let totalH = side * CGFloat(rows) + gap * CGFloat(rows - 1)
        let origin = CGPoint(x: inner.midX - totalW / 2, y: inner.midY - totalH / 2)
        NSColor.controlAccentColor.withAlphaComponent(0.55).setFill()
        for r in 0..<rows {
            for c in 0..<columns {
                let rect = NSRect(x: origin.x + CGFloat(c) * (side + gap), y: origin.y + CGFloat(r) * (side + gap), width: side, height: side)
                NSBezierPath(roundedRect: rect, xRadius: side * 0.24, yRadius: side * 0.24).fill()
            }
        }
    }
}

/// Item da barra lateral dos Ajustes.
struct SettingsSection {
    let title: String
    let symbol: String
    let subtitle: String
}

/// Linha da barra lateral: ícone em caixa de largura fixa (os textos ficam alinhados) e título.
final class SidebarCell: NSTableCellView {
    let icon = NSImageView()
    let title = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        icon.translatesAutoresizingMaskIntoConstraints = false
        title.translatesAutoresizingMaskIntoConstraints = false
        icon.symbolConfiguration = .init(pointSize: 14, weight: .medium)
        icon.imageScaling = .scaleNone
        title.font = .systemFont(ofSize: 13)
        title.lineBreakMode = .byTruncatingTail
        addSubview(icon)
        addSubview(title)
        imageView = icon
        textField = title
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 22),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            title.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) não usado") }
}

/// Prévia do fundo personalizado (cor sólida ou degradê) nos Ajustes, com a mesma geometria do launcher.
final class BackgroundPreviewView: NSView {
    var background = CustomBackground() { didSet { if background != oldValue { needsDisplay = true } } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let frame = bounds.insetBy(dx: 1, dy: 1)
        let plate = NSBezierPath(roundedRect: frame, xRadius: 10, yRadius: 10)
        NSGraphicsContext.saveGraphicsState()
        plate.addClip()
        let colors = background.rgbColors.map { NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 1) }
        switch background.style {
        case .solid:
            colors[0].setFill()
            frame.fill()
        case .linear:
            let p = background.linearPoints
            let gradient = NSGradient(colors: colors)
            let start = NSPoint(x: frame.minX + p.start.x * frame.width, y: frame.minY + p.start.y * frame.height)
            let end = NSPoint(x: frame.minX + p.end.x * frame.width, y: frame.minY + p.end.y * frame.height)
            gradient?.draw(from: start, to: end, options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
        case .radial:
            let gradient = NSGradient(colors: colors)
            gradient?.draw(fromCenter: NSPoint(x: frame.midX, y: frame.midY), radius: 0,
                           toCenter: NSPoint(x: frame.midX, y: frame.midY), radius: max(frame.width, frame.height) * 0.72,
                           options: [.drawsAfterEndingLocation])
        }
        NSGraphicsContext.restoreGraphicsState()
        NSColor.separatorColor.setStroke()
        plate.lineWidth = 0.5
        plate.stroke()
    }
}


/// Cartão das seções dos Ajustes. As cores ficam em `updateLayer`, que roda com a aparência efetiva:
/// com `.cgColor` fixo na criação, o cartão ficava branco no modo escuro (texto branco sobre branco).
final class SettingsCardView: NSStackView {
    override var wantsUpdateLayer: Bool { true }

    convenience init(views: [NSView]) {
        self.init(frame: .zero)
        for view in views { addArrangedSubview(view) }
        wantsLayer = true
    }

    override func updateLayer() {
        super.updateLayer()
        guard let layer else { return }
        layer.cornerRadius = 10
        layer.borderWidth = 0.5
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.borderColor = NSColor.separatorColor.cgColor
            layer.backgroundColor = NSColor.controlBackgroundColor.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
