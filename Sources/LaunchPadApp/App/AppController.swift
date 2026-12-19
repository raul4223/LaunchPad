import AppKit
import Carbon
import LaunchPadCore
import ServiceManagement

/// Liga tudo: scanner + FSWatcher + LayoutStore (dados), modelo + janela (interface) e os acionadores (atalho, barra de menus, Dock).
@MainActor
final class AppController {
    var settings: LauncherSettings
    let store: LayoutStore
    let model: LauncherModel
    let actions = AppActions()
    let windowController: LauncherWindowController
    private(set) var statusController: StatusItemController!
    private var settingsController: SettingsWindowController?
    let updater = UpdateController()

    private var scanner: AppScanner
    private let allowsAdditionalSources: Bool
    private var watcher: FSWatcher?
    private var rescanTask: Task<Void, Never>?
    private var appearanceObserver: NSKeyValueObservation?
    private var lastIconResource: String?
    private(set) var iconUpdateNotice: String?
    private var activationObserver: NSObjectProtocol?
    private var needsInitialUtilityFolder = false
    private(set) var hotKeyFailure: HotKeyCenter.Failure?
    private(set) var activeHotKey: HotKeySpec
    /// Mensagem sobre o layout salvo (ilegível, de versão nova ou restaurado do backup), mostrada uma vez ao abrir.
    private(set) var startupNotice: String?
    let dataDirectory: URL
    /// Desliga efeitos externos (abrir apps de verdade, alertas) — usado pela autoverificação.
    var dryRun = false
    var launchedForTest: [String] = []

    init(dataDirectory: URL? = nil, settings: LauncherSettings? = nil, scanner: AppScanner? = nil) {
        let env = ProcessInfo.processInfo.environment
        let dir = dataDirectory
            ?? env["LAUNCHPAD_DATA_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LaunchPad", isDirectory: true)
        self.dataDirectory = dir
        let s = settings ?? LauncherSettings.load()
        self.settings = s
        allowsAdditionalSources = scanner == nil
        if let scanner {
            self.scanner = scanner
        } else {
            let extras = s.additionalAppSources.map { AppSource(url: URL(fileURLWithPath: $0, isDirectory: true)) }
            self.scanner = AppScanner(sources: AppSources.defaults() + extras)
        }
        // atalho de depuração: LAUNCHPAD_HOTKEY="ctrl+opt+l" tem prioridade (não é salvo); o padrão do código continua ⌥Espaço
        activeHotKey = env["LAUNCHPAD_HOTKEY"].flatMap(HotKeySpec.init(parsing:)) ?? s.hotKey
        store = LayoutStore(fileURL: dir.appendingPathComponent("layout.json"), grid: s.grid)
        model = LauncherModel(store: store, settings: s)
        windowController = LauncherWindowController(model: model, actions: actions)
        statusController = StatusItemController(app: self)

        actions.openSettings = { [weak self] in self?.openSettings() }
        actions.quit = { [weak self] in self?.confirmQuit() }
        actions.importSystemLaunchpad = { [weak self] in self?.importSystemLaunchpad() }
        actions.undo = { [weak self] in self?.undoLast() }
        actions.canUndo = { [weak self] in self?.store.canUndo ?? false }
        actions.hideLauncher = { [weak self] in self?.windowController.hide() }
        actions.setSortMode = { [weak self] in self?.setSortMode($0) }
        actions.setNavigationMode = { [weak self] mode in
            guard let self else { return }
            self.settings.navigationMode = mode
            self.model.verticalScrollOffset = 0
            self.saveSettings()
            self.windowController.root.layoutSubtreeIfNeeded()
        }
        actions.setDisplayMode = { [weak self] mode in
            guard let self else { return }
            self.settings.displayMode = mode
            self.saveSettings()
            self.windowController.applyDisplayMode()
        }
        actions.exportBackup = { [weak self] in self?.exportBackup() }
        actions.importBackup = { [weak self] in self?.importBackup() }
        actions.restoreDefaultLayout = { [weak self] in self?.restoreDefaultLayout() }
        actions.reorganizeLayout = { [weak self] in self?.reorganizeLayout() }
        actions.groupSystemUtilities = { [weak self] in self?.groupSystemUtilities() }
        actions.moveToTrash = { [weak self] in self?.moveAppToTrash($0) }
        model.onManualOrganization = { [weak self] in
            guard let self else { return }
            self.settings.sortMode = .manual
            self.saveSettings()
        }
        model.onLaunch = { [weak self] app in self?.launch(app) }
    }

    // MARK: Início

    func start() {
        if let screen = LauncherWindowController.targetScreen(choice: settings.screenChoice) {
            model.updateDesktopWallpaper(for: screen)
        }
        startDataPipeline()
        startInterface()
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let running = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bundleID = running.bundleIdentifier else { return }
            MainActor.assumeIsolated { self?.model.recordActivation(bundleID: bundleID) }
        }
    }

    /// Dados: carrega o layout salvo, faz o primeiro scan e passa a observar as pastas de apps.
    func startDataPipeline() {
        do {
            let loaded = try store.load()
            needsInitialUtilityFolder = !loaded && allowsAdditionalSources
        }
        catch { startupNotice = store.loadNotice ?? error.localizedDescription; needsInitialUtilityFolder = false }
        if startupNotice == nil, store.loadedFromBackup { startupNotice = store.loadNotice }
        model.syncIconPrefetch()
        rescan()
        startWatcher()
    }

    /// Interface: Dock, barra de menus e atalho global.
    func startInterface() {
        NSApp.setActivationPolicy(settings.showDockIcon ? .regular : .accessory)
        statusController.refreshAppearance()
        applyApplicationIcon()
        appearanceObserver = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.settings.iconAppearance == .system else { return }
                self.applyApplicationIcon()
                self.settingsController?.refresh()
            }
        }

        HotKeyCenter.shared.onTrigger = { [weak self] in self?.windowController.toggle() }
        registerHotKey(activeHotKey)
    }

    func shutdown() {
        store.flush()
        watcher?.stop()
        HotKeyCenter.shared.unregister()
        windowController.shutdown()
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
        appearanceObserver = nil
    }

    // MARK: Atalho (A3)

    @discardableResult
    func registerHotKey(_ spec: HotKeySpec) -> HotKeyCenter.Failure? {
        activeHotKey = spec
        hotKeyFailure = HotKeyCenter.shared.register(spec)
        if let f = hotKeyFailure {
            FileHandle.standardError.write(Data("LaunchPad: atalho \(spec.displayString) indisponível (\(f.message)). O resto continua funcionando; escolha outro em Ajustes.\n".utf8))
        }
        return hotKeyFailure
    }

    // MARK: Scan (D12)

    func rescan() {
        let scanner = self.scanner
        Task.detached(priority: .utility) {
            let result = scanner.scan()
            await MainActor.run { [weak self] in self?.applyScan(result) }
        }
    }

    func applyScan(_ scan: [ScannedApp]) {
        let report = model.applyScan(scan)
        if needsInitialUtilityFolder, !scan.isEmpty {
            let utilityIDs = store.layout.apps.values
                .filter { !$0.hidden && ($0.path.hasPrefix("/System/Applications/Utilities/") || $0.path.hasPrefix("/System/Library/CoreServices/Applications/")) }
                .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
                .map(\.id)
            if utilityIDs.count > 1 {
                let name = "Tools"
                store.mutate { _ = $0.groupApps(utilityIDs, name: name, grid: settings.grid) }
                model.syncIconPrefetch()
            }
            needsInitialUtilityFolder = false
        }
        // apps que sumiram esperam a tolerância: confirma com um novo scan logo depois (P1)
        if let report, !report.pendingRemoval.isEmpty { scheduleRescan(after: store.missingGrace + 2) }
    }

    private func scheduleRescan(after seconds: TimeInterval) {
        rescanTask?.cancel()
        rescanTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.rescan()
        }
    }

    private func startWatcher() {
        let paths = scanner.sources.map(\.url.path).filter { FileManager.default.fileExists(atPath: $0) }
        let w = FSWatcher(paths: paths, latency: 1.0) { [weak self] _ in
            Task { @MainActor in self?.rescan() }
        }
        w.start()
        watcher = w
    }

    // MARK: Abrir apps

    private func launch(_ app: AppItem) {
        if dryRun {
            launchedForTest.append(app.displayName)
        } else {
            let url = URL(fileURLWithPath: app.path)
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                if let error { FileHandle.standardError.write(Data("LaunchPad: não abriu \(app.displayName): \(error.localizedDescription)\n".utf8)) }
            }
        }
        // o launcher some com fade rápido ao abrir um app (A8)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
            MainActor.assumeIsolated { self?.windowController.hide() }
        }
    }

    // MARK: Janelas auxiliares

    func openSettings(section: String? = nil) {
        if settingsController == nil { settingsController = SettingsWindowController(app: self) }
        settingsController?.show(section: section)
    }

    /// Versão do bundle (Info.plist); "dev" quando roda fora do .app.
    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        guard let short = info?["CFBundleShortVersionString"] as? String else { return "dev" }
        if let build = info?["CFBundleVersion"] as? String, build != short { return "\(short) (\(build))" }
        return short
    }

    /// Reaplica tudo o que depende dos ajustes depois de trocá-los de uma vez (importar backup).
    func applySettingsSideEffects(previous: LauncherSettings) {
        guard !dryRun else { return }
        if ProcessInfo.processInfo.environment["LAUNCHPAD_HOTKEY"] == nil, settings.hotKey != activeHotKey {
            if registerHotKey(settings.hotKey) != nil { _ = registerHotKey(previous.hotKey) }
        }
        statusController.refreshAppearance()
        NSApp.setActivationPolicy(settings.showDockIcon ? .regular : .accessory)
        lastIconResource = nil
        applyApplicationIcon()
        if settings.startAtLogin != previous.startAtLogin { setLoginItem(settings.startAtLogin) }
        if settings.additionalAppSources != previous.additionalAppSources, allowsAdditionalSources {
            scanner.sources = AppSources.defaults() + settings.additionalAppSources.map { AppSource(url: URL(fileURLWithPath: $0, isDirectory: true)) }
            watcher?.stop()
            startWatcher()
            rescan()
        }
        windowController.root.updateAppearance()
        windowController.applyDisplayMode()
        windowController.refreshPresentationOptions()
        windowController.root.layoutSubtreeIfNeeded()
        model.setGeometry(size: windowController.root.bounds.size, insets: windowController.root.insets)
        settingsController?.refresh()
    }

    // MARK: Início da sessão

    /// Aviso quando o macOS pede aprovação do item de início; `nil` se está tudo certo.
    private(set) var loginItemNotice: String?

    /// O estado real vem do macOS (o usuário pode mudar em Ajustes do Sistema › Itens de Início).
    func syncLoginItemState() {
        guard !dryRun else { return }
        let status = SMAppService.mainApp.status
        let enabled = status == .enabled || status == .requiresApproval
        loginItemNotice = status == .requiresApproval
            ? "Falta aprovar em Ajustes do Sistema › Geral › Itens de Início."
            : nil
        if settings.startAtLogin != enabled {
            settings.startAtLogin = enabled
            saveSettings()
        }
    }

    func setLoginItem(_ enabled: Bool) {
        guard !dryRun else { return }
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Não foi possível alterar o início da sessão"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
        syncLoginItemState()
    }

    // MARK: Conflitos e permissões

    /// Avisa quando ⌥Espaço convive com o LaunchOS aberto: o registro "dá certo", mas só um dos dois recebe o toque.
    var hotKeyConflictNotice: String? {
        guard activeHotKey == .optionSpace else { return nil }
        let launchOSOpen = NSWorkspace.shared.runningApplications.contains {
            ($0.localizedName ?? "").localizedCaseInsensitiveContains("LaunchOS") || ($0.bundleIdentifier ?? "").localizedCaseInsensitiveContains("launchos")
        }
        return launchOSOpen ? "O LaunchOS está aberto e também usa ⌥Espaço: só um dos dois vai responder. Grave outro atalho ou feche o LaunchOS." : nil
    }

    /// Permissão de Automação para o Finder, sem disparar o pedido do sistema.
    func finderAutomationState() -> (text: String, granted: Bool) {
        guard !dryRun else { return ("Não verificado", true) }
        var target = AEAddressDesc()
        let bundleID = "com.apple.finder"
        let created = bundleID.withCString { AECreateDesc(DescType(typeApplicationBundleID), $0, strlen($0), &target) }
        guard created == noErr else { return ("Não verificado", true) }
        defer { AEDisposeDesc(&target) }
        let status = AEDeterminePermissionToAutomateTarget(&target, AEEventClass(typeWildCard), AEEventID(typeWildCard), false)
        switch Int(status) {
        case Int(noErr): return ("Permitido", true)
        case -1743: return ("Negado", false)
        case -1744: return ("Ainda não pedido", true)
        case -600: return ("Finder fechado", true)
        default: return ("Desconhecido (\(status))", true)
        }
    }

    // MARK: Desinstalar

    /// Move o app para o Lixo, depois de confirmar. Apps do sistema não podem ser removidos.
    func moveAppToTrash(_ item: AppItem) {
        guard !dryRun else { return }
        windowController.hide(animated: false)
        let url = URL(fileURLWithPath: item.path)
        guard !item.path.hasPrefix("/System/"), FileManager.default.isDeletableFile(atPath: item.path) else {
            showError("Não dá para mover \(item.displayName) para o Lixo", "Apps do sistema ou protegidos não podem ser removidos pelo LaunchPad.")
            return
        }
        let alert = NSAlert()
        alert.messageText = "Mover \(item.displayName) para o Lixo?"
        alert.informativeText = "O app sai do LaunchPad e vai para o Lixo; dá para recuperá-lo de lá enquanto o Lixo não for esvaziado. Dados e preferências do app ficam como estão."
        alert.alertStyle = .warning
        alert.icon = NSWorkspace.shared.icon(forFile: item.path)
        alert.addButton(withTitle: "Mover para o Lixo")
        alert.addButton(withTitle: "Cancelar")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        NSWorkspace.shared.recycle([url]) { [weak self] _, error in
            MainActor.assumeIsolated {
                if let error { self?.showError("Não foi possível mover para o Lixo", error.localizedDescription) }
                else { self?.rescan() }
            }
        }
    }

    func setShowDockIcon(_ on: Bool) {
        settings.showDockIcon = on
        saveSettings()
        NSApp.setActivationPolicy(on ? .regular : .accessory)
    }

    var usesDarkIcon: Bool {
        settings.iconAppearance == .dark || (settings.iconAppearance == .system && NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    }

    func iconImage(for style: LauncherLogoStyle) -> NSImage? {
        let name = style.resourceName(dark: usesDarkIcon)
        return Bundle.main.url(forResource: name, withExtension: "png").flatMap { NSImage(contentsOf: $0) }
    }

    func applyApplicationIcon() {
        let name = settings.logoStyle.resourceName(dark: usesDarkIcon)
        guard lastIconResource != name, let image = iconImage(for: settings.logoStyle) else { return }
        NSApp.applicationIconImage = image
        NSApp.dockTile.display()
        lastIconResource = name
        if !dryRun {
            // The Dock host has its own preferences cache. Flush before notifying it.
            UserDefaults.standard.synchronize()
            DistributedNotificationCenter.default().postNotificationName(
                NSNotification.Name("dev.raul.launchpad.iconChanged"), object: nil,
                userInfo: nil, deliverImmediately: true)
        }
    }


    func launchFromDock(_ appID: UUID) { model.launch(appID) }

    func saveSettings() {
        if !dryRun { settings.save() }
        model.settings = settings
    }

    /// Usa uma foto ou vídeo do usuário como fundo: guarda uma cópia (quadro estático) na pasta de dados.
    func setBackgroundImage(from url: URL, completion: @escaping @MainActor (Bool) -> Void) {
        let destination = dataDirectory.appendingPathComponent("fundo-personalizado.jpg")
        let maxPixel = Int(NSScreen.screens.map { max($0.frame.width, $0.frame.height) * $0.backingScaleFactor }.max() ?? 3024)
        Task { [weak self] in
            let ok = await Task.detached(priority: .userInitiated) {
                await WallpaperRenderer.importStill(from: url, to: destination, maxPixel: maxPixel)
            }.value
            guard let self else { return }
            if ok {
                self.settings.customImagePath = destination.path
                self.settings.backgroundMode = .image
                self.saveSettings()
                self.windowController.root.updateAppearance()
            }
            completion(ok)
        }
    }

    func addAppSource(_ url: URL) {
        let path = url.standardizedFileURL.path
        guard FileManager.default.fileExists(atPath: path), !settings.additionalAppSources.contains(path) else { return }
        settings.additionalAppSources.append(path)
        saveSettings()
        guard allowsAdditionalSources else { return } // injected test scanners stay isolated
        scanner.sources.append(AppSource(url: URL(fileURLWithPath: path, isDirectory: true)))
        watcher?.stop()
        startWatcher()
        rescan()
    }

    func removeAppSource(_ path: String) {
        settings.additionalAppSources.removeAll { $0 == path }
        saveSettings()
        guard allowsAdditionalSources else { return }
        scanner.sources.removeAll { $0.url.standardizedFileURL.path == path }
        watcher?.stop()
        startWatcher()
        rescan()
    }

    func setSortMode(_ mode: LauncherSortMode) {
        settings.sortMode = mode
        settings.sortAscending = mode.defaultAscending
        saveSettings()
        model.applySorting()
        model.goToPage(0, animated: false)
    }

    func configureGrid(columns: Int, rows: Int) {
        settings.gridColumns = min(12, max(4, columns))
        settings.gridRows = min(8, max(3, rows))
        store.grid = settings.grid
        store.mutateDestructive { $0.repaginate(grid: settings.grid) }
        saveSettings()
        windowController.root.layoutSubtreeIfNeeded()
        model.setGeometry(size: windowController.root.bounds.size, insets: windowController.root.insets)
    }

    func exportBackup() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.data]
        panel.nameFieldStringValue = "LaunchPad-Backup.\(BackupCodec.fileExtension)"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try JSONEncoder().encode(settings)
            let snapshot = try JSONDecoder().decode([String: JSONValue].self, from: data)
            let backup = try BackupCodec.encode(BackupContents(layout: store.layout, settings: snapshot, appVersion: Self.appVersion))
            try backup.write(to: url, options: .atomic)
        } catch { showError("Não foi possível exportar o backup", error.localizedDescription) }
    }

    func importBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.data]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let contents = try BackupCodec.decode(Data(contentsOf: url))
            let alert = NSAlert()
            alert.messageText = "Importar este backup?"
            alert.informativeText = "O layout e os ajustes atuais serão substituídos. A alteração pode ser desfeita pelo menu."
            alert.addButton(withTitle: "Importar")
            alert.addButton(withTitle: "Cancelar")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            store.replace(with: contents.layout)
            if let data = try? JSONEncoder().encode(contents.settings),
               let restored = try? JSONDecoder().decode(LauncherSettings.self, from: data) {
                let previous = settings
                settings = restored
                settings.onboardingDone = true
                store.grid = settings.grid
                saveSettings()
                applySettingsSideEffects(previous: previous)
            }
            model.syncIconPrefetch()
        } catch { showError("Não foi possível importar o backup", error.localizedDescription) }
    }

    func restoreDefaultLayout() {
        let alert = NSAlert()
        alert.messageText = "Restaurar o layout padrão?"
        alert.informativeText = "Todos os apps serão colocados em ordem alfabética. A organização atual poderá ser desfeita uma vez."
        alert.addButton(withTitle: "Restaurar")
        alert.addButton(withTitle: "Cancelar")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        var fresh = Layout.empty
        fresh.reconcile(with: scanner.scan(), grid: settings.grid)
        store.replace(with: fresh)
        settings.sortMode = .manual
        saveSettings()
        model.syncIconPrefetch()
    }

    func reorganizeLayout() {
        let sort = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 240, height: 26), pullsDown: false)
        let choices: [(String, LauncherSortMode)] = [("Manter ordem atual", .manual), ("Nome", .name), ("Data de adição", .dateAdded), ("Última abertura", .lastUsed), ("Frequência de uso", .frequency), ("Categoria", .category)]
        for (title, mode) in choices { sort.addItem(withTitle: title); sort.lastItem?.representedObject = mode.rawValue }
        sort.selectItem(at: choices.firstIndex(where: { $0.1 == settings.sortMode }) ?? 0)
        let fill = NSButton(checkboxWithTitle: "Preencher espaços vazios", target: nil, action: nil)
        fill.state = .on
        let insideFolders = NSButton(checkboxWithTitle: "Ordenar também dentro das pastas", target: nil, action: nil)
        insideFolders.state = settings.sortFolders ? .on : .off
        let groupUtilities = NSButton(checkboxWithTitle: "Agrupar utilitários nativos do macOS", target: nil, action: nil)
        groupUtilities.state = .on
        let unpack = NSButton(checkboxWithTitle: "Desagrupar todas as pastas", target: nil, action: nil)
        let accessory = NSStackView(views: [sort, fill, insideFolders, groupUtilities, unpack])
        accessory.orientation = .vertical
        accessory.alignment = .leading
        accessory.spacing = 10
        let alert = NSAlert()
        alert.messageText = "Reorganizar o layout?"
        alert.informativeText = "Esta operação substitui a organização atual. Você poderá desfazê-la pelo menu. Exporte um backup antes se quiser guardar uma cópia."
        alert.accessoryView = accessory
        alert.addButton(withTitle: "Exportar backup…")
        alert.addButton(withTitle: "Reorganizar")
        alert.addButton(withTitle: "Cancelar")
        NSApp.activate()
        let response = alert.runModal()
        if response == .alertFirstButtonReturn { exportBackup(); return }
        guard response == .alertSecondButtonReturn,
              let mode = (sort.selectedItem?.representedObject as? String).flatMap(LauncherSortMode.init(rawValue:)) else { return }
        settings.sortMode = mode
        settings.sortFolders = insideFolders.state == .on
        saveSettings()
        let grid = settings.grid
        let ascending = settings.sortAscending
        let sortInsideFolders = settings.sortFolders
        let fillEmptySlots = fill.state == .on
        let unpackFolders = unpack.state == .on
        let groupUtilitiesSelected = groupUtilities.state == .on
        store.mutateDestructive {
            $0.reorganize(by: mode, ascending: ascending, grid: grid, sortFolders: sortInsideFolders,
                          fillEmptySlots: fillEmptySlots, unpackFolders: unpackFolders)
            if groupUtilitiesSelected { Self.groupUtilities(in: &$0, grid: grid) }
        }
        model.syncIconPrefetch()
    }

    func groupSystemUtilities() {
        let ids = store.layout.apps.values.filter {
            !$0.hidden && store.layout.folderID(containing: $0.id) == nil
                && ($0.path.hasPrefix("/System/Applications/Utilities/") || $0.path.hasPrefix("/System/Library/CoreServices/Applications/"))
        }.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }.map(\.id)
        guard ids.count > 1 else {
            showError("Não há apps suficientes", "Não encontrei pelo menos dois apps do sistema em Utilitários para agrupar.")
            return
        }
        store.mutateDestructive { $0.groupApps(ids, name: "Tools", grid: settings.grid) }
        model.syncIconPrefetch()
    }

    private static func groupUtilities(in layout: inout Layout, grid: GridSpec) {
        let ids = layout.apps.values.filter {
            !$0.hidden && layout.folderID(containing: $0.id) == nil
                && ($0.path.hasPrefix("/System/Applications/Utilities/") || $0.path.hasPrefix("/System/Library/CoreServices/Applications/"))
        }.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }.map(\.id)
        _ = layout.groupApps(ids, name: "Tools", grid: grid)
    }

    private func showError(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }

    func confirmQuit() {
        if dryRun { return }
        windowController.hide(animated: false)
        let alert = NSAlert()
        alert.messageText = "Sair do LaunchPad?"
        alert.informativeText = "Depois de sair, o LaunchPad não abrirá mais pelo atalho \(activeHotKey.displayString) até você abri-lo de novo."
        alert.addButton(withTitle: "Sair")
        alert.addButton(withTitle: "Cancelar")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { NSApp.terminate(nil) }
    }

    func undoLast() {
        if store.undo() { model.syncIconPrefetch() }
    }

    func importSystemLaunchpad(confirm: Bool = true) {
        guard !dryRun else { return }
        windowController.hide(animated: false)
        if confirm {
            let alert = NSAlert()
            alert.messageText = "Importar o layout do Launchpad do sistema?"
            alert.informativeText = "Isto substitui a organização atual (páginas e pastas). Dá para desfazer em seguida com ⌘Z no launcher."
            alert.addButton(withTitle: "Importar")
            alert.addButton(withTitle: "Cancelar")
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        do {
            let scan = scanner.scan()
            let result = try SystemLaunchpadImporter.importSystemLaunchpad(scanned: scan, grid: settings.grid)
            store.replace(with: result.layout)
            model.syncIconPrefetch()
        } catch {
            let err = NSAlert()
            err.messageText = "Não foi possível importar"
            err.informativeText = error.localizedDescription
            err.runModal()
        }
    }

    private var onboarding: OnboardingWindowController?

    /// Boas-vindas na primeira abertura (instalações antigas já contam como vistas).
    func showOnboardingIfNeeded() {
        guard !settings.onboardingDone, !dryRun, startupNotice == nil else { return }
        let controller = OnboardingWindowController(app: self)
        controller.onFinish = { [weak self] in
            self?.onboarding = nil
            self?.windowController.show()
        }
        onboarding = controller
        controller.show()
    }

    func showStartupNoticeIfNeeded() {
        guard let notice = startupNotice, !dryRun else { return }
        startupNotice = nil
        let alert = NSAlert()
        alert.messageText = "Atenção ao carregar o layout"
        alert.informativeText = notice
        alert.runModal()
    }
}
