import AppKit
import LaunchPadCore

/// Ícone na barra de menus (A2): clique esquerdo alterna o launcher; direito (ou ⌃clique) abre o menu.
@MainActor
final class StatusItemController: NSObject {
    private var item: NSStatusItem?
    private unowned let app: AppController

    init(app: AppController) {
        self.app = app
        super.init()
    }

    var isInstalled: Bool { item != nil }

    func install() {
        guard app.settings.showMenuBarIcon, app.settings.menuIconSymbol != "hidden" else { remove(); return }
        let it: NSStatusItem
        if let item { it = item }
        else { it = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength); item = it }
        if let button = it.button {
            let image = NSImage(systemSymbolName: app.settings.menuIconSymbol, accessibilityDescription: "LaunchPad")
            image?.isTemplate = true           // acompanha o claro/escuro da barra de menus
            button.image = image
            button.toolTip = "LaunchPad"
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    func refreshAppearance() { install() }

    func remove() {
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    var diagnostic: [String] {
        guard let item, let button = item.button else { return ["statusItem=nil"] }
        return ["statusItem.isVisible=\(item.isVisible)", "button.hasImage=\(button.image != nil)",
                "button.window.frame=\(NSStringFromRect(button.window?.frame ?? .zero))"]
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { app.windowController.toggle(); return }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            item?.menu = makeMenu()
            sender.performClick(nil)
            item?.menu = nil
        } else {
            app.windowController.toggle()
        }
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.add("Abrir LaunchPad") { [app] in app.windowController.show() }
        if let failure = app.hotKeyFailure {
            menu.add("Atalho \(app.activeHotKey.displayString) indisponível (\(failure.message))", nil)
            menu.add("Escolher outro atalho…") { [app] in app.openSettings(section: "Geral") }
        } else {
            menu.add("Atalho: \(app.activeHotKey.displayString)", nil)
        }
        menu.addItem(.separator())
        menu.add("Ajustes…", key: ",", modifiers: .command) { [app] in app.openSettings() }
        menu.add("Buscar atualizações…") { [app] in app.updater.checkForUpdates() }
        menu.add("Desfazer última alteração grande", enabled: app.store.canUndo) { [app] in app.undoLast() }
        menu.add("Mostrar ícone no Dock", checked: app.settings.showDockIcon) { [app] in app.setShowDockIcon(!app.settings.showDockIcon) }
        let organize = NSMenuItem(title: "Organização", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.add("Exportar backup…") { [app] in app.exportBackup() }
        sub.add("Importar backup…") { [app] in app.importBackup() }
        sub.addItem(.separator())
        sub.add("Importar layout do Launchpad do sistema…") { [app] in app.importSystemLaunchpad() }
        organize.submenu = sub
        menu.addItem(organize)
        menu.addItem(.separator())
        menu.add("Sair do LaunchPad", key: "q", modifiers: .command) { [app] in app.confirmQuit() }
        return menu
    }
}
