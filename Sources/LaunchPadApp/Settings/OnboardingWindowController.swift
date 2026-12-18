import AppKit
import LaunchPadCore

/// Boas-vindas da primeira abertura: atalho, origem do layout e presença no Dock.
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    private unowned let app: AppController
    private let importChoice = NSButton(radioButtonWithTitle: "Copiar a organização do Launchpad do sistema", target: nil, action: nil)
    private let alphabeticalChoice = NSButton(radioButtonWithTitle: "Começar em ordem alfabética", target: nil, action: nil)
    private let dockBox = NSButton(checkboxWithTitle: "Mostrar como app em execução no Dock (com bolinha)", target: nil, action: nil)
    private let shortcutText = NSTextField(wrappingLabelWithString: "")
    var onFinish: (() -> Void)?

    init(app: AppController) {
        self.app = app
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 420), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = "Bem-vindo ao LaunchPad"
        window.isReleasedWhenClosed = false
        window.delegate = self
        build()
    }

    private func heading(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: 13, weight: .semibold)
        return field
    }

    private func build() {
        let icon = NSImageView(image: app.iconImage(for: app.settings.logoStyle) ?? NSApp.applicationIconImage)
        icon.widthAnchor.constraint(equalToConstant: 64).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 64).isActive = true
        let title = NSTextField(labelWithString: "Bem-vindo ao LaunchPad")
        title.font = .systemFont(ofSize: 22, weight: .bold)
        let intro = NSTextField(wrappingLabelWithString: "Três escolhas rápidas. Tudo pode ser mudado depois em Ajustes.")
        intro.textColor = .secondaryLabelColor

        shortcutText.preferredMaxLayoutWidth = 440
        let change = NSButton(title: "Escolher outro atalho…", target: self, action: #selector(changeShortcut))
        change.bezelStyle = .rounded

        importChoice.target = self; importChoice.action = #selector(choiceChanged)
        alphabeticalChoice.target = self; alphabeticalChoice.action = #selector(choiceChanged)
        importChoice.state = .on
        dockBox.state = app.settings.showDockIcon ? .on : .off

        let start = NSButton(title: "Começar", target: self, action: #selector(finish))
        start.bezelStyle = .rounded
        start.keyEquivalent = "\r"

        let stack = NSStackView(views: [
            icon, title, intro,
            heading("1. Atalho"), shortcutText, change,
            heading("2. Organização inicial"), importChoice, alphabeticalChoice,
            heading("3. Dock"), dockBox,
            start,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.setCustomSpacing(16, after: intro)
        stack.setCustomSpacing(16, after: change)
        stack.setCustomSpacing(16, after: alphabeticalChoice)
        stack.setCustomSpacing(20, after: dockBox)
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 32, bottom: 24, right: 32)
        window.contentView = stack
        refresh()
    }

    func refresh() {
        var text = "O LaunchPad abre com \(app.activeHotKey.displayString), pelo ícone na barra de menus ou pelo ícone fixado no Dock."
        if let failure = app.hotKeyFailure { text = "O atalho \(app.activeHotKey.displayString) não pôde ser registrado (\(failure.message)). Escolha outro." }
        else if let conflict = app.hotKeyConflictNotice { text += " " + conflict }
        shortcutText.stringValue = text
    }

    func show() {
        refresh()
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func choiceChanged(_ sender: NSButton) {
        importChoice.state = sender === importChoice ? .on : .off
        alphabeticalChoice.state = sender === alphabeticalChoice ? .on : .off
    }

    @objc private func changeShortcut() { app.openSettings(section: "Geral") }

    @objc private func finish() {
        app.settings.onboardingDone = true
        app.saveSettings()
        if (dockBox.state == .on) != app.settings.showDockIcon { app.setShowDockIcon(dockBox.state == .on) }
        let wantsImport = importChoice.state == .on
        window.orderOut(nil)
        if wantsImport { app.importSystemLaunchpad(confirm: false) }
        onFinish?()
    }

    /// Fechar sem "Começar" também conta como visto (não insiste a cada abertura).
    func windowWillClose(_ notification: Notification) {
        if !app.settings.onboardingDone {
            app.settings.onboardingDone = true
            app.saveSettings()
        }
    }
}
