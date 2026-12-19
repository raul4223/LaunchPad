import AppKit
import LaunchPadCore
import ServiceManagement

/// Ajustes nativos do LaunchPad: barra lateral (lista de origem) + páginas roláveis com cartões.
/// Controles que só valem num modo aparecem apenas nesse modo.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    let window: NSWindow
    private unowned let app: AppController

    static let sections: [SettingsSection] = [
        SettingsSection(title: "Geral", symbol: "gearshape", subtitle: "Atalho, barra de menus, início da sessão e Dock."),
        SettingsSection(title: "Aparência", symbol: "paintpalette", subtitle: "Logo do app, fundo do launcher e nomes dos ícones."),
        SettingsSection(title: "Launcher", symbol: "macwindow", subtitle: "Como e onde o LaunchPad abre."),
        SettingsSection(title: "Layout", symbol: "square.grid.3x3", subtitle: "Grade e ordem dos apps em todas as páginas."),
        SettingsSection(title: "Aplicativos", symbol: "app.badge", subtitle: "Apps ocultos e pastas onde o LaunchPad procura apps."),
        SettingsSection(title: "Avançado", symbol: "wrench.and.screwdriver", subtitle: "Backup, recomeçar, permissões e dados."),
        SettingsSection(title: "Sobre", symbol: "info.circle", subtitle: ""),
    ]

    private let sidebar = NSTableView()
    private let tabs = NSTabView()
    private(set) var selectedSection = 0

    // Geral
    private let shortcutButton = NSButton()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let loginNote = NSTextField(wrappingLabelWithString: "")
    private var recorder: Any?
    private var dockMenuRow: NSView?
    // Aparência
    private var logoButtons: [NSButton: LauncherLogoStyle] = [:]
    private let iconNotice = NSTextField(wrappingLabelWithString: "")
    private let wallpaperNote = NSTextField(wrappingLabelWithString: "")
    private var captureButton: NSButton?
    private var colorWells: [NSColorWell] = []
    private let thirdColorBox = NSButton()
    private let angleSlider = NSSlider()
    private let angleLabel = NSTextField(labelWithString: "")
    private var angleRowView: NSView?
    private let dimSlider = NSSlider()
    private var customRows: [NSView] = []
    private let customPreview = BackgroundPreviewView()
    private let imagePreview = NSImageView()
    private let updateStatus = NSTextField(wrappingLabelWithString: "")
    private let imageName = NSTextField(labelWithString: "")
    private var imageRows: [NSView] = []
    private var blurImageBox: NSButton?
    private var imagePreviewStamp: String?
    // Launcher
    private var timeoutRow: NSView?
    // Layout
    private let gridPreview = GridPreviewView()
    private let applyGridButton = NSButton()
    private let gridNote = NSTextField(wrappingLabelWithString: "")
    private var pendingColumns = 7
    private var pendingRows = 5
    private var invertBox: NSButton?
    private var sortFoldersBox: NSButton?
    private var sortOnOpenBox: NSButton?
    private let sortNote = NSTextField(wrappingLabelWithString: "")
    private let undoButton = NSButton()
    // Aplicativos
    private let hiddenList = NSStackView()
    private let sourcesList = NSStackView()
    // Avançado
    private let automationStatus = NSTextField(labelWithString: "")
    // Sobre
    private let aboutIcon = NSImageView()
    private let aboutVersion = NSTextField(labelWithString: "")

    private var checkboxes: [NSButton: WritableKeyPath<LauncherSettings, Bool>] = [:]

    init(app: AppController) {
        self.app = app
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 640), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.toolbarStyle = .unified
        pendingColumns = app.settings.gridColumns
        pendingRows = app.settings.gridRows
        build()
    }

    func show(section: String? = nil) {
        if let section { select(sectionNamed: section) }
        refresh()
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: - Estrutura

    private func build() {
        let root = NSView()
        let side = NSVisualEffectView()
        side.material = .sidebar
        side.blendingMode = .behindWindow
        side.state = .followsWindowActiveState

        let column = NSTableColumn(identifier: .init("section"))
        sidebar.addTableColumn(column)
        sidebar.headerView = nil
        sidebar.style = .sourceList
        sidebar.rowHeight = 32
        sidebar.backgroundColor = .clear
        sidebar.dataSource = self
        sidebar.delegate = self
        sidebar.focusRingType = .none
        sidebar.setAccessibilityLabel("Seções dos ajustes")
        let sideScroll = NSScrollView()
        sideScroll.documentView = sidebar
        sideScroll.drawsBackground = false
        sideScroll.hasVerticalScroller = false

        tabs.tabViewType = .noTabsNoBorder
        let pages: [[NSView]] = [generalRows(), appearanceRows(), launcherRows(), layoutRows(), appRows(), advancedRows(), aboutRows()]
        for (section, rows) in zip(Self.sections, pages) { addTab(section, rows: rows) }

        for view in [side, tabs, sideScroll] { view.translatesAutoresizingMaskIntoConstraints = false }
        root.addSubview(side)
        root.addSubview(tabs)
        side.addSubview(sideScroll)
        NSLayoutConstraint.activate([
            side.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            side.topAnchor.constraint(equalTo: root.topAnchor),
            side.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            side.widthAnchor.constraint(equalToConstant: 200),
            sideScroll.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: 10),
            sideScroll.trailingAnchor.constraint(equalTo: side.trailingAnchor, constant: -10),
            sideScroll.topAnchor.constraint(equalTo: side.topAnchor, constant: 14),
            sideScroll.bottomAnchor.constraint(equalTo: side.bottomAnchor, constant: -10),
            tabs.leadingAnchor.constraint(equalTo: side.trailingAnchor),
            tabs.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tabs.topAnchor.constraint(equalTo: root.topAnchor),
            tabs.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        window.contentView = root
        sidebar.reloadData()
        select(index: 0)
    }

    // MARK: Barra lateral

    func numberOfRows(in tableView: NSTableView) -> Int { Self.sections.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = SidebarCell()
        let section = Self.sections[row]
        cell.icon.image = NSImage(systemSymbolName: section.symbol, accessibilityDescription: nil)
        cell.icon.contentTintColor = .controlAccentColor
        cell.title.stringValue = section.title
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = sidebar.selectedRow
        guard row >= 0, row != selectedSection || tabs.selectedTabViewItem == nil else { return }
        select(index: row)
    }

    /// Seleciona uma seção pelo título (também usado pela autoverificação). Devolve `false` se não existir.
    @discardableResult
    func select(sectionNamed name: String) -> Bool {
        guard let index = Self.sections.firstIndex(where: { $0.title == name }) else { return false }
        select(index: index)
        return true
    }

    private func select(index: Int) {
        if recorder != nil { stopRecording() }
        selectedSection = index
        tabs.selectTabViewItem(at: index)
        if sidebar.selectedRow != index { sidebar.selectRowIndexes([index], byExtendingSelection: false) }
        window.title = Self.sections[index].title
        refresh()
    }

    // MARK: Páginas

    private func addTab(_ section: SettingsSection, rows: [NSView]) {
        let item = NSTabViewItem(identifier: section.title)
        item.label = section.title
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 30, bottom: 30, right: 30)
        stack.translatesAutoresizingMaskIntoConstraints = false
        var views = rows
        if !section.subtitle.isEmpty {
            let caption = label(section.subtitle)
            views.insert(caption, at: 0)
        }
        stack.setViews(views, in: .top)
        if !section.subtitle.isEmpty, let first = stack.arrangedSubviews.first { stack.setCustomSpacing(20, after: first) }

        // Documento invertido: o conteúdo começa sempre no topo, qualquer que seja a altura da página.
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        let scroll = NSScrollView()
        scroll.drawsBackground = true
        scroll.backgroundColor = .windowBackgroundColor
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = document
        let clip = scroll.contentView
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            stack.widthAnchor.constraint(equalToConstant: 660),
            document.topAnchor.constraint(equalTo: clip.topAnchor),
            document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            document.widthAnchor.constraint(equalTo: clip.widthAnchor),
        ])
        item.view = scroll
        tabs.addTabViewItem(item)
    }

    private func section(_ title: String, _ rows: [NSView]) -> NSView {
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        let card = SettingsCardView(views: rows)
        card.orientation = .vertical
        card.alignment = .leading
        card.spacing = 12
        card.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        let block = NSStackView(views: [heading, card])
        block.orientation = .vertical
        block.alignment = .leading
        block.spacing = 6
        card.widthAnchor.constraint(equalToConstant: 600).isActive = true
        return block
    }

    // MARK: Geral

    private func generalRows() -> [NSView] {
        shortcutButton.bezelStyle = .rounded
        shortcutButton.target = self
        shortcutButton.action = #selector(toggleRecording)
        shortcutButton.setAccessibilityLabel("Gravar atalho global")
        let reset = button("Padrão", action: #selector(resetHotKey))
        reset.toolTip = "Voltar para ⌥Espaço"
        let controls = NSStackView(views: [reset, shortcutButton])
        controls.spacing = 8
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.preferredMaxLayoutWidth = 560
        loginNote.font = .systemFont(ofSize: 11)
        loginNote.textColor = .systemOrange
        loginNote.preferredMaxLayoutWidth = 560
        let dockMenu = row("Menu do ícone no Dock", control: popup(tag: 107, options: [("Desativado", "disabled"), ("Todos os apps", "all"), ("Recentes", "recent")]))
        dockMenuRow = dockMenu
        return [
            section("Acesso rápido", [
                row("Atalho global", control: controls), statusLabel,
                checkbox("Mostrar na barra de menus", key: \.showMenuBarIcon),
                checkbox("Abrir ao iniciar a sessão", key: \.startAtLogin), loginNote]),
            section("Dock", [
                checkbox("Mostrar como app em execução no Dock", key: \.showDockIcon),
                label("Desligado, o LaunchPad fica sem a bolinha de execução. O ícone fixado no Dock continua abrindo o launcher."),
                dockMenu]),
        ]
    }

    // MARK: Aparência

    private func appearanceRows() -> [NSView] {
        iconNotice.font = .systemFont(ofSize: 11)
        iconNotice.preferredMaxLayoutWidth = 560
        wallpaperNote.font = .systemFont(ofSize: 11)
        wallpaperNote.preferredMaxLayoutWidth = 560
        let permission = button("Permitir Gravação de Tela…", action: #selector(requestScreenCapture))
        captureButton = permission

        // Cor ou degradê
        let style = row("Estilo", control: popup(tag: 113, options: [("Cor sólida", "solid"), ("Degradê linear", "linear"), ("Degradê radial", "radial")]))
        for index in 0..<CustomBackground.maxColors {
            let well = NSColorWell(style: .default)
            well.tag = 300 + index
            well.target = self
            well.action = #selector(colorChanged(_:))
            well.widthAnchor.constraint(equalToConstant: 52).isActive = true
            well.heightAnchor.constraint(equalToConstant: 26).isActive = true
            colorWells.append(well)
        }
        thirdColorBox.setButtonType(.switch)
        thirdColorBox.title = "3ª cor"
        thirdColorBox.target = self
        thirdColorBox.action = #selector(thirdColorToggled(_:))
        let wells = NSStackView(views: colorWells + [thirdColorBox])
        wells.spacing = 10
        let colorsRow = row("Cores", control: wells)
        angleSlider.minValue = 0
        angleSlider.maxValue = 360
        angleSlider.numberOfTickMarks = 9
        angleSlider.allowsTickMarkValuesOnly = false
        angleSlider.target = self
        angleSlider.action = #selector(angleChanged(_:))
        angleSlider.widthAnchor.constraint(equalToConstant: 180).isActive = true
        angleLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        angleLabel.widthAnchor.constraint(equalToConstant: 40).isActive = true
        let angleStack = NSStackView(views: [angleSlider, angleLabel])
        angleStack.spacing = 8
        let angleRow = row("Direção", control: angleStack)
        angleRowView = angleRow
        let presets: [(String, CustomBackground)] = [
            ("Noite", CustomBackground(style: .linear, colors: ["#0F172A", "#1E3A8A"], angle: 90)),
            ("Aurora", CustomBackground(style: .linear, colors: ["#134E5E", "#2E8B57", "#71B280"], angle: 135)),
            ("Pôr do sol", CustomBackground(style: .linear, colors: ["#2B1055", "#D53369", "#F6A04D"], angle: 120)),
            ("Lavanda", CustomBackground(style: .radial, colors: ["#7F5AF0", "#2C1A4D"], angle: 0)),
            ("Grafite", CustomBackground(style: .solid, colors: ["#1F1F24"], angle: 0)),
        ]
        let presetButtons = presets.map { name, background in
            ClosureButton(title: name) { [weak self] in self?.applyCustomBackground(background) }
        }
        let presetStack = NSStackView(views: presetButtons)
        presetStack.spacing = 6
        customPreview.translatesAutoresizingMaskIntoConstraints = false
        customPreview.widthAnchor.constraint(equalToConstant: 568).isActive = true
        customPreview.heightAnchor.constraint(equalToConstant: 120).isActive = true
        customRows = [customPreview, style, colorsRow, angleRow, row("Prontos", control: presetStack)]

        // Imagem escolhida
        imagePreview.imageScaling = .scaleProportionallyUpOrDown
        imagePreview.wantsLayer = true
        imagePreview.layer?.cornerRadius = 8
        imagePreview.layer?.masksToBounds = true
        imagePreview.translatesAutoresizingMaskIntoConstraints = false
        imagePreview.widthAnchor.constraint(equalToConstant: 184).isActive = true
        imagePreview.heightAnchor.constraint(equalToConstant: 115).isActive = true
        imageName.font = .systemFont(ofSize: 11)
        imageName.textColor = .secondaryLabelColor
        let choose = button("Escolher imagem…", action: #selector(chooseImage))
        let imageInfo = NSStackView(views: [choose, imageName])
        imageInfo.orientation = .vertical
        imageInfo.alignment = .leading
        let imageStack = NSStackView(views: [imagePreview, imageInfo])
        imageStack.spacing = 14
        let blurImage = checkbox("Desfocar a imagem", key: \.blurCustomImage)
        blurImageBox = blurImage
        imageRows = [imageStack, blurImage]

        // Escurecer
        dimSlider.minValue = 0
        dimSlider.maxValue = 0.7
        dimSlider.target = self
        dimSlider.action = #selector(dimChanged(_:))
        dimSlider.widthAnchor.constraint(equalToConstant: 180).isActive = true
        let dimReset = button("Padrão", action: #selector(dimReset))
        let dimStack = NSStackView(views: [dimSlider, dimReset])
        dimStack.spacing = 8

        return [
            section("Logo do app", [logoPicker(),
                row("Variação", control: popup(tag: 108, options: [("Seguir o sistema", "system"), ("Escura", "dark"), ("Clara", "light")])),
                iconNotice,
                row("Símbolo na barra de menus", control: popup(tag: 109, options: [("Grade", "square.grid.3x3.fill"), ("Círculos", "circle.grid.3x3.fill"), ("Oculto", "hidden")]))]),
            section("Fundo do launcher", [
                row("Fundo", control: popup(tag: 106, options: [("Papel de parede desfocado", LauncherBackgroundChoice.blurredWallpaper.rawValue),
                                                                ("Papel de parede original", LauncherBackgroundChoice.wallpaper.rawValue),
                                                                ("Imagem escolhida", LauncherBackgroundChoice.image.rawValue),
                                                                ("Cor ou degradê", LauncherBackgroundChoice.custom.rawValue)])),
                wallpaperNote, permission]
                + imageRows
                + customRows
                + [row("Escurecer o fundo", control: dimStack)]),
            section("Nomes", [
                checkbox("Ocultar os nomes dos apps", key: \.hideAppNames),
                checkbox("Ocultar os nomes das pastas", key: \.hideFolderNames)]),
        ]
    }

    private func applyCustomBackground(_ background: CustomBackground) {
        app.settings.customBackground = background
        app.settings.backgroundMode = .custom
        app.saveSettings()
        refresh()
    }

    @objc private func colorChanged(_ sender: NSColorWell) {
        let index = sender.tag - 300
        guard let rgb = sender.color.usingColorSpace(.sRGB) else { return }
        var background = app.settings.customBackground
        while background.colors.count <= index { background.colors.append(background.colors.last ?? "#1C2541") }
        background.colors[index] = RGBColor(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent).hex
        background.normalize()
        app.settings.customBackground = background
        app.saveSettings()
        refreshCustomBackground()
    }

    @objc private func thirdColorToggled(_ sender: NSButton) {
        var background = app.settings.customBackground
        if sender.state == .on {
            while background.colors.count < 3 { background.colors.append(background.colors.last ?? "#5B2A86") }
        } else {
            background.colors = Array(background.colors.prefix(2))
        }
        background.normalize()
        app.settings.customBackground = background
        app.saveSettings()
        refreshCustomBackground()
    }

    @objc private func angleChanged(_ sender: NSSlider) {
        app.settings.customBackground.angle = sender.doubleValue.rounded()
        app.saveSettings()
        refreshCustomBackground()
    }

    @objc private func dimChanged(_ sender: NSSlider) {
        app.settings.backgroundDim = sender.doubleValue
        app.saveSettings()
    }

    @objc private func dimReset() {
        app.settings.backgroundDim = nil
        app.saveSettings()
        refresh()
    }

    @objc private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .movie]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Usar como fundo"
        panel.message = "Escolha uma foto ou um vídeo (do vídeo, é usado o primeiro quadro)."
        panel.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard response == .OK, let url = panel.url, let self else { return }
                self.imageName.stringValue = "Preparando…"
                self.app.setBackgroundImage(from: url) { [weak self] ok in
                    guard let self else { return }
                    if !ok {
                        let alert = NSAlert()
                        alert.messageText = "Não foi possível usar esse arquivo"
                        alert.informativeText = "Escolha uma imagem (JPG, PNG, HEIC…) ou um vídeo que o macOS consiga abrir."
                        alert.beginSheetModal(for: self.window)
                    }
                    self.refresh()
                }
            }
        }
    }

    @objc private func requestScreenCapture() {
        // a 1ª vez o sistema pergunta; depois disso só pelos Ajustes do Sistema
        if !CGRequestScreenCaptureAccess(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
        app.windowController.root.updateAppearance()
        refresh()
    }

    /// Atualiza só os controles da cor/degradê (sem refazer a página inteira a cada arraste do seletor).
    private func refreshCustomBackground() {
        let s = app.settings
        let background = s.customBackground
        let isCustom = s.backgroundChoice == .custom
        for view in customRows { view.isHidden = !isCustom }
        customPreview.background = background
        let colors = background.rgbColors
        for (index, well) in colorWells.enumerated() {
            let visible = background.style == .solid ? index == 0 : (index < 2 || background.colors.count >= 3)
            well.isHidden = !visible
            if index < colors.count {
                let c = colors[index]
                let color = NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: 1)
                if well.color.usingColorSpace(.sRGB) != color { well.color = color }
            }
        }
        thirdColorBox.isHidden = background.style == .solid
        thirdColorBox.state = background.colors.count >= 3 ? .on : .off
        angleRowView?.isHidden = !isCustom || background.style != .linear
        angleSlider.doubleValue = background.angle
        angleLabel.stringValue = "\(Int(background.angle))°"
    }

    private func logoPicker() -> NSView {
        let names: [(LauncherLogoStyle, String)] = [(.classic, "Original"), (.colorful, "Grade colorida"), (.purple, "Roxo")]
        let buttons = names.enumerated().map { index, entry in
            let button = NSButton(title: entry.1, target: self, action: #selector(logoSelected(_:)))
            button.tag = 200 + index
            button.setButtonType(.pushOnPushOff)
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 12
            button.layer?.borderWidth = 2
            button.imagePosition = .imageAbove
            button.imageScaling = .scaleProportionallyDown
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.toolTip = "Usar a logo " + entry.1
            button.setAccessibilityLabel("Logo " + entry.1)
            button.widthAnchor.constraint(equalToConstant: 180).isActive = true
            button.heightAnchor.constraint(equalToConstant: 104).isActive = true
            logoButtons[button] = entry.0
            return button
        }
        let picker = NSStackView(views: buttons)
        picker.spacing = 12
        return picker
    }

    @objc private func logoSelected(_ sender: NSButton) {
        guard let style = logoButtons[sender] else { return }
        app.settings.logoStyle = style
        app.saveSettings()
        app.applyApplicationIcon()
        refresh()
    }

    // MARK: Launcher

    private func launcherRows() -> [NSView] {
        let timeout = row("Intervalo", control: popup(tag: 104, options: [("5 segundos", "5"), ("15 segundos", "15"), ("30 segundos", "30"), ("1 minuto", "60"), ("5 minutos", "300")]))
        timeoutRow = timeout
        return [
            section("Janela e navegação", [
                row("Exibição", control: popup(tag: 100, options: [("Tela cheia", "fullscreen"), ("Janela", "window")])),
                row("Navegação", control: popup(tag: 101, options: [("Paginada", "paged"), ("Rolagem vertical", "vertical")])),
                row("Abrir em", control: popup(tag: 102, options: [("Tela do cursor", "cursor"), ("Tela principal", "main"), ("Tela ativa", "active"), ("Tela do Dock", "dock")])),
                row("Ao abrir, mostrar", control: popup(tag: 103, options: [("Sempre a primeira página", "alwaysFirst"), ("A página onde parou", "resume"), ("Onde parou, por um tempo", "timeout")])),
                timeout]),
            section("Enquanto estiver aberto", [
                checkbox("Ocultar o Dock", key: \.hideDockWhileVisible),
                checkbox("Fechar ao clicar numa área vazia", key: \.closeOnEmptyClick)]),
        ]
    }

    // MARK: Layout

    private func layoutRows() -> [NSView] {
        let columns = popup(tag: 110, options: (4...12).map { ("\($0) colunas", "\($0)") })
        let rows = popup(tag: 111, options: (3...8).map { ("\($0) linhas", "\($0)") })
        for p in [columns, rows] { p.widthAnchor.constraint(equalToConstant: 150).isActive = true }
        applyGridButton.title = "Aplicar grade"
        applyGridButton.bezelStyle = .rounded
        applyGridButton.keyEquivalent = ""
        applyGridButton.target = self
        applyGridButton.action = #selector(applyGrid)
        let pickers = NSStackView(views: [columns, rows, applyGridButton])
        pickers.orientation = .vertical
        pickers.alignment = .leading
        pickers.spacing = 8
        let gridRow = NSStackView(views: [gridPreview, pickers])
        gridRow.spacing = 24
        gridRow.alignment = .centerY
        gridNote.font = .systemFont(ofSize: 11)
        gridNote.textColor = .secondaryLabelColor
        gridNote.preferredMaxLayoutWidth = 560

        let invert = checkbox("Inverter a ordem", key: \.sortAscending)
        invertBox = invert
        let inside = checkbox("Ordenar também dentro das pastas", key: \.sortFolders)
        sortFoldersBox = inside
        let onOpen = checkbox("Atualizar a ordem sempre que o LaunchPad abrir", key: \.sortOnOpen)
        sortOnOpenBox = onOpen
        sortNote.font = .systemFont(ofSize: 12)
        sortNote.textColor = .secondaryLabelColor
        sortNote.preferredMaxLayoutWidth = 560
        undoButton.title = "Desfazer"
        undoButton.bezelStyle = .rounded
        undoButton.target = self
        undoButton.action = #selector(undoOrganization)
        return [
            section("Grade", [gridRow, gridNote]),
            section("Ordem dos apps", [
                row("Ordenar por", control: popup(tag: 105, options: [("Personalizada", "manual"), ("Nome", "name"), ("Adicionados recentemente", "dateAdded"), ("Abertos recentemente", "lastUsed"), ("Mais usados", "frequency"), ("Categoria", "category")])),
                invert, inside, onOpen, sortNote,
                row("Voltar à organização anterior", control: undoButton)]),
        ]
    }

    @objc private func applyGrid() {
        app.configureGrid(columns: pendingColumns, rows: pendingRows)
        refresh()
    }

    @objc private func undoOrganization() {
        guard app.store.canUndo else { return }
        app.settings.sortMode = .manual
        app.saveSettings()
        app.undoLast()
        refresh()
    }

    // MARK: Aplicativos

    private func appRows() -> [NSView] {
        for list in [hiddenList, sourcesList] {
            list.orientation = .vertical
            list.alignment = .leading
            list.spacing = 6
        }
        let add = button("Adicionar pasta…", action: #selector(addSource))
        return [
            section("Apps ocultos", [checkbox("Mostrar apps ocultos na busca", key: \.showHiddenAppsInSearch), hiddenList]),
            section("Onde procurar apps", [
                label("As pastas Aplicativos e as do sistema entram sempre. Adicione outras pastas para incluir apps guardados em outro lugar."),
                sourcesList, add]),
        ]
    }

    private func rebuildHiddenList() {
        hiddenList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let hidden = app.store.layout.hiddenApps.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        if hidden.isEmpty {
            hiddenList.addArrangedSubview(label("Nenhum app oculto. Para ocultar, clique com o botão direito num app e escolha Ocultar."))
            return
        }
        for item in hidden {
            let icon = NSImageView(image: NSWorkspace.shared.icon(forFile: item.path))
            icon.widthAnchor.constraint(equalToConstant: 22).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 22).isActive = true
            let show = ClosureButton(title: "Reexibir") { [weak self] in
                self?.app.model.setHidden(false, appID: item.id)
                self?.refresh()
            }
            show.controlSize = .small
            hiddenList.addArrangedSubview(listRow([icon, NSTextField(labelWithString: item.displayName)], trailing: show))
        }
    }

    private func rebuildSourcesList() {
        sourcesList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let sources = app.settings.additionalAppSources
        if sources.isEmpty {
            sourcesList.addArrangedSubview(label("Nenhuma pasta adicional."))
            return
        }
        for path in sources {
            let icon = NSImageView(image: NSImage(systemSymbolName: "folder", accessibilityDescription: nil)!)
            icon.contentTintColor = .secondaryLabelColor
            icon.widthAnchor.constraint(equalToConstant: 22).isActive = true
            let name = NSTextField(labelWithString: (path as NSString).abbreviatingWithTildeInPath)
            name.lineBreakMode = .byTruncatingMiddle
            name.toolTip = path
            let remove = ClosureButton(title: "Remover") { [weak self] in
                self?.app.removeAppSource(path)
                self?.refresh()
            }
            remove.controlSize = .small
            sourcesList.addArrangedSubview(listRow([icon, name], trailing: remove))
        }
    }

    private func listRow(_ leading: [NSView], trailing: NSView) -> NSView {
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        for view in leading { view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        let stack = NSStackView(views: leading + [spacer, trailing])
        stack.spacing = 10
        stack.alignment = .centerY
        stack.widthAnchor.constraint(equalToConstant: 568).isActive = true
        return stack
    }

    // MARK: Avançado

    private func advancedRows() -> [NSView] {
        automationStatus.font = .systemFont(ofSize: 12)
        let automation = NSStackView(views: [automationStatus, button("Abrir Ajustes do Sistema…", action: #selector(openAutomationSettings))])
        automation.spacing = 10
        return [
            section("Backup", [
                row("Guardar uma cópia", control: button("Exportar…", action: #selector(exportBackup))),
                row("Recuperar uma cópia", control: button("Importar…", action: #selector(importBackup))),
                label("O backup inclui páginas, pastas e todos os ajustes.")]),
            section("Pastas prontas", [
                row("Tools: utilitários do macOS numa pasta", control: button("Criar…", action: #selector(groupSystemUtilities)))]),
            section("Recomeçar", [
                row("Ordem alfabética, sem pastas", control: button("Restaurar padrão…", action: #selector(restoreDefault))),
                row("Copiar do Launchpad do sistema", control: button("Importar layout…", action: #selector(importSystemLayout))),
                label("Estas ações pedem confirmação e podem ser desfeitas.")]),
            section("Permissões", [
                row("Controlar o Finder (Obter Informações)", control: automation)]),
            section("Dados", [
                row("Layout e cópias de segurança", control: button("Mostrar no Finder", action: #selector(openDataFolder)))]),
        ]
    }

    // MARK: Sobre

    @objc private func checkForUpdates() {
        app.updater.onStatus = { [weak self] text in self?.updateStatus.stringValue = text }
        app.updater.checkForUpdates()
    }

    private func aboutRows() -> [NSView] {
        aboutIcon.imageScaling = .scaleProportionallyUpOrDown
        aboutIcon.widthAnchor.constraint(equalToConstant: 96).isActive = true
        aboutIcon.heightAnchor.constraint(equalToConstant: 96).isActive = true
        let name = NSTextField(labelWithString: "LaunchPad")
        name.font = .systemFont(ofSize: 24, weight: .bold)
        aboutVersion.font = .systemFont(ofSize: 12)
        aboutVersion.textColor = .secondaryLabelColor
        let tagline = label("Um lugar para todos os seus aplicativos. Feito para este Mac, sem conta, licença ou telemetria.")
        tagline.preferredMaxLayoutWidth = 440
        let text = NSStackView(views: [name, aboutVersion, tagline])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 4
        let header = NSStackView(views: [aboutIcon, text])
        header.spacing = 18
        header.alignment = .centerY
        updateStatus.font = .systemFont(ofSize: 11)
        updateStatus.textColor = .secondaryLabelColor
        updateStatus.stringValue = "Procura a versão mais recente nas releases do GitHub (\(UpdateController.repository))."
        updateStatus.preferredMaxLayoutWidth = 560
        let updates = section("Atualizações", [
            row("Versão instalada: \(AppController.appVersion)", control: button("Buscar atualizações…", action: #selector(checkForUpdates))),
            updateStatus])
        return [header, updates, section("Atalhos úteis", [
            label("Digite para buscar · ↩ abre o primeiro resultado · ⎋ limpa, fecha a pasta ou o launcher."),
            label("Segure um app e arraste para mudar de lugar; solte sobre outro app para criar uma pasta."),
            label("⌘-clique seleciona vários apps · ⌘Z desfaz a última alteração grande.")])]
    }

    // MARK: - Componentes

    private func label(_ text: String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .systemFont(ofSize: 12)
        field.textColor = .secondaryLabelColor
        field.maximumNumberOfLines = 4
        field.preferredMaxLayoutWidth = 560
        return field
    }

    private func row(_ title: String, control: NSView) -> NSView {
        let spacer = NSView()
        let stack = NSStackView(views: [NSTextField(labelWithString: title), spacer, control])
        stack.widthAnchor.constraint(equalToConstant: 568).isActive = true
        stack.heightAnchor.constraint(greaterThanOrEqualToConstant: 26).isActive = true
        if let popup = control as? NSPopUpButton { popup.widthAnchor.constraint(equalToConstant: 230).isActive = true }
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 16
        return stack
    }

    private func button(_ title: String, action: Selector) -> NSButton {
        let result = NSButton(title: title, target: self, action: action)
        result.bezelStyle = .rounded
        return result
    }

    private func checkbox(_ title: String, key: WritableKeyPath<LauncherSettings, Bool>) -> NSButton {
        let box = NSButton(checkboxWithTitle: title, target: self, action: #selector(toggled(_:)))
        checkboxes[box] = key
        return box
    }

    private func popup(tag: Int, options: [(String, String)]) -> NSPopUpButton {
        let control = NSPopUpButton(frame: .zero, pullsDown: false)
        control.tag = tag
        control.target = self
        control.action = #selector(popupChanged(_:))
        for (title, value) in options {
            control.addItem(withTitle: title)
            control.lastItem?.representedObject = value
        }
        return control
    }

    // MARK: - Estado

    func refresh() {
        app.syncLoginItemState()
        let s = app.settings

        // Geral
        shortcutButton.title = recorder == nil ? app.activeHotKey.displayString : "Pressione o novo atalho…"
        if let failure = app.hotKeyFailure {
            statusLabel.stringValue = "O atalho \(app.activeHotKey.displayString) não pôde ser registrado: \(failure.message). Grave outro."
            statusLabel.textColor = .systemOrange
        } else if let conflict = app.hotKeyConflictNotice {
            statusLabel.stringValue = conflict
            statusLabel.textColor = .systemOrange
        } else {
            statusLabel.stringValue = "Clique no atalho e pressione a nova combinação, com ⌃, ⌥, ⇧ ou ⌘. Esc cancela."
            statusLabel.textColor = .secondaryLabelColor
        }
        loginNote.stringValue = app.loginItemNotice ?? ""
        loginNote.isHidden = app.loginItemNotice == nil
        dockMenuRow?.isHidden = !s.showDockIcon

        // Aparência
        for (button, style) in logoButtons {
            let selected = style == s.logoStyle
            button.state = selected ? .on : .off
            button.layer?.backgroundColor = selected ? NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor : NSColor.clear.cgColor
            button.layer?.borderColor = selected ? NSColor.controlAccentColor.cgColor : NSColor.clear.cgColor
            button.contentTintColor = selected ? .controlAccentColor : .labelColor
            let image = app.iconImage(for: style)
            image?.size = NSSize(width: 64, height: 64)
            button.image = image
        }
        iconNotice.stringValue = app.iconUpdateNotice ?? (s.logoStyle == .purple
            ? "A logo Roxo é igual no modo claro e no escuro."
            : "A logo muda também no ícone fixado no Dock.")
        iconNotice.textColor = app.iconUpdateNotice == nil ? .secondaryLabelColor : .systemOrange
        let choice = s.backgroundChoice
        switch (choice, app.model.wallpaperStatus) {
        case (.image, _):
            wallpaperNote.stringValue = s.customImagePath == nil
                ? "Escolha uma foto ou um vídeo seu. O LaunchPad guarda uma cópia, então o original pode ser movido ou apagado."
                : "Usa a imagem que você escolheu. Não precisa de nenhuma permissão."
            wallpaperNote.textColor = .secondaryLabelColor
        case (.custom, _):
            wallpaperNote.stringValue = "Escolha uma cor ou monte um degradê. Os prontos são só um ponto de partida."
            wallpaperNote.textColor = .secondaryLabelColor
        case (_, .needsScreenCapture):
            wallpaperNote.stringValue = "Seu papel de parede não pode ser lido como arquivo (por exemplo, um vídeo de outro app). Para mostrá-lo, o LaunchPad precisa da permissão de Gravação de Tela: ele captura só a imagem do papel de parede, sem as pastas e arquivos da mesa."
            wallpaperNote.textColor = .systemOrange
        case (_, .unavailable):
            wallpaperNote.stringValue = "Não foi possível obter o papel de parede desta tela; o fundo fica escuro. Tente trocar de papel de parede ou usar Cor ou degradê."
            wallpaperNote.textColor = .systemOrange
        default:
            wallpaperNote.stringValue = choice == .blurredWallpaper
                ? "Usa o papel de parede atual do Mac, desfocado. As pastas e arquivos da mesa não aparecem."
                : "Mostra o papel de parede do Mac exatamente como ele é, sem as pastas e arquivos da mesa."
            wallpaperNote.textColor = .secondaryLabelColor
        }
        captureButton?.isHidden = !(choice == .blurredWallpaper || choice == .wallpaper) || app.model.wallpaperStatus != .needsScreenCapture
        for view in imageRows { view.isHidden = choice != .image }
        if let path = s.customImagePath, FileManager.default.fileExists(atPath: path) {
            // só relê a miniatura quando o arquivo muda (refresh roda a cada ajuste)
            let stamp = "\(path)|\((try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
            if stamp != imagePreviewStamp {
                imagePreviewStamp = stamp
                imagePreview.image = NSImage(contentsOfFile: path)
            }
            imageName.stringValue = "Imagem atual"
        } else {
            imagePreviewStamp = nil
            imagePreview.image = NSImage(systemSymbolName: "photo", accessibilityDescription: "Sem imagem")
            imageName.stringValue = "Nenhuma imagem escolhida"
        }
        dimSlider.doubleValue = s.effectiveBackgroundDim
        refreshCustomBackground()

        // Launcher
        timeoutRow?.isHidden = s.rememberPosition != .timeout

        // Layout
        gridPreview.columns = pendingColumns
        gridPreview.rows = pendingRows
        let gridChanged = pendingColumns != s.gridColumns || pendingRows != s.gridRows
        applyGridButton.isEnabled = gridChanged
        gridNote.stringValue = gridChanged
            ? "Ao aplicar, os apps são redistribuídos em \(pendingColumns) × \(pendingRows) (\(pendingColumns * pendingRows) por página). Dá para desfazer."
            : "Grade atual: \(s.gridColumns) × \(s.gridRows), \(s.gridColumns * s.gridRows) apps por página."
        let automatic = s.sortMode != .manual
        invertBox?.isHidden = !automatic
        sortFoldersBox?.isHidden = !automatic
        sortOnOpenBox?.isHidden = !(s.sortMode == .lastUsed || s.sortMode == .frequency || s.sortMode == .dateAdded)
        sortNote.stringValue = automatic
            ? "Vale para todas as páginas; pastas ficam inteiras e somam o uso dos seus apps. Ao arrastar um app, a ordem volta a ser Personalizada."
            : "Arraste os apps para onde quiser. Escolha outra ordem para organizar tudo de uma vez."
        undoButton.isEnabled = app.store.canUndo

        // Aplicativos / Avançado / Sobre
        rebuildHiddenList()
        rebuildSourcesList()
        let automation = app.finderAutomationState()
        automationStatus.stringValue = automation.text
        automationStatus.textColor = automation.granted ? .secondaryLabelColor : .systemOrange
        aboutIcon.image = app.iconImage(for: s.logoStyle)
        aboutVersion.stringValue = "Versão \(AppController.appVersion)"

        for (box, key) in checkboxes {
            box.state = s[keyPath: key] ? .on : .off
            if key == \.sortAscending { box.state = s.sortAscending != s.sortMode.defaultAscending ? .on : .off }
        }
        for view in descendants(of: window.contentView ?? NSView()) {
            guard let popup = view as? NSPopUpButton else { continue }
            let value: String?
            switch popup.tag {
            case 100: value = s.displayMode.rawValue
            case 101: value = s.navigationMode.rawValue
            case 102: value = s.screenChoice.rawValue
            case 103: value = s.rememberPosition.rawValue
            case 104: value = String(s.rememberTimeoutSeconds)
            case 105: value = s.sortMode.rawValue
            case 106: value = s.backgroundChoice.rawValue
            case 113: value = s.customBackground.style.rawValue
            case 107: value = s.dockMenuMode.rawValue
            case 108: value = s.iconAppearance.rawValue
            case 109: value = s.menuIconSymbol
            case 110: value = String(pendingColumns)
            case 111: value = String(pendingRows)
            default: value = nil
            }
            if popup.tag == 108 { popup.isEnabled = s.logoStyle != .purple }
            if let value, let item = popup.itemArray.first(where: { $0.representedObject as? String == value }) { popup.select(item) }
        }
    }

    private func descendants(of root: NSView) -> [NSView] { [root] + root.subviews.flatMap(descendants(of:)) }

    // MARK: - Ações

    @objc private func toggled(_ sender: NSButton) {
        guard let key = checkboxes[sender] else { return }
        app.settings[keyPath: key] = sender.state == .on
        if key == \.sortAscending {
            app.settings.sortAscending = sender.state == .on ? !app.settings.sortMode.defaultAscending : app.settings.sortMode.defaultAscending
        }
        app.saveSettings()
        if key == \.showMenuBarIcon { app.statusController.refreshAppearance() }
        if key == \.showDockIcon { app.setShowDockIcon(app.settings.showDockIcon) }
        if key == \.startAtLogin { app.setLoginItem(app.settings.startAtLogin) }
        if key == \.showHiddenAppsInSearch, !app.settings.showHiddenAppsInSearch { app.model.setQuery("") }
        if key == \.sortAscending || key == \.sortFolders { app.model.applySorting() }
        if key == \.hideDockWhileVisible { app.windowController.refreshPresentationOptions() }
        if key == \.blurCustomImage { app.windowController.root.updateAppearance() }
        if key == \.hideAppNames || key == \.hideFolderNames { app.windowController.root.updateAppearance() }
        refresh()
    }

    @objc private func popupChanged(_ sender: NSPopUpButton) {
        guard let value = sender.selectedItem?.representedObject as? String else { return }
        switch sender.tag {
        case 100: app.settings.displayMode = LauncherDisplayMode(rawValue: value) ?? .fullscreen; app.saveSettings(); app.windowController.applyDisplayMode()
        case 101: app.actions.setNavigationMode(LauncherNavigationMode(rawValue: value) ?? .paged)
        case 102: app.settings.screenChoice = LauncherScreenChoice(rawValue: value) ?? .cursor
        case 103: app.settings.rememberPosition = LauncherRememberPosition(rawValue: value) ?? .alwaysFirst
        case 104: app.settings.rememberTimeoutSeconds = Int(value) ?? 15
        case 105: app.setSortMode(LauncherSortMode(rawValue: value) ?? .manual)
        case 106:
            app.settings.backgroundChoice = LauncherBackgroundChoice(rawValue: value) ?? .blurredWallpaper
            app.saveSettings()
            app.windowController.root.updateAppearance()
        case 113:
            app.settings.customBackground.style = CustomBackgroundStyle(rawValue: value) ?? .linear
            app.settings.customBackground.normalize()
        case 107: app.settings.dockMenuMode = LauncherDockMenuMode(rawValue: value) ?? .disabled
        case 108: app.settings.iconAppearance = LauncherIconAppearance(rawValue: value) ?? .system; app.saveSettings(); app.applyApplicationIcon()
        case 109: app.settings.menuIconSymbol = value; app.saveSettings(); app.statusController.refreshAppearance()
        case 110: pendingColumns = Int(value) ?? pendingColumns
        case 111: pendingRows = Int(value) ?? pendingRows
        default: break
        }
        app.saveSettings()
        refresh()
    }

    @objc private func addSource() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Adicionar pasta"
        if panel.runModal() == .OK, let url = panel.url { app.addAppSource(url) }
        refresh()
    }

    @objc private func exportBackup() { app.exportBackup() }
    @objc private func importBackup() { app.importBackup(); pendingColumns = app.settings.gridColumns; pendingRows = app.settings.gridRows; refresh() }
    @objc private func restoreDefault() { app.restoreDefaultLayout(); refresh() }
    @objc private func importSystemLayout() { app.importSystemLaunchpad(); refresh() }
    @objc private func groupSystemUtilities() { app.groupSystemUtilities(); refresh() }
    @objc private func openDataFolder() { NSWorkspace.shared.activateFileViewerSelecting([app.dataDirectory]) }
    @objc private func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") { NSWorkspace.shared.open(url) }
    }

    @objc private func resetHotKey() {
        if recorder != nil { stopRecording() }
        apply(hotKey: .optionSpace)
    }

    // MARK: Gravar atalho

    @objc private func toggleRecording() {
        if recorder != nil { stopRecording(); return }
        shortcutButton.title = "Pressione o novo atalho…"
        recorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.handleRecorded(event) }
            return nil
        }
    }

    private func stopRecording() {
        if let recorder { NSEvent.removeMonitor(recorder) }
        recorder = nil
        refresh()
    }

    private func handleRecorded(_ event: NSEvent) {
        if event.keyCode == 53 { stopRecording(); return }
        var mods: UInt32 = 0
        let f = event.modifierFlags
        if f.contains(.command) { mods |= HotKeySpec.cmd }
        if f.contains(.option) { mods |= HotKeySpec.option }
        if f.contains(.control) { mods |= HotKeySpec.control }
        if f.contains(.shift) { mods |= HotKeySpec.shift }
        guard mods != 0 else { NSSound.beep(); return }
        if let recorder { NSEvent.removeMonitor(recorder) }
        recorder = nil
        apply(hotKey: HotKeySpec(keyCode: UInt32(event.keyCode), modifiers: mods))
    }

    private func apply(hotKey spec: HotKeySpec) {
        let previous = app.activeHotKey
        if let failure = app.registerHotKey(spec) {
            _ = app.registerHotKey(previous)
            refresh()
            statusLabel.stringValue = "\(spec.displayString) não está disponível (\(failure.message)). Mantido \(previous.displayString)."
            statusLabel.textColor = .systemOrange
            return
        }
        app.settings.hotKey = spec
        app.saveSettings()
        app.statusController.refreshAppearance()
        refresh()
    }

    func windowWillClose(_ notification: Notification) { if recorder != nil { stopRecording() } }
}
