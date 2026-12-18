import AppKit
import SwiftUI
import Observation
import QuartzCore
import LaunchPadCore

/// Hospeda o SwiftUI sem capturar o mouse: todos os eventos chegam à view raiz, que usa a geometria do Core.
final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// View raiz do launcher (coordenadas com y para baixo). Recebe mouse, rolagem, botões laterais e teclado e os traduz
/// em chamadas ao `LauncherModel`; o desenho é todo do SwiftUI.
@MainActor
final class LauncherRootNSView: NSView, NSDraggingSource {
    let model: LauncherModel
    let actions: AppActions
    private let hosting: PassthroughHostingView<LauncherRootView>
    let searchBar: SearchBarView
    private let renameField = NSTextField()
    /// "Concluir" ao lado da busca enquanto o modo editar está ligado.
    let doneButton = NSButton(title: "Concluir", target: nil, action: nil)
    private var doneBar = NSView()
    /// Barra de ações da seleção múltipla (⌘-clique).
    let selectionBar = NSStackView()
    private let selectionCount = NSTextField(labelWithString: "")
    /// Aviso temporário com "Desfazer" depois de ocultar/desagrupar.
    let toast = NSStackView()
    private let toastLabel = NSTextField(labelWithString: "")
    private var toastTimer: Timer?
    /// Mantém a tela ProMotion em 120 Hz enquanto o modo editar exibe ícones tremendo (sem trabalho na thread principal).
    private lazy var menus = ContextMenus(model: model, actions: actions)

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    // estado do mouse
    private enum MouseMode { case idle, pending, panning, dragging }
    private var mode = MouseMode.idle
    private var downPoint = CGPoint.zero
    private var downHit = Hit.background
    private var downModifiers: NSEvent.ModifierFlags = []
    private var longPress: Timer?
    private var wheel = WheelPager()
    private var scrollIsHorizontal: Bool?
    private var scrollAccum = CGSize.zero
    private var ignoreMomentum = false
    private var lastDragEvent: NSEvent?
    private var lastPanX: CGFloat = 0
    /// Alvo para o qual o campo de renomear já foi configurado (evita reconfigurar durante a edição, o que a encerraria).
    private var renameApplied: RenameTarget?
    private var dockHandoffRequested = false
    /// Usado pela autoverificação para desligar o início real de arrasto ao Dock.
    var dockHandoffEnabled = true

    /// Insets (Dock/barra de menus) da tela atual; definidos pelo controlador da janela.
    var insets = GridInsets.zero { didSet { needsLayout = true } }

    init(model: LauncherModel, actions: AppActions) {
        self.model = model
        self.actions = actions
        hosting = PassthroughHostingView(rootView: LauncherRootView(model: model))
        searchBar = SearchBarView(reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
        super.init(frame: NSRect(x: 0, y: 0, width: 1512, height: 982))
        wantsLayer = true

        // O fundo é sempre desenhado pelo próprio launcher (papel de parede preparado ou cor/degradê):
        // nada de material "atrás da janela", que deixava aparecer as pastas e arquivos da mesa.

        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.layer?.isOpaque = false
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        addSubview(hosting)
        addSubview(searchBar)

        renameField.isHidden = true
        renameField.isBordered = false
        renameField.drawsBackground = false
        renameField.focusRingType = .none
        renameField.textColor = .white
        renameField.alignment = .center
        renameField.delegate = self
        renameField.wantsLayer = true
        addSubview(renameField)

        buildOverlays()

        searchBar.onTextChange = { [weak self] text in self?.model.setQuery(text) }
        searchBar.onCommand = { [weak self] sel in self?.handleCommand(sel) ?? false }
        searchBar.onMenu = { [weak self] in self?.showButtonMenu() }

        model.onDockDragRequested = { [weak self] in self?.dockHandoffRequested = true }
        model.onUndoableChange = { [weak self] message in self?.showToast(message) }
        observeModel()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) não usado") }

    // MARK: Layout

    override func layout() {
        super.layout()
        hosting.frame = bounds
        model.setGeometry(size: bounds.size, insets: insets)
        let f = model.metrics.searchBarFrame
        searchBar.frame = NSRect(x: f.minX, y: f.minY, width: GridMetrics.searchBarSize.width + 10 + GridMetrics.searchBarSize.height,
                                 height: GridMetrics.searchBarSize.height)
        layoutOverlays()
        syncRenameField()
    }

    // MARK: Botões sobrepostos (modo editar, seleção, desfazer)

    private func glassButton(_ title: String, action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.isBordered = false
        b.attributedTitle = NSAttributedString(string: title, attributes: [
            .foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 13, weight: .semibold)])
        b.contentTintColor = .white
        b.setAccessibilityLabel(title)
        b.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return b
    }

    /// Cápsula escura de vidro: legível sobre qualquer papel de parede (o launcher é sempre escuro).
    private func pill(_ views: [NSView]) -> NSView {
        let content = NSStackView(views: views)
        content.detachesHiddenViews = false      // a cápsula mede o conteúdo mesmo enquanto ele está oculto
        content.spacing = 16
        content.alignment = .centerY
        content.edgeInsets = NSEdgeInsets(top: 4, left: 16, bottom: 4, right: 16)
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor(white: 0, alpha: 0.45).cgColor
        content.layer?.cornerRadius = 18
        let glass = NSGlassEffectView()
        glass.cornerRadius = 18
        glass.contentView = content
        glass.appearance = NSAppearance(named: .darkAqua)
        return glass
    }

    private func buildOverlays() {
        doneButton.isBordered = false
        doneButton.attributedTitle = NSAttributedString(string: "Concluir", attributes: [
            .foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 13, weight: .semibold)])
        doneButton.heightAnchor.constraint(equalToConstant: 28).isActive = true
        doneButton.target = self
        doneButton.action = #selector(finishEditing)
        doneButton.setAccessibilityLabel("Concluir organização")
        doneBar = NSStackView(views: [pill([doneButton])])     // contêiner: mede a cápsula como as outras barras
        doneBar.isHidden = true
        doneButton.isHidden = false

        selectionCount.font = .systemFont(ofSize: 13, weight: .semibold)
        selectionCount.textColor = .white
        selectionBar.addArrangedSubview(pill([selectionCount, glassButton("Juntar em pasta", action: #selector(groupSelection)),
                                              glassButton("Mover para…", action: #selector(moveSelection(_:))),
                                              glassButton("Ocultar", action: #selector(hideSelection)),
                                              glassButton("Limpar", action: #selector(clearSelection))]))
        selectionBar.isHidden = true

        toastLabel.font = .systemFont(ofSize: 13, weight: .medium)
        toastLabel.textColor = .white
        toast.addArrangedSubview(pill([toastLabel, glassButton("Desfazer", action: #selector(undoFromToast))]))
        toast.isHidden = true
    }

    private func layoutOverlays() {
        let bar = searchBar.frame
        let doneSize = doneBar.fittingSize
        doneBar.frame = NSRect(x: bar.maxX + 10, y: bar.midY - doneSize.height / 2, width: doneSize.width, height: doneSize.height)
        // Seleção: na linha da busca, à direita (depois do Concluir, se visível) — fora da grade.
        let sel = selectionBar.fittingSize
        let afterBar = (doneBar.isHidden ? bar.maxX : doneBar.frame.maxX) + 12
        let selX = afterBar + sel.width <= bounds.width - 16 ? afterBar : max(16, bar.minX - 12 - sel.width)
        selectionBar.frame = NSRect(x: selX, y: bar.midY - sel.height / 2, width: sel.width, height: sel.height)
        // Aviso: abaixo dos pontinhos se couber; senão na linha da busca, à esquerda.
        let t = toast.fittingSize
        let dotsY = model.metrics.dotCenter(0, count: 1).y
        let below = dotsY + 14
        if below + t.height <= bounds.height - insets.bottom - 6 {
            toast.frame = NSRect(x: bounds.midX - t.width / 2, y: below, width: t.width, height: t.height)
        } else {
            toast.frame = NSRect(x: max(16, bar.minX - 12 - t.width), y: bar.midY - t.height / 2, width: t.width, height: t.height)
        }
    }

    private func syncOverlays() {
        doneBar.isHidden = !model.editMode
        setAttached(doneBar, model.editMode)
        let count = model.selectedApps.count
        setAttached(selectionBar, count > 0)
        selectionBar.isHidden = count == 0
        selectionCount.stringValue = count == 1 ? "1 selecionado" : "\(count) selecionados"
        needsLayout = true
    }

    /// O vidro do sistema (NSGlassEffectView) continua desenhado mesmo oculto e transparente:
    /// cápsulas fora de uso saem da hierarquia.
    private func setAttached(_ view: NSView, _ attached: Bool) {
        if attached, view.superview == nil { addSubview(view) }
        if !attached, view.superview != nil { view.removeFromSuperview() }
    }

    func showToast(_ message: String) {
        toastLabel.stringValue = message
        toast.isHidden = false
        toast.alphaValue = 1
        setAttached(toast, true)
        needsLayout = true
        toastTimer?.invalidate()
        toastTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hideToast() }
        }
    }

    func hideToast() {
        toastTimer?.invalidate()
        toastTimer = nil
        toast.isHidden = true
        setAttached(toast, false)
    }

    @objc private func finishEditing() { model.setEditMode(false) }
    @objc private func groupSelection() { model.groupSelectedApps() }
    @objc private func hideSelection() { model.hideSelectedApps() }
    @objc private func clearSelection() { model.clearSelection() }
    @objc private func undoFromToast() { hideToast(); actions.undo() }

    @objc private func moveSelection(_ sender: NSButton) {
        let menu = NSMenu()
        let folders = model.layout.folders.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if folders.isEmpty { menu.add("Nenhuma pasta ainda", nil) }
        for folder in folders { menu.add(folder.name) { [weak self] in self?.model.moveSelectedApps(toFolder: folder.id) } }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    // MARK: Observação do modelo (campos AppKit sobrepostos)

    func shutdown() {
        toastTimer?.invalidate()
        toastTimer = nil
        longPress?.invalidate()
        longPress = nil
    }

    private func observeModel() {
        withObservationTracking {
            _ = model.renaming
            _ = model.openFolder
            _ = model.query
            _ = model.editMode
            _ = model.reduceMotion
            _ = model.selectedApps
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.syncRenameField()
                    self.searchBar.setText(self.model.query)
                    self.syncOverlays()
                    self.observeModel()
                }
            }
        }
    }

    func syncSearchField() { searchBar.setText(model.query) }

    func updateAppearance() {
        if let screen = window?.screen ?? NSScreen.main { model.updateDesktopWallpaper(for: screen) }
        needsDisplay = true
    }

    private func syncRenameField() {
        guard let target = model.renaming else {
            renameApplied = nil
            if !renameField.isHidden {
                renameField.isHidden = true
                window?.makeFirstResponder(searchBar.field)
            }
            return
        }
        var frame = CGRect.zero
        var fontSize: CGFloat = 13
        switch target {
        case .folder:
            guard let g = model.folderGeometry() else { return }
            frame = CGRect(x: g.titleFrame.minX, y: g.titleFrame.minY + 4, width: g.titleFrame.width, height: g.titleFrame.height - 8)
            fontSize = 24
        case .app(let id):
            if let f = model.openFolder, let g = model.folderGeometry(), let pi = model.folderPages.firstIndex(where: { $0.contains(id) }),
               let si = model.folderPages[pi].firstIndex(of: id) {
                let l = g.inner.labelFrame(si)
                frame = CGRect(x: l.minX + g.innerOrigin.x, y: l.minY + g.innerOrigin.y - 1, width: l.width, height: l.height + 2)
                _ = f
            } else if let pos = model.locate(.app(id)) {
                let l = model.metrics.labelFrame(pos.slot)
                frame = CGRect(x: l.minX + model.metrics.pageOriginX(pos.page, offset: model.pageOffset), y: l.minY - 1, width: l.width, height: l.height + 2)
            } else { return }
        }
        renameField.frame = frame
        if renameApplied == target { return }          // já em edição: só reposiciona
        renameApplied = target
        renameField.font = .systemFont(ofSize: fontSize)
        renameField.stringValue = model.renamingText
        renameField.isHidden = false
        renameField.layer?.backgroundColor = NSColor(white: 0, alpha: 0.35).cgColor
        renameField.layer?.cornerRadius = 6
        window?.makeFirstResponder(renameField)
        renameField.currentEditor()?.selectAll(nil)
    }

    // MARK: Mouse

    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    override func mouseDown(with event: NSEvent) {
        let p = point(event)
        if model.renaming != nil { endRename(commit: true); return }
        window?.makeFirstResponder(searchBar.field)
        downPoint = p
        downModifiers = event.modifierFlags
        downHit = model.hit(at: p)
        mode = .pending
        lastDragEvent = nil
        switch downHit {
        case .item(let ref, _, _):
            model.pressed = ref
            if !model.isSearching { armLongPress() }
        case .folderApp(let id, _, _):
            model.pressed = .app(id)
            armLongPress()
        default: break
        }
    }

    private func armLongPress() {
        longPress?.invalidate()
        if model.editMode { return }          // em modo editar o arrasto começa ao mover
        let timer = Timer(timeInterval: 0.35, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.longPressFired() }
        }
        longPress = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /// Segurar o clique em um item entra no modo "tremer" e pega o item (plano 4.4).
    func longPressFired() {
        guard mode == .pending else { return }
        switch downHit {
        case .item(let ref, _, _): beginDrag(ref)
        case .folderApp(let id, _, _): beginDrag(.app(id))
        default: break
        }
    }

    private func beginDrag(_ ref: ItemRef) {
        longPress?.invalidate()
        model.pressed = nil
        model.beginDrag(ref, at: downPoint)
        mode = model.drag != nil ? .dragging : .idle
    }

    override func mouseDragged(with event: NSEvent) {
        let p = point(event)
        lastDragEvent = event
        switch mode {
        case .dragging:
            model.updateDrag(to: p)
            if dockHandoffRequested { dockHandoffRequested = false; if dockHandoffEnabled { startDockDrag(event) } }
        case .pending:
            guard hypot(p.x - downPoint.x, p.y - downPoint.y) > 4 else { return }
            longPress?.invalidate()
            model.pressed = nil
            switch downHit {
            // O gesto que começa num ícone pertence ao ícone. Não cancelar a pressão
            // para paginar se o mouse se move antes de o timer disparar.
            case .item(let ref, _, _) where !model.isSearching:
                beginDrag(ref)
                model.updateDrag(to: p)
            case .folderApp(let id, _, _):
                beginDrag(.app(id))
                model.updateDrag(to: p)
            case .background, .dot:
                if model.openFolder == nil && model.settings.navigationMode == .paged {
                    mode = .panning
                    model.panBegan()
                    lastPanX = downPoint.x
                    model.panChanged(deltaX: p.x - lastPanX)
                    lastPanX = p.x
                }
            default: break
            }
        case .panning:
            model.panChanged(deltaX: p.x - lastPanX)
            lastPanX = p.x
        case .idle: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        let p = point(event)
        longPress?.invalidate()
        model.pressed = nil
        defer { mode = .idle }
        switch mode {
        case .dragging:
            model.endDrag(at: p)
        case .panning:
            model.panEnded()
        case .pending:
            click(at: p, hit: downHit, modifiers: downModifiers)
        case .idle: break
        }
    }

    /// Clique no (–) de um app no modo editar.
    private func badgeTarget(at p: CGPoint) -> UUID? {
        guard model.editMode, model.openFolder == nil, !model.isSearching, model.displayPages.indices.contains(model.currentPage) else { return nil }
        for (slot, value) in model.displayPages[model.currentPage].enumerated() {
            guard case .app(let id)? = ItemRef(value) else { continue }
            if model.editBadgeRect(page: model.currentPage, slot: slot).contains(p) { return id }
        }
        return nil
    }

    private func click(at p: CGPoint, hit: Hit, modifiers: NSEvent.ModifierFlags = []) {
        if let id = badgeTarget(at: p) { model.setHidden(true, appID: id); return }
        switch hit {
        case .item(let ref, let page, let slot):
            if modifiers.contains(.command), case .app(let id) = ref {
                model.toggleSelection(id)
                return
            }
            if !model.selectedApps.isEmpty { model.clearSelection() }
            if model.editMode {
                if case .folder = ref { model.activate(ref, page: page, slot: slot) }   // pasta abre mesmo em modo editar
                return
            }
            model.activate(ref, page: page, slot: slot)
        case .folderApp(let id, _, _):
            if !model.editMode { model.launch(id) }
        case .dot(let i):
            model.goToPage(i)
        case .folderTitle:
            if let f = model.openFolder { model.beginRename(.folder(f.id)) }
        case .folderPanel:
            break
        case .background:
            if model.openFolder != nil { model.closeFolder(); return }
            if model.editMode { model.setEditMode(false); return }
            if model.settings.closeOnEmptyClick { actions.hideLauncher() }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let p = point(event)
        if model.renaming != nil { endRename(commit: true) }
        guard let menu = menus.menu(for: model.hit(at: p)) else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    override func otherMouseDown(with event: NSEvent) {
        // botões laterais: 3 = voltar, 4 = avançar (B4)
        switch event.buttonNumber {
        case 3: stepPage(-1)
        case 4: stepPage(1)
        default: super.otherMouseDown(with: event)
        }
    }

    private func stepPage(_ delta: Int) {
        if model.openFolder != nil { model.pageStepHighlight(delta); return }
        model.goToPage(model.currentPage + delta)
    }

    private func showButtonMenu() {
        let menu = menus.buttonMenu()
        let b = searchBar.frame
        menu.popUp(positioning: nil, at: NSPoint(x: b.maxX - GridMetrics.searchBarSize.height, y: b.maxY + 4), in: self)
    }

    // MARK: Rolagem (B3, B6)

    override func scrollWheel(with event: NSEvent) {
        if model.settings.navigationMode == .vertical, model.openFolder == nil {
            let delta = event.hasPreciseScrollingDeltas ? -event.scrollingDeltaY : -event.deltaY * 18
            model.scrollVertically(delta: delta)
            return
        }
        if model.openFolder != nil {
            let d = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
            let delta = event.hasPreciseScrollingDeltas ? -d / 40 : -d
            let step = wheel.feed(delta: delta, now: event.timestamp)
            if step != 0 { model.pageStepHighlight(step) }
            return
        }
        let hasPhase = event.phase != [] || event.momentumPhase != []
        if hasPhase {
            scrollPhased(event)
        } else {
            let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
            let primary = abs(dx) > abs(dy) ? dx : dy
            let delta = event.hasPreciseScrollingDeltas ? -primary / 40 : -(abs(dx) > abs(dy) ? event.deltaX : event.deltaY)
            let step = wheel.feed(delta: delta, now: event.timestamp)
            if step != 0 { model.goToPage(model.currentPage + step) }
        }
    }

    /// Trackpad / Magic Mouse: o deslocamento acompanha o dedo; ao soltar, completa ou volta (limiar ~50%).
    private func scrollPhased(_ event: NSEvent) {
        if event.momentumPhase != [] { return }          // a inércia do sistema é ignorada: a mola própria assume
        switch event.phase {
        case .mayBegin, .began:
            scrollIsHorizontal = nil
            scrollAccum = .zero
        case .changed:
            scrollAccum.width += event.scrollingDeltaX
            scrollAccum.height += event.scrollingDeltaY
            if scrollIsHorizontal == nil, hypot(scrollAccum.width, scrollAccum.height) > 3 {
                scrollIsHorizontal = abs(scrollAccum.width) >= abs(scrollAccum.height)
                if scrollIsHorizontal == true { model.panBegan() }
            }
            if scrollIsHorizontal == true {
                if !model.isPanning { model.panBegan() }
                model.panChanged(deltaX: event.scrollingDeltaX)
            }
        case .ended, .cancelled:
            if model.isPanning { model.panEnded() }
            scrollIsHorizontal = nil
        default: break
        }
    }

    // MARK: Teclado (C1–C5)

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard modifiers == .command else { return false }
        if event.keyCode == 6, model.renaming == nil, model.query.isEmpty {     // ⌘Z
            if actions.canUndo() { hideToast(); actions.undo() } else { NSSound.beep() }
            return true
        }
        switch event.keyCode {
        case 123: model.pageStepHighlight(-1); if model.openFolder == nil, model.highlight == nil { model.goToPage(model.currentPage - 1) }; return true
        case 124: model.pageStepHighlight(1); if model.openFolder == nil, model.highlight == nil { model.goToPage(model.currentPage + 1) }; return true
        default: return false
        }
    }

    override func keyDown(with event: NSEvent) {
        // com o campo de busca em foco, as teclas chegam por `handleCommand`; aqui só o que sobrou (ex.: depois de renomear)
        switch event.keyCode {
        case 53: escape()
        case 123: model.moveHighlight(.left)
        case 124: model.moveHighlight(.right)
        case 125: model.moveHighlight(.down)
        case 126: model.moveHighlight(.up)
        case 36, 76: model.activateHighlight()
        default:
            window?.makeFirstResponder(searchBar.field)
            searchBar.field.currentEditor()?.keyDown(with: event)
        }
    }

    /// Comandos do campo de busca (setas, Enter, Esc).
    func handleCommand(_ sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.moveLeft(_:)): model.moveHighlight(.left)
        case #selector(NSResponder.moveRight(_:)): model.moveHighlight(.right)
        case #selector(NSResponder.moveUp(_:)): model.moveHighlight(.up)
        case #selector(NSResponder.moveDown(_:)): model.moveHighlight(.down)
        case #selector(NSResponder.insertNewline(_:)): model.activateHighlight()
        case #selector(NSResponder.cancelOperation(_:)): escape()
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): break
        default: return false
        }
        return true
    }

    func escape() {
        model.escape()
        syncSearchField()
    }

    private func endRename(commit: Bool) {
        guard model.renaming != nil else { return }
        if commit { model.commitRename(renameField.stringValue) } else { model.renaming = nil }
        renameApplied = nil
        renameField.isHidden = true
        window?.makeFirstResponder(searchBar.field)
    }

    // MARK: Arrastar para o Dock (D6)

    private func startDockDrag(_ event: NSEvent) {
        guard let d = model.drag, case .app(let id) = d.item, let app = model.layout.apps[id] else { return }
        let url = URL(fileURLWithPath: app.path)
        let size = model.metrics.iconSize
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let image = NSWorkspace.shared.icon(forFile: app.path)
        image.size = NSSize(width: size, height: size)
        let p = d.pointer
        item.setDraggingFrame(NSRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size), contents: image)
        model.cancelDrag()
        mode = .idle
        beginDraggingSession(with: [item], event: event, source: self)
    }

    nonisolated func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .generic, .link]
    }
}

// MARK: - Renomear no lugar (D8, E4)

extension LauncherRootNSView: NSTextFieldDelegate {
    func controlTextDidEndEditing(_ obj: Notification) {
        guard (obj.object as? NSTextField) === renameField, model.renaming != nil else { return }
        // Enter confirma; perder o foco também confirma
        endRename(commit: true)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === renameField else { return false }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            endRename(commit: false)
            return true
        }
        return false
    }
}
