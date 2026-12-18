import AppKit
import LaunchPadCore

/// Menus de contexto para apps, pastas, seleção e preferências de layout.
@MainActor
struct ContextMenus {
    let model: LauncherModel
    let actions: AppActions

    func menu(for hit: Hit) -> NSMenu? {
        switch hit {
        case .item(.app(let id), _, _), .folderApp(let id, _, _): return appMenu(id)
        case .item(.folder(let fid), _, _): return folderMenu(fid)
        case .folderTitle: return model.openFolder.map { folderMenu($0.id) }
        case .background, .folderPanel, .dot: return backgroundMenu()
        }
    }

    // MARK: App

    private func appMenu(_ id: UUID) -> NSMenu? {
        guard let app = model.layout.apps[id] else { return nil }
        if model.selectedApps.count > 1, model.selectedApps.contains(id) { return selectionMenu() }
        let url = URL(fileURLWithPath: app.path)
        let exists = FileManager.default.fileExists(atPath: app.path)
        let menu = NSMenu()
        if !exists || app.isMissing {
            menu.add("Este app não foi encontrado no disco", nil)
            menu.add("Remover do LaunchPad") { model.removeMissingApp(id) }
            menu.addItem(.separator())
        }
        menu.add("Abrir", enabled: exists) { model.launch(id) }
        menu.add("Mostrar no Finder", enabled: exists) {
            actions.hideLauncher()
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        menu.add("Obter Informações", enabled: exists) {
            actions.hideLauncher()
            Self.showInfo(path: app.path)
        }
        menu.addItem(.separator())

        let currentFolder = model.layout.folderID(containing: id)
        let others = model.layout.folders.values.filter { $0.id != currentFolder }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let moveItem = NSMenuItem(title: "Mover para", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        if others.isEmpty { sub.add("Nenhuma pasta ainda", nil) }
        for f in others { sub.add(f.name) { model.moveApp(id, toFolder: f.id) } }
        moveItem.submenu = sub
        menu.addItem(moveItem)
        if currentFolder != nil { menu.add("Tirar da pasta") { model.removeFromFolder(id) } }

        menu.add("Renomear") { model.beginRename(.app(id)) }
        menu.add("Ocultar") { model.setHidden(true, appID: id) }

        let running = app.bundleID.map { NSRunningApplication.runningApplications(withBundleIdentifier: $0) } ?? []
        if !running.isEmpty {
            menu.addItem(.separator())
            menu.add("Encerrar \(app.displayName)") { running.forEach { $0.terminate() } }
        }
        if exists, !app.path.hasPrefix("/System/") {
            menu.addItem(.separator())
            menu.add("Mover para o Lixo…") { actions.moveToTrash(app) }
        }
        return menu
    }

    private func selectionMenu() -> NSMenu {
        let menu = NSMenu()
        let count = model.selectedApps.count
        menu.add("Juntar \(count) apps em nova pasta") { model.groupSelectedApps() }
        let folders = model.layout.folders.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if !folders.isEmpty {
            let parent = NSMenuItem(title: "Mover seleção para", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for folder in folders { sub.add(folder.name) { model.moveSelectedApps(toFolder: folder.id) } }
            parent.submenu = sub
            menu.addItem(parent)
        }
        menu.add("Ocultar \(count) apps") { model.hideSelectedApps() }
        menu.add("Limpar seleção") { model.clearSelection() }
        return menu
    }

    /// Obter Informações abre a janela de informações do Finder (precisa da permissão de Automação).
    static func showInfo(path: String) {
        let escaped = path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = NSAppleScript(source: """
            tell application "Finder"
                activate
                open information window of (POSIX file "\(escaped)" as alias)
            end tell
            """)
        var error: NSDictionary?
        script?.executeAndReturnError(&error)
        if let error {
            let alert = NSAlert()
            alert.messageText = "Não foi possível abrir as informações"
            alert.informativeText = "O LaunchPad precisa de permissão para controlar o Finder (Ajustes do Sistema › Privacidade e Segurança › Automação). Detalhe: \(error[NSAppleScript.errorMessage] as? String ?? "erro desconhecido")."
            alert.runModal()
        }
    }

    // MARK: Pasta

    private func folderMenu(_ fid: UUID) -> NSMenu {
        let menu = NSMenu()
        let open = {
            if model.openFolder?.id != fid, let pos = model.locate(.folder(fid)) {
                model.showFolder(fid, origin: model.iconCenter(page: pos.page, slot: pos.slot))
            }
        }
        if model.openFolder?.id != fid { menu.add("Abrir") { open() } }
        menu.add("Renomear") { open(); model.beginRename(.folder(fid)) }
        menu.add("Ordenar apps por nome") { model.sortFolderByName(fid) }
        menu.addItem(.separator())
        menu.add("Desagrupar") { model.dissolve(folder: fid) }
        return menu
    }

    // MARK: Área vazia

    private func backgroundMenu() -> NSMenu {
        let menu = NSMenu()
        menu.add("Ajustes…", key: ",", modifiers: .command) { actions.hideLauncher(); actions.openSettings() }
        menu.add(model.editMode ? "Concluir organização" : "Organizar ícones") { model.setEditMode(!model.editMode) }
        let sort = NSMenuItem(title: "Ordenar por", action: nil, keyEquivalent: "")
        let sortMenu = NSMenu()
        let sortOptions: [(String, LauncherSortMode)] = [("Personalizada", .manual), ("Nome", .name), ("Data de adição", .dateAdded), ("Última abertura", .lastUsed), ("Frequência de uso", .frequency), ("Categoria", .category)]
        for (title, mode) in sortOptions {
            sortMenu.add(title, checked: model.settings.sortMode == mode) { actions.setSortMode(mode) }
        }
        sort.submenu = sortMenu
        menu.addItem(sort)
        let navigation = NSMenuItem(title: "Navegação", action: nil, keyEquivalent: "")
        let navigationMenu = NSMenu()
        navigationMenu.add("Paginada", checked: model.settings.navigationMode == .paged) { actions.setNavigationMode(.paged) }
        navigationMenu.add("Rolagem vertical", checked: model.settings.navigationMode == .vertical) { actions.setNavigationMode(.vertical) }
        navigation.submenu = navigationMenu
        menu.addItem(navigation)
        let mode = NSMenuItem(title: "Modo", action: nil, keyEquivalent: "")
        let modeMenu = NSMenu()
        modeMenu.add("Tela cheia", checked: model.settings.displayMode == .fullscreen) { actions.setDisplayMode(.fullscreen) }
        modeMenu.add("Janela", checked: model.settings.displayMode == .window) { actions.setDisplayMode(.window) }
        mode.submenu = modeMenu
        menu.addItem(mode)
        if model.settings.sortMode != .manual {
            sortMenu.addItem(.separator())
            sortMenu.add("Atualizar a ordem agora") { model.applySorting() }
        }
        menu.add("Selecionar todos os apps") { model.selectAllVisible() }
        if !model.selectedApps.isEmpty { menu.add("Limpar seleção") { model.clearSelection() } }
        if actions.canUndo() { menu.add("Desfazer última alteração", key: "z", modifiers: .command) { actions.undo() } }
        menu.addItem(.separator())
        let organize = NSMenuItem(title: "Organização", action: nil, keyEquivalent: "")
        let organizeMenu = NSMenu()
        organizeMenu.add("Reorganizar layout…") { actions.reorganizeLayout() }
        organizeMenu.add("Criar pasta Tools") { actions.groupSystemUtilities() }
        organizeMenu.addItem(.separator())
        organizeMenu.add("Exportar backup…") { actions.exportBackup() }
        organizeMenu.add("Importar backup…") { actions.importBackup() }
        organizeMenu.addItem(.separator())
        organizeMenu.add("Restaurar layout padrão…") { actions.restoreDefaultLayout() }
        organize.submenu = organizeMenu
        menu.addItem(organize)
        menu.addItem(.separator())
        menu.add("Sair do LaunchPad", key: "q", modifiers: .command) { actions.hideLauncher(); actions.quit() }
        return menu
    }

    /// Menu do botão ao lado da busca.
    func buttonMenu() -> NSMenu { backgroundMenu() }
}
