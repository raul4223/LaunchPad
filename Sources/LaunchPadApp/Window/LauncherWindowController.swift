import AppKit
import LaunchPadCore

/// Painel em tela cheia (F1): `NSPanel` sem borda cobrindo `screen.frame`, criado uma vez e reaproveitado.
final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        isFloatingPanel = false
        // logo abaixo do Dock: o Dock continua visível por cima, como no Launchpad clássico (a validar visualmente)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }
}

@MainActor
final class LauncherWindowController {
    let panel = LauncherPanel()
    let root: LauncherRootNSView
    let model: LauncherModel
    private(set) var isVisible = false
    private var isHiding = false
    private var shownAt: TimeInterval = 0
    private var resignObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var pageKeyMonitor: Any?
    private var previousPresentationOptions: NSApplication.PresentationOptions?
    private var lastHiddenPage = 0
    private var lastHiddenAt = Date.distantPast

    init(model: LauncherModel, actions: AppActions) {
        self.model = model
        root = LauncherRootNSView(model: model, actions: actions)
        panel.contentView = root
        model.onRequestHide = { [weak self] in self?.hide() }

        // O campo de busca captura ⌘←/⌘→ como movimento de cursor. Um monitor
        // local trata o comando antes do NSTextField quando o launcher está ativo.
        pageKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  self.isVisible,
                  self.panel.isKeyWindow,
                  self.model.renaming == nil,
                  event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
                  event.keyCode == 123 || event.keyCode == 124 else { return event }
            MainActor.assumeIsolated {
                self.model.pageStepHighlight(event.keyCode == 123 ? -1 : 1)
            }
            return nil
        }

        // perder o foco (clicar em outro app, Mission Control…) fecha o launcher
        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isVisible, ProcessInfo.processInfo.systemUptime - self.shownAt > 0.4 else { return }
                self.hide(animated: false)
            }
        }
        // mudou a configuração de telas: recalcula a geometria (F6)
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isVisible, let screen = self.panel.screen ?? NSScreen.main else { return }
                self.place(on: screen)
            }
        }
    }

    static func insets(for screen: NSScreen) -> GridInsets {
        let f = screen.frame, v = screen.visibleFrame
        return GridInsets(top: f.maxY - v.maxY, left: v.minX - f.minX, bottom: v.minY - f.minY, right: f.maxX - v.maxX)
    }

    /// Tela do cursor (padrão enquanto o ajuste "Exibir em" não existe).
    static func targetScreen(choice: LauncherScreenChoice = .cursor) -> NSScreen? {
        switch choice {
        case .main: return NSScreen.main
        case .active: return NSApp.keyWindow?.screen ?? NSScreen.main
        case .dock:
            return NSScreen.screens.max { visibleLoss($0) < visibleLoss($1) } ?? NSScreen.main
        case .cursor: break
        }
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    }

    private static func visibleLoss(_ screen: NSScreen) -> CGFloat {
        let frame = screen.frame, visible = screen.visibleFrame
        return frame.width * frame.height - visible.width * visible.height
    }

    private func place(on screen: NSScreen) {
        if model.settings.displayMode == .fullscreen {
            panel.styleMask = [.borderless]
            panel.title = ""
            panel.hasShadow = false
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
            panel.setFrame(screen.frame, display: false)
            root.insets = Self.insets(for: screen)
        } else {
            panel.styleMask = [.titled, .closable, .resizable]
            panel.title = "LaunchPad"
            panel.hasShadow = true
            panel.level = .floating
            let rect = NSRect(x: 0, y: 0, width: 960, height: 640)
            panel.setFrame(rect, display: false)
            panel.center()
            root.insets = .zero
        }
        model.updateDesktopWallpaper(for: screen)
        root.layoutSubtreeIfNeeded()
    }

    func toggle() { isVisible && !isHiding ? hide() : show() }

    func show(on screen: NSScreen? = nil) {
        let started = ProcessInfo.processInfo.systemUptime
        guard !isVisible || isHiding else { return }
        guard let screen = screen ?? Self.targetScreen(choice: model.settings.screenChoice) else { return }
        isHiding = false
        place(on: screen)
        let previousPage: Int
        switch model.settings.rememberPosition {
        case .alwaysFirst: previousPage = 0
        case .resume: previousPage = lastHiddenPage
        case .timeout: previousPage = Date().timeIntervalSince(lastHiddenAt) <= Double(model.settings.rememberTimeoutSeconds) ? lastHiddenPage : 0
        }
        model.prepareForShow(initialPage: previousPage)
        let prepared = ProcessInfo.processInfo.systemUptime
        root.syncSearchField()
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate()
        panel.makeFirstResponder(root.searchBar.field)
        isVisible = true
        refreshPresentationOptions()
        shownAt = ProcessInfo.processInfo.systemUptime
        if let diagnosticPath = ProcessInfo.processInfo.environment["LAUNCHPAD_DIAG_FILE"] {
            let text = "prepareMs=\((prepared - started) * 1000)\nwindowOrderedMs=\((shownAt - started) * 1000)\n"
            try? text.write(toFile: diagnosticPath + ".open", atomically: true, encoding: .utf8)
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = model.reduceMotion ? 0.08 : 0.12
            panel.animator().alphaValue = 1
        }
        model.animateIn()
    }

    func hide(animated: Bool = true) {
        guard isVisible, !isHiding else { return }
        model.cancelDrag()
        if !animated {
            finishHide()
            return
        }
        isHiding = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = model.reduceMotion ? 0.1 : 0.18
            panel.animator().alphaValue = 0
        }
        model.animateOut { [weak self] in self?.finishHide() }
    }

    private func finishHide() {
        guard isVisible else { return }
        panel.orderOut(nil)
        panel.alphaValue = 1
        isVisible = false
        isHiding = false
        model.renaming = nil
        model.presentation = 0
        root.hideToast()
        // fechado não treme: o modo editar sai junto (antes seguia animando escondido e gastava CPU)
        model.setEditMode(false)
        model.closeFolder(animated: false)
        if let screen = panel.screen ?? NSScreen.main { model.refreshCapturedWallpaperIfNeeded(for: screen) }
        lastHiddenPage = model.currentPage
        lastHiddenAt = Date()
        restorePresentationOptions()
    }

    func applyDisplayMode() {
        guard let screen = panel.screen ?? Self.targetScreen(choice: model.settings.screenChoice) else { return }
        place(on: screen)
    }

    func refreshPresentationOptions() {
        guard isVisible else { return }
        if model.settings.hideDockWhileVisible {
            if previousPresentationOptions == nil { previousPresentationOptions = NSApp.presentationOptions }
            NSApp.presentationOptions.formUnion([.autoHideDock, .autoHideMenuBar])
        } else {
            restorePresentationOptions()
        }
    }

    private func restorePresentationOptions() {
        if let previousPresentationOptions { NSApp.presentationOptions = previousPresentationOptions }
        previousPresentationOptions = nil
    }

    func shutdown() {
        root.shutdown()
        if let pageKeyMonitor { NSEvent.removeMonitor(pageKeyMonitor) }
        pageKeyMonitor = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    }
}
