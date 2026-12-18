import AppKit
import LaunchPadCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var controller: AppController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = AppController()
        installMainMenu()
        controller.start()
        DispatchQueue.main.async { [weak self] in
            self?.controller.showStartupNoticeIfNeeded()
            self?.controller.showOnboardingIfNeeded()
        }
        writeDiagnosticsIfRequested()
        if let seconds = ProcessInfo.processInfo.environment["LAUNCHPAD_STRESS"].flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self else { return }
                StressTest.run(controller: self.controller, seconds: seconds)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) { controller?.shutdown() }

    /// Clique no ícone do Dock alterna o launcher (A1).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller.windowController.toggle()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let mode = controller.settings.dockMenuMode
        guard mode != .disabled else { return nil }
        let visible = controller.store.layout.apps.values.filter { !$0.hidden && !$0.isMissing }
        let apps: [AppItem]
        if mode == .recent {
            apps = Array(visible.sorted { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }.prefix(12))
        } else {
            apps = visible.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        }
        let menu = NSMenu()
        for item in apps { menu.add(item.displayName) { [weak self] in self?.controller.launchFromDock(item.id) } }
        return menu
    }

    /// Menu principal: dá ⌘, e ⌘Q (e os atalhos de edição dos campos de texto) quando o app está ativo.
    private func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.add("Ajustes…", key: ",", modifiers: .command) { [weak self] in self?.controller.openSettings() }
        appMenu.addItem(.separator())
        appMenu.add("Sair do LaunchPad", key: "q", modifiers: .command) { [weak self] in self?.controller.confirmQuit() }
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Editar")
        edit.addItem(withTitle: "Desfazer", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Refazer", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Recortar", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Colar", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Selecionar tudo", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        NSApp.mainMenu = main
    }

    /// Diagnóstico opcional (testes automatizados): com LAUNCHPAD_DIAG_FILE=<arquivo>, grava o estado do app.
    private func writeDiagnosticsIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["LAUNCHPAD_DIAG_FILE"] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let c = self?.controller else { return }
            var lines = c.statusController.diagnostic
            lines += [
                "activationPolicy=\(NSApp.activationPolicy().rawValue)",
                "hotkey=\(c.activeHotKey.displayString)",
                "hotkeyRegistered=\(c.hotKeyFailure == nil)",
                "hotkeyFailure=\(c.hotKeyFailure?.message ?? "-")",
                "apps=\(c.store.layout.apps.count)",
                "pages=\(c.store.layout.pages.count)",
                "dataDir=\(c.dataDirectory.path)",
                "panel.level=\(c.windowController.panel.level.rawValue)",
            ]
            try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
    }
}
