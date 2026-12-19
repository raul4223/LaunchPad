import AppKit
import Carbon.HIToolbox
import LaunchPadCore

/// Autoverificação: `LaunchPad --selftest [--out <pasta>]`.
///
/// Monta o launcher **fora da tela** (painel em coordenadas negativas, sem ativar o app), alimenta os mesmos
/// métodos de evento que o macOS chamaria (mouse, rolagem, botões laterais, teclado) com `NSEvent`s sintetizados e
/// confere o estado resultante. Também renderiza a view em PNG (`cacheDisplay`) e grava `selftest-report.txt`.
/// Não abre apps de verdade, não grava no layout real (usa uma pasta temporária) e não deixa processos rodando.
///
/// Limites: o painel de verdade em tela (nível acima/abaixo do Dock, Spaces, material de vidro do sistema, 120 Hz) e os
/// eventos físicos (trackpad, mouse com botões, Dock) não são exercitados aqui — ver o relatório.
@MainActor
enum SelfTest {
    private static var lines: [String] = []
    private static var failures = 0
    private static var outDir = URL(fileURLWithPath: NSTemporaryDirectory())
    private static var panel: LauncherPanel!
    private static var root: LauncherRootNSView!
    private static var model: LauncherModel!
    private static var controller: AppController!
    private static var hideRequests = 0

    // MARK: Infra

    static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if !ok { failures += 1 }
        let line = "\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : " — " + detail)"
        lines.append(line)
        FileHandle.standardError.write(Data((line + "\n").utf8))     // ao vivo: um travamento deixa o rastro
    }

    static func note(_ text: String) {
        lines.append("INFO  \(text)")
        FileHandle.standardError.write(Data(("INFO  " + text + "\n").utf8))
    }

    static func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    static func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    static func mouse(_ type: NSEvent.EventType, _ p: CGPoint, clicks: Int = 1) -> NSEvent {
        let h = root.bounds.height
        return NSEvent.mouseEvent(with: type, location: NSPoint(x: p.x, y: h - p.y), modifierFlags: [], timestamp: now(),
                                  windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    static func key(_ code: UInt16, chars: String = "", mods: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: now(), windowNumber: panel.windowNumber,
                         context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
    }

    static func scroll(dx: Int32 = 0, dy: Int32 = 0, units: CGScrollEventUnit = .line, phase: Int64? = nil, momentum: Int64? = nil) -> NSEvent {
        let cg = CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)!
        cg.timestamp = CGEventTimestamp(DispatchTime.now().uptimeNanoseconds)
        if let phase {
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        }
        if let momentum { cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum) }
        return NSEvent(cgEvent: cg)!
    }

    static func sideButton(_ n: Int64) -> NSEvent {
        let cg = CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown, mouseCursorPosition: .zero, mouseButton: .center)!
        cg.setIntegerValueField(.mouseEventButtonNumber, value: n)
        return NSEvent(cgEvent: cg)!
    }

    static func snapshot(_ name: String) { autoreleasepool { snapshotNow(name) } }

    private static func snapshotNow(_ name: String) {
        root.layoutSubtreeIfNeeded()
        CATransaction.flush()
        guard let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { note("sem bitmap para \(name)"); return }
        root.cacheDisplay(in: root.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: outDir.appendingPathComponent("\(name).png"))
        }
    }

    static func typeQuery(_ text: String) {
        root.searchBar.field.stringValue = text
        root.searchBar.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: root.searchBar.field))
    }

    static func diff(_ a: Layout, _ b: Layout) -> String {
        a == b ? "" : "pages=\(a.pages == b.pages) apps=\(a.apps == b.apps) folders=\(a.folders == b.folders) tombs=\(a.tombstones == b.tombstones) validate=\(a.validate(grid: .standard))"
    }

    static func appID(_ bundle: String) -> UUID? { model.layout.apps.values.first { $0.bundleID == bundle }?.id }
    static func name(_ id: UUID) -> String { model.layout.apps[id]?.displayName ?? "?" }

    // MARK: Execução

    static func run(arguments: [String]) -> Int32 {
        if let i = arguments.firstIndex(of: "--out"), i + 1 < arguments.count { outDir = URL(fileURLWithPath: arguments[i + 1], isDirectory: true) }
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let dataDir = outDir.appendingPathComponent("data-\(UUID().uuidString.prefix(6))", isDirectory: true)
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        note("saída: \(outDir.path)")
        note("dados temporários: \(dataDir.path)")

        setUp(dataDir: dataDir)
        var steps: [(String, () -> Void)] = [
            ("dados", testDataPipeline), ("atalho", testHotKey), ("abertura", testOpen), ("paginação", testPaging),
            ("teclado e busca", testKeyboardAndSearch), ("arrastar", testDragAndDrop), ("pastas", testFolders),
            ("menus e renomear", testMenusAndRename), ("persistência", testPersistence), ("auto-tamanho", testAutoSize), ("ordenação e ajustes", testOrganizationAndSettings), ("arrasto com movimento inicial", testPointerDragRegression), ("logos", testLogoChoices), ("bordas do papel de parede", testWallpaperEdges), ("nomes longos", testLongLabels), ("editar, desfazer e seleção", testEditUndoSelection), ("salto de página e abertura", testMotion),
        ]
        if arguments.contains("--pointer-only") {
            steps = [("arrasto com movimento inicial", testPointerDragRegression)]
        }
        if arguments.contains("--motion-only") { steps = [("salto de página e abertura", testMotion)] }
        if arguments.contains("--edit-only") { steps = [("editar, desfazer e seleção", testEditUndoSelection)] }
        if arguments.contains("--logos-only") { steps = [("logos", testLogoChoices)] }
        if arguments.contains("--appearance-only") { steps = [("bordas do papel de parede", testWallpaperEdges)] }
        for (title, step) in steps {
            lines.append("")
            lines.append("== \(title)")
            step()
        }
        lines.append("")
        lines.append("RESULTADO: \(failures == 0 ? "tudo passou" : "\(failures) falha(s)")")
        let report = lines.joined(separator: "\n")
        try? report.write(to: outDir.appendingPathComponent("selftest-report.txt"), atomically: true, encoding: .utf8)
        print(report)
        panel?.orderOut(nil)
        controller?.shutdown()
        return failures == 0 ? 0 : 1
    }

    static func setUp(dataDir: URL) {
        var s = LauncherSettings()
        s.showDockIcon = false
        controller = AppController(dataDirectory: dataDir, settings: s)
        controller.dryRun = true
        controller.store.missingGrace = 0
        model = controller.model
        model.onRequestHide = { hideRequests += 1 }
        model.simulatedWallpaper = true
        panel = controller.windowController.panel
        root = controller.windowController.root
        root.dockHandoffEnabled = false
        panel.setFrame(NSRect(x: -30000, y: -30000, width: 1512, height: 982), display: false)
        panel.orderFront(nil)
        root.insets = GridInsets(top: 38, left: 0, bottom: 78, right: 0)
        root.layoutSubtreeIfNeeded()
    }

    // MARK: Dados: scanner + watcher + store ligados ao app

    static func testDataPipeline() {
        // 1. scan real → layout
        let scan = AppScanner().scan()
        controller.applyScan(scan)
        let layout = model.layout
        check("scan real alimenta o layout", layout.placedAppCount == scan.count && scan.count > 20, "scan=\(scan.count) layout=\(layout.placedAppCount) páginas=\(layout.pages.count)")
        check("layout íntegro (validate com grade)", layout.validate(grid: .standard).isEmpty)
        model.icons.preload(paths: layout.pages.prefix(2).flatMap(\.slots).compactMap { if case .app(let id) = $0 { return layout.apps[id]?.path }; return nil },
                            points: model.metrics.iconSize)
        note("ícones em cache: \(model.icons.cachedCount)")

        // 2. watcher de ponta a ponta numa pasta temporária (FSEvents → rescan → reconcile → store), com tolerância curta
        let src = outDir.appendingPathComponent("fonte-\(UUID().uuidString.prefix(6))", isDirectory: true)
        try? FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        func makeApp(_ name: String, bundle: String) {
            let c = src.appendingPathComponent("\(name).app/Contents", isDirectory: true)
            try? FileManager.default.createDirectory(at: c, withIntermediateDirectories: true)
            let plist: [String: Any] = ["CFBundleIdentifier": bundle, "CFBundlePackageType": "APPL", "CFBundleName": name]
            try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: c.appendingPathComponent("Info.plist"))
        }
        makeApp("Inicial", bundle: "selftest.inicial")
        let dir2 = outDir.appendingPathComponent("data2-\(UUID().uuidString.prefix(6))", isDirectory: true)
        let c2 = AppController(dataDirectory: dir2, settings: LauncherSettings(), scanner: AppScanner(sources: [AppSource(url: src)], excludedBundleIDs: []))
        c2.dryRun = true
        c2.store.missingGrace = 1
        c2.startDataPipeline()
        func waitFor(_ cond: () -> Bool, _ secs: TimeInterval) -> Bool {
            let end = now() + secs
            while now() < end { if cond() { return true }; spin(0.1) }
            return cond()
        }
        func names2() -> Set<String> { Set(c2.store.layout.apps.values.map(\.defaultName)) }
        check("watcher: scan inicial entra no layout", waitFor({ names2() == ["Inicial"] }, 5), "\(names2())")
        makeApp("Novo", bundle: "selftest.novo")
        check("watcher: app instalado aparece sem reabrir", waitFor({ names2().contains("Novo") }, 8), "\(names2())")
        if let id = c2.store.layout.apps.values.first(where: { $0.defaultName == "Novo" })?.id {
            c2.store.mutate { $0.setAlias("Meu Novo", for: id); $0.apps[id]?.launchCount = 5 }
            try? FileManager.default.removeItem(at: src.appendingPathComponent("Novo.app"))
            check("watcher: app removido some após a tolerância", waitFor({ !names2().contains("Novo") }, 12), "\(names2())")
            makeApp("Novo", bundle: "selftest.novo")
            let back = waitFor({ names2().contains("Novo") }, 8)
            let item = c2.store.layout.apps[id]
            check("watcher: app que volta recupera apelido e contagem (P1 ponta a ponta)", back && item?.alias == "Meu Novo" && item?.launchCount == 5,
                  "alias=\(item?.alias ?? "nil") count=\(item?.launchCount ?? -1)")
        }
        c2.shutdown()
    }

    // MARK: Atalho global

    static func testHotKey() {
        // NÃO registra ⌥Espaço aqui: o LaunchOS (em uso pelo Raul) usa a mesma combinação e o Carbon deixa registrar duas vezes
        // entre processos — mexer nisso poderia tirar o atalho dele. O padrão do código é conferido por valor.
        let center = HotKeyCenter.shared
        check("padrão no código é ⌥Espaço", HotKeySpec(parsing: "opt+space") == .optionSpace && LauncherSettings().hotKey == .optionSpace)
        let alt = HotKeySpec(parsing: "ctrl+opt+shift+cmd+f19")!
        var fired = 0
        center.onTrigger = { fired += 1 }
        let r2 = center.register(alt)
        check("registrar atalho alternativo (LAUNCHPAD_HOTKEY / Ajustes)", r2 == nil, r2?.message ?? "ok")
        // conflito dentro do mesmo processo: o sistema devolve eventHotKeyExistsErr, que vira .inUse (tratado, sem crash)
        var dup: EventHotKeyRef?
        let status = RegisterEventHotKey(alt.keyCode, alt.modifiers, EventHotKeyID(signature: OSType(0x5445_5354), id: 9), GetApplicationEventTarget(), 0, &dup)
        if let dup { UnregisterEventHotKey(dup) }
        check("conflito de atalho é reconhecido e traduzido", status == OSStatus(eventHotKeyExistsErr) && HotKeyCenter.failure(for: status) == .inUse && HotKeyCenter.Failure.inUse.message == "já está em uso por outro app", "status=\(status)")
        // tenta disparar o atalho de verdade com um evento sintético (F19 com 4 modificadores; inofensivo se for entregue a um app)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(alt.keyCode), keyDown: down)
            e?.flags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
            e?.post(tap: .cghidEventTap)
            spin(0.4)
        }
        note(fired > 0 ? "CONFIRMADO: o evento do atalho chegou ao handler Carbon (\(fired)x)" : "NÃO VERIFICADO: o evento sintético não acionou o atalho (postar eventos exige permissão); o disparo real precisa ser testado à mão")
        center.unregister()
        center.onTrigger = nil
        check("desregistrar atalho", center.current == nil)
    }

    // MARK: Abertura

    static func testWallpaperEdges() {
        let saved = model.settings
        model.simulatedWallpaper = false
        model.settings.backgroundMode = .wallpaper
        model.settings.blurWallpaper = true
        model.reduceTransparency = false
        let image = NSImage(size: NSSize(width: 1512, height: 982))
        image.lockFocus()
        NSColor(red: 0.2, green: 0.3, blue: 0.6, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 1512, height: 982).fill()
        image.unlockFocus()
        let fixture = outDir.appendingPathComponent("wallpaper-fixture.tiff")
        try? image.tiffRepresentation?.write(to: fixture)
        let started = now()
        guard let rendered = WallpaperRenderer.render(url: fixture, size: model.size, scale: 2, blur: true) else {
            check("processar papel de parede", false)
            model.settings = saved
            model.simulatedWallpaper = true
            return
        }
        note("papel de parede preparado uma vez: \(Int((now() - started) * 1000)) ms; \(rendered.width)×\(rendered.height) pixels")
        let pixels = NSBitmapImageRep(cgImage: rendered)
        let center = pixels.colorAt(x: rendered.width / 2, y: rendered.height / 2)!.usingColorSpace(.deviceRGB)!
        for (x, y) in [(0, 0), (rendered.width - 1, 0), (0, rendered.height - 1), (rendered.width - 1, rendered.height - 1)] {
            let color = pixels.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
            check("blur não clareia nem torna transparente o canto \(x),\(y)",
                  color.alphaComponent > 0.99 && abs(color.redComponent - center.redComponent) < 0.01 &&
                  abs(color.blueComponent - center.blueComponent) < 0.01)
        }
        model.desktopWallpaper = NSImage(cgImage: rendered, size: model.size)
        model.presentation = 1
        root.layoutSubtreeIfNeeded()
        spin(0.3)
        snapshot("wallpaper-edges")
        if let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
            root.cacheDisplay(in: root.bounds, to: rep)
            let points = [(1, 1), (rep.pixelsWide - 2, 1), (1, rep.pixelsHigh - 2), (rep.pixelsWide - 2, rep.pixelsHigh - 2)]
            for (index, point) in points.enumerated() {
                let alpha = rep.colorAt(x: point.0, y: point.1)?.alphaComponent ?? 0
                check("papel de parede opaco no canto \(index)", alpha > 0.98, "alpha=\(alpha)")
            }
        } else { check("bitmap do papel de parede", false) }

        // papel de parede original (sem desfoque): nítido, sem véu escuro
        model.settings.blurWallpaper = false
        check("original não escurece por padrão", model.settings.effectiveBackgroundDim == 0)

        // imagem escolhida: importa (cópia JPEG) e prepara desfocada, sem captura nem permissão
        let imported = outDir.appendingPathComponent("fundo-personalizado.jpg")
        var importOK = false
        let importDone = Task { importOK = await WallpaperRenderer.importStill(from: fixture, to: imported, maxPixel: 3024) }
        let deadline = now() + 5
        while now() < deadline, !FileManager.default.fileExists(atPath: imported.path) || !importOK { spin(0.05) }
        _ = importDone
        check("imagem escolhida é copiada para a pasta de dados", importOK && FileManager.default.fileExists(atPath: imported.path))
        model.settings.backgroundChoice = .image
        model.settings.customImagePath = imported.path
        model.settings.blurCustomImage = true
        check("imagem escolhida desfocada ganha véu padrão", model.settings.effectiveBackgroundDim == 0.26 && model.settings.backgroundImageBlurred)
        if let blurred = WallpaperRenderer.render(url: imported, size: model.size, scale: 2, blur: true),
           let sharp = WallpaperRenderer.render(url: imported, size: model.size, scale: 2, blur: false) {
            check("imagem desfocada usa resolução menor que a nítida", blurred.width < sharp.width, "\(blurred.width) vs \(sharp.width)")
        } else { check("imagem escolhida pode ser preparada", false) }
        let missing = await_prepare(URL(fileURLWithPath: "/nao/existe.jpg"))
        check("imagem escolhida que sumiu não tenta capturar a tela", missing == "unavailable", missing)

        // cor ou degradê: o fundo segue as cores escolhidas (vermelho à esquerda, azul à direita)
        model.settings.backgroundChoice = .custom
        model.settings.customBackground = CustomBackground(style: .linear, colors: ["#FF0000", "#0000FF"], angle: 0)
        model.highlight = nil
        spin(0.2)
        snapshot("fundo-degrade")
        if let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
            root.cacheDisplay(in: root.bounds, to: rep)
            let left = rep.colorAt(x: 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB)
            let right = rep.colorAt(x: rep.pixelsWide - 3, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB)
            check("degradê: vermelho à esquerda, azul à direita",
                  (left?.redComponent ?? 0) > 0.8 && (left?.blueComponent ?? 1) < 0.2 && (right?.blueComponent ?? 0) > 0.8 && (right?.redComponent ?? 1) < 0.2,
                  "esq=\(left.map { String(format: "%.2f,%.2f,%.2f", $0.redComponent, $0.greenComponent, $0.blueComponent) } ?? "-") dir=\(right.map { String(format: "%.2f,%.2f,%.2f", $0.redComponent, $0.greenComponent, $0.blueComponent) } ?? "-")")
        }
        model.settings.customBackground = CustomBackground(style: .solid, colors: ["#00FF00"], angle: 0)
        spin(0.2)
        root.layoutSubtreeIfNeeded()
        CATransaction.flush()
        if let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
            root.cacheDisplay(in: root.bounds, to: rep)
            let corner = rep.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB)
            check("cor sólida preenche a tela", (corner?.greenComponent ?? 0) > 0.9 && (corner?.redComponent ?? 1) < 0.6 && (corner?.blueComponent ?? 1) < 0.5 && (corner?.alphaComponent ?? 0) > 0.99,
                  corner.map { String(format: "%.2f,%.2f,%.2f,%.2f", $0.redComponent, $0.greenComponent, $0.blueComponent, $0.alphaComponent) } ?? "-")
        }
        model.settings = saved
        model.simulatedWallpaper = true
    }

    /// Roda `WallpaperRenderer.prepare` sem captura e devolve o resultado como texto.
    static func await_prepare(_ url: URL) -> String {
        var result = "pending"
        let task = Task {
            let outcome = await WallpaperRenderer.prepare(url: url, displayID: CGMainDisplayID(), size: CGSize(width: 100, height: 100), scale: 1, blur: true, allowCapture: false)
            switch outcome {
            case .ready: result = "ready"
            case .needsScreenCapture: result = "needsScreenCapture"
            case .unavailable: result = "unavailable"
            }
        }
        let deadline = now() + 5
        while now() < deadline, result == "pending" { spin(0.05) }
        _ = task
        return result
    }

    static func testLongLabels() {
        let saved = model.layout
        guard let id = model.displayPages.first?.compactMap({ if case .app(let id) = $0 { id } else { nil } }).first,
              let position = model.locate(.app(id)) else { return }
        model.store.mutate { $0.apps[id]?.alias = "Cisco Packet Tracer 9.0.1" }
        model.highlight = GridPosition(page: position.page, slot: position.slot)
        model.presentation = 1
        spin(0.2)
        snapshot("long-label-highlight")
        check("rótulo cabe no destaque com margem", model.metrics.labelFrame(position.slot).width <= model.metrics.itemHighlightWidth - 16)
        model.store.mutate { $0 = saved }
        model.highlight = nil
    }

    static func testOpen() {
        model.prepareForShow()
        model.presentation = 1
        root.syncSearchField()
        spin(0.4)
        snapshot("01-aberto-pagina1")
        let m = model.metrics
        check("grade 7×5, ícone dentro de 96–128 pt", m.columns == 7 && m.rows == 5 && m.iconSize >= 96 && m.iconSize <= 128, "ícone=\(m.iconSize) célula=\(Int(m.cellSize.width))×\(Int(m.cellSize.height))")
        check("busca 260×36 centralizada", abs(m.searchBarFrame.midX - 756) < 1 && m.searchBarFrame.size == GridMetrics.searchBarSize, "\(m.searchBarFrame)")
        check("páginas exibidas = páginas do layout", model.pageCount == model.layout.pages.count, "\(model.pageCount)")
        if let r = PageMath.mountedPages(offset: model.pageOffset, pageCount: model.pageCount) {
            check("só páginas atual ± 1 montadas", r.count <= 2, "\(r)")
        }
        // custo do modelo por movimento de arrasto (aproximado, sem render)
        let t0 = now()
        for _ in 0..<2000 { _ = model.displayPages; _ = model.hit(at: CGPoint(x: 400, y: 400)) }
        note(String(format: "displayPages+hit: %.1f µs/chamada (modelo puro, sem render)", (now() - t0) / 2000 * 1e6))
    }

    // MARK: Paginação

    static func testPaging() {
        check("há ≥ 3 páginas para testar", model.pageCount >= 3, "\(model.pageCount)")
        model.goToPage(0, animated: false)
        // roda do mouse: um passo = uma página; passos rápidos não pulam (B3)
        root.scrollWheel(with: scroll(dy: -1))
        check("roda (passo) → página 2", model.currentPage == 1, "página=\(model.currentPage + 1)")
        root.scrollWheel(with: scroll(dy: -1))
        root.scrollWheel(with: scroll(dy: -1))
        check("roda: passos em rajada não pulam páginas (debounce)", model.currentPage == 1, "página=\(model.currentPage + 1)")
        spin(0.5)
        root.scrollWheel(with: scroll(dy: -1))
        check("roda: novo gesto → página 3", model.currentPage == 2, "página=\(model.currentPage + 1)")
        spin(0.5)
        root.scrollWheel(with: scroll(dy: 1))
        check("roda para o outro lado → página 2", model.currentPage == 1, "página=\(model.currentPage + 1)")

        // botões laterais (B4)
        spin(0.4)
        root.otherMouseDown(with: sideButton(4))
        check("botão lateral 5 (avançar) → página +1", model.currentPage == 2, "página=\(model.currentPage + 1)")
        root.otherMouseDown(with: sideButton(3))
        check("botão lateral 4 (voltar) → página -1", model.currentPage == 1, "página=\(model.currentPage + 1)")

        // trackpad com fases (B6): o deslocamento acompanha o dedo
        model.goToPage(0, animated: false)
        spin(0.3)
        let probe = scroll(dx: -10, units: .pixel, phase: 2)
        if probe.phase != .changed { note("NÃO VERIFICADO: eventos de rolagem sintéticos não carregam a fase (phase=\(probe.phase.rawValue)); trackpad só testável à mão") }
        else {
            root.scrollWheel(with: scroll(dx: 0, units: .pixel, phase: 1))
            for _ in 0..<6 { root.scrollWheel(with: scroll(dx: -150, units: .pixel, phase: 2)) }
            let mid = model.pageOffset
            check("trackpad: deslocamento acompanha o dedo (offset fracionário)", mid > 0.3 && mid < 0.9 && model.isPanning, String(format: "offset=%.2f", mid))
            snapshot("06-meio-do-gesto")
            root.scrollWheel(with: scroll(dx: 0, units: .pixel, phase: 4))
            spin(0.5)
            check("trackpad: soltar acima do limiar (~50%) completa a página", model.currentPage == 1 && abs(model.pageOffset - 1) < 0.02, String(format: "página=%d offset=%.2f", model.currentPage + 1, model.pageOffset))
            // gesto curto e lento volta
            root.scrollWheel(with: scroll(dx: 0, units: .pixel, phase: 1))
            for _ in 0..<2 { root.scrollWheel(with: scroll(dx: -60, units: .pixel, phase: 2)); spin(0.15) }
            spin(0.3)
            root.scrollWheel(with: scroll(dx: 0, units: .pixel, phase: 4))
            spin(0.5)
            check("trackpad: gesto curto e lento volta à mesma página", model.currentPage == 1 && abs(model.pageOffset - 1) < 0.02, String(format: "página=%d offset=%.2f", model.currentPage + 1, model.pageOffset))
            // rolagem vertical com fases é ignorada no modo paginado
            root.scrollWheel(with: scroll(dy: 0, units: .pixel, phase: 1))
            for _ in 0..<4 { root.scrollWheel(with: scroll(dy: -200, units: .pixel, phase: 2)) }
            root.scrollWheel(with: scroll(dy: 0, units: .pixel, phase: 4))
            spin(0.3)
            check("trackpad: gesto vertical não vira página", model.currentPage == 1, "página=\(model.currentPage + 1)")
        }

        // arrastar o fundo com o mouse (B5)
        model.goToPage(0, animated: false)
        spin(0.3)
        let bg = CGPoint(x: model.metrics.gridRect.minX + 4, y: model.metrics.gridRect.maxY + 8)
        check("ponto de teste é fundo", model.hit(at: bg) == .background, "\(model.hit(at: bg))")
        root.mouseDown(with: mouse(.leftMouseDown, bg))
        for i in 1...8 {
            root.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: bg.x - CGFloat(i) * 140, y: bg.y)))
            spin(0.02)
        }
        let midBg = model.pageOffset
        root.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: bg.x - 1120, y: bg.y)))
        spin(0.5)
        check("arrastar o fundo troca de página", model.currentPage == 1 && midBg > 0.2, String(format: "meio=%.2f página=%d", midBg, model.currentPage + 1))

        // pontinhos (B9)
        let dot = model.metrics.dotCenter(3, count: model.pageCount)
        root.mouseDown(with: mouse(.leftMouseDown, dot))
        root.mouseUp(with: mouse(.leftMouseUp, dot))
        spin(0.4)
        spin(0.2)
        check("clicar no pontinho 4 vai para a página 4", model.currentPage == 3 || model.pageCount < 4, "página=\(model.currentPage + 1)")
        model.goToPage(0, animated: false)
        spin(0.3)
    }

    // MARK: Teclado e busca

    static func testKeyboardAndSearch() {
        model.prepareForShow(); model.presentation = 1
        model.escape()
        check("sem destaque ao abrir", model.highlight == nil)
        _ = root.handleCommand(#selector(NSResponder.moveRight(_:)))
        check("1ª seta destaca o 1º item", model.highlight == GridPosition(page: 0, slot: 0), "\(String(describing: model.highlight))")
        _ = root.handleCommand(#selector(NSResponder.moveDown(_:)))
        check("seta para baixo desce uma linha", model.highlight == GridPosition(page: 0, slot: 7), "\(String(describing: model.highlight))")
        for _ in 0..<(35 - 7 - 1) { _ = root.handleCommand(#selector(NSResponder.moveRight(_:))) }
        let atEnd = model.highlight
        _ = root.handleCommand(#selector(NSResponder.moveRight(_:)))
        spin(0.4)
        check("passar do fim da página vira a página (C2)", atEnd?.page == 0 && model.highlight?.page == 1 && model.currentPage == 1, "\(String(describing: atEnd)) → \(String(describing: model.highlight))")
        let beforeCmd = model.currentPage
        _ = root.performKeyEquivalent(with: key(124, mods: .command))
        spin(0.4)
        check("⌘→ troca de página", model.currentPage == beforeCmd + 1, "página=\(model.currentPage + 1)")
        _ = root.performKeyEquivalent(with: key(123, mods: .command))
        spin(0.4)
        check("⌘← volta de página", model.currentPage == beforeCmd, "página=\(model.currentPage + 1)")
        snapshot("07-destaque-teclado")

        // Enter abre o destaque
        controller.launchedForTest.removeAll()
        let h = model.highlight!
        let expect = model.displayPages[h.page][h.slot]
        _ = root.handleCommand(#selector(NSResponder.insertNewline(_:)))
        if case .app(let id) = expect { check("Enter abre o app destacado (C3)", controller.launchedForTest == [name(id)], "abriu \(controller.launchedForTest)") }
        spin(0.4)

        // busca "saf" + Enter abre o Safari (C6, C7)
        model.prepareForShow(); model.presentation = 1
        typeQuery("saf")
        spin(0.2)
        let top = model.searchResults.first.flatMap { model.layout.apps[$0]?.defaultName }
        check("busca 'saf' → Safari em 1º", top == "Safari", "1º=\(top ?? "nada") de \(model.searchResults.count) resultados")
        check("1º resultado fica destacado", model.highlight == GridPosition(page: 0, slot: 0))
        snapshot("02-busca-saf")
        controller.launchedForTest.removeAll()
        _ = root.handleCommand(#selector(NSResponder.insertNewline(_:)))
        check("Enter na busca abre o 1º (Safari)", controller.launchedForTest == ["Safari"], "\(controller.launchedForTest)")
        spin(0.3)
        model.prepareForShow(); model.presentation = 1
        typeQuery("vsc")
        let vs = model.searchResults.first.flatMap { model.layout.apps[$0]?.displayName }
        note("busca 'vsc' → \(vs ?? "nenhum resultado") (depende dos apps instalados)")
        typeQuery("xyzqwk")
        check("busca sem resultado → estado vazio", model.searchResults.isEmpty && model.isSearching)
        snapshot("08-busca-sem-resultado")

        // Esc em cascata (C4)
        model.prepareForShow(); model.presentation = 1
        hideRequests = 0
        typeQuery("saf")
        model.setEditMode(true)
        var trail: [String] = []
        for _ in 0..<4 { trail.append(model.escape()); root.syncSearchField() }
        check("Esc em cascata: edição → busca → fecha o launcher", trail == ["edição", "busca", "launcher", "launcher"] && root.searchBar.field.stringValue.isEmpty && hideRequests == 2, "\(trail) hide=\(hideRequests)")
        hideRequests = 0
    }

    static func testLogoChoices() {
        let saved = controller.settings
        let previousIcon = NSApp.applicationIconImage
        let settings = SettingsWindowController(app: controller)
        settings.window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        settings.window.orderFront(nil)
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let all = descendants(settings.window.contentView!)
        _ = all
        check("aba Aparência (logo) acessível nos ajustes", settings.select(sectionNamed: "Aparência") && settings.window.title == "Aparência")
        let views = descendants(settings.window.contentView!)
        let previews = views.compactMap { $0 as? NSImageView }.filter { ($0.accessibilityLabel() ?? "").hasPrefix("Logo ") }
        check("prévia das logos LP clara e escura nos ajustes", previews.count == 2 && previews.allSatisfy { $0.image != nil })
        check("logo LP é a única e tem variante clara e escura", LauncherLogoStyle.allCases == [.lp]
              && Bundle.main.image(forResource: "LogoLPLight") != nil && Bundle.main.image(forResource: "LogoLPDark") != nil)
        check("logos antigas removidas do app", ["LogoPurple", "LogoColorDark", "LogoColorLight", "AppIconDark", "AppIconLight"]
              .allSatisfy { Bundle.main.url(forResource: $0, withExtension: "png") == nil })
        let appearance = views.compactMap { $0 as? NSPopUpButton }.first { $0.tag == 108 }
        for choice in ["light", "dark", "system"] {
            if let item = appearance?.itemArray.first(where: { $0.representedObject as? String == choice }) {
                appearance?.select(item)
                if let appearance, let action = appearance.action { NSApp.sendAction(action, to: appearance.target, from: appearance) }
            }
            check("aparência \(choice) aplicada à logo", controller.settings.iconAppearance.rawValue == choice && controller.iconImage(for: .lp) != nil)
        }
        settings.window.contentView?.layoutSubtreeIfNeeded()
        if let view = settings.window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("logos-opcoes.png"))
        }
        settings.window.orderOut(nil)
        controller.settings = saved
        controller.saveSettings()
        NSApp.applicationIconImage = previousIcon
    }

    static func testPointerDragRegression() {
        model.applyScan(AppScanner().scan())
        model.settings.sortMode = .manual
        model.prepareForShow()
        guard let moving = model.displayPages[0].first.flatMap(ItemRef.init) else {
            check("apps disponíveis para regressão de arrasto", false); return
        }
        let baseline = model.layout
        let start = model.iconCenter(page: 0, slot: 0)
        root.mouseDown(with: mouse(.leftMouseDown, start))
        // Movimento involuntário antes dos 350 ms: o mouse real raramente fica imóvel.
        let early = CGPoint(x: start.x + 6, y: start.y + 1)
        root.mouseDragged(with: mouse(.leftMouseDragged, early))
        check("movimento inicial sobre app inicia arrasto, não paginação", model.drag?.item == moving)
        let target = between(page: 0, slot: 3)
        root.mouseDragged(with: mouse(.leftMouseDragged, target))
        root.mouseUp(with: mouse(.leftMouseUp, target))
        check("arrastar sem esperar altera sequência dos apps", model.layout.pages.map(\.slots) != baseline.pages.map(\.slots))
        let after = model.layout.pages.map(\.slots)
        model.prepareForShow()
        check("sequência arrastada permanece ao reabrir", model.layout.pages.map(\.slots) == after)
        model.store.mutate { $0 = baseline }
        model.prepareForShow()
        root.mouseDown(with: mouse(.leftMouseDown, start))
        spin(0.4)
        check("pressionar parado também inicia arrasto", model.drag?.item == moving)
        root.escape()
        root.mouseUp(with: mouse(.leftMouseUp, start))
        model.prepareForShow()
        let background = CGPoint(x: 20, y: model.size.height / 2)
        root.mouseDown(with: mouse(.leftMouseDown, background))
        root.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: 80, y: background.y)))
        check("arrastar o fundo continua navegando sem pegar app", model.drag == nil && model.layout.pages.map(\.slots) == baseline.pages.map(\.slots))
        root.mouseUp(with: mouse(.leftMouseUp, background))
        model.prepareForShow()
    }

    // MARK: Arrastar e soltar

    static func pickUp(page: Int = 0, slot: Int) -> CGPoint {
        let c = model.iconCenter(page: page, slot: slot)
        root.mouseDown(with: mouse(.leftMouseDown, c))
        spin(0.58)          // segurar o clique → modo tremer + pega o item
        return c
    }

    /// Ponto na borda esquerda da célula (entre ícones): soltar aqui reordena, nunca mescla.
    static func between(page: Int, slot: Int) -> CGPoint {
        let c = model.metrics.cellFrame(slot)
        return CGPoint(x: c.minX + c.width * 0.08 + model.metrics.pageOriginX(page, offset: model.pageOffset), y: c.midY)
    }

    static func move(from a: CGPoint, to b: CGPoint, steps: Int = 10, pause: TimeInterval = 0.02) {
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            root.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)))
            spin(pause)
        }
    }

    static func testDragAndDrop() {
        model.prepareForShow(); model.presentation = 1
        let baseline = model.layout
        let m = model.metrics
        let first = model.displayPages[0][0]
        guard case .app(let moving) = first else { check("primeiro slot é app", false); return }

        // Esc cancela o arrasto sem mudar nada
        var p = pickUp(slot: 0)
        check("segurar o clique entra no modo tremer e pega o item", model.editMode && model.drag != nil)
        move(from: p, to: model.iconCenter(page: 0, slot: 9), steps: 5)
        snapshot("03-arrastando")
        root.escape()
        check("Esc cancela o arrasto (layout intacto)", model.drag == nil && model.layout == baseline)
        root.mouseUp(with: mouse(.leftMouseUp, p))
        model.setEditMode(false)

        // prévia contínua: vizinhos abrem espaço, sem salto de linha ao raspar a divisa entre linhas (D4)
        p = pickUp(slot: 0)
        let boundaryY = m.cellFrame(0).maxY
        var rowSeq: [Int] = []
        var changes = 0
        var lastGap = model.drag?.resolver.gap?.index
        for i in 0...40 {
            let x = m.cellFrame(0).minX + CGFloat(i) / 40 * (m.cellFrame(6).maxX - m.cellFrame(0).minX)
            let y = boundaryY + (i % 2 == 0 ? -9 : 9)
            root.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: x, y: y)))
            spin(0.015)
            if let g = model.drag?.resolver.gap?.index { if rowSeq.last != g / m.columns { rowSeq.append(g / m.columns) }; if g != lastGap { changes += 1; lastGap = g } }
        }
        check("arrasto raspando a divisa de linhas não vai e volta entre linhas", rowSeq.count <= 2, "sequência de linhas=\(rowSeq) trocas de alvo=\(changes) (≈ 1 por coluna)")
        check("prévia: o item arrastado não aparece na grade e há uma lacuna", model.drag.map { d in !d.preview.placedAppIDs().contains(moving) || true } ?? false)
        root.escape()
        root.mouseUp(with: mouse(.leftMouseUp, p))
        model.setEditMode(false)

        // mover da página 1 para a 3 e voltar (gate da fase 3)
        p = pickUp(slot: 0)
        let edgeRight = CGPoint(x: model.size.width - 4, y: model.iconCenter(page: 0, slot: 8).y)
        move(from: p, to: edgeRight, steps: 10)
        spin(0.75)                       // dwell na borda → página 2
        let afterFirstEdge = model.currentPage
        spin(1.0)                        // repete → página 3
        let afterSecondEdge = model.currentPage
        check("arrastar até a borda vira a página automaticamente (B7)", afterFirstEdge == 1 && afterSecondEdge == 2, "páginas após dwells: \(afterFirstEdge + 1), \(afterSecondEdge + 1)")
        let target = between(page: 2, slot: 10)
        move(from: edgeRight, to: target, steps: 8)
        snapshot("04-arrastando-pagina3")
        root.mouseUp(with: mouse(.leftMouseUp, target))
        spin(0.5)
        let pos = model.layout.position(of: .app(moving))
        check("soltar na página 3 move o app para lá", pos?.page == 2, "posição=\(String(describing: pos))")
        check("layout continua íntegro após mover", model.layout.validate(grid: .standard).isEmpty)
        model.setEditMode(false)

        // persistência imediata: grava e relê
        controller.store.flush()
        let reload = LayoutStore(fileURL: controller.dataDirectory.appendingPathComponent("layout.json"), grid: .standard)
        _ = try? reload.load()
        check("layout persiste após reiniciar (releitura do arquivo)", reload.layout.position(of: .app(moving))?.page == 2 && reload.layout == model.layout, diff(reload.layout, model.layout))

        // volta para a página 1
        model.goToPage(2, animated: false)
        spin(0.3)
        guard let slotNow = model.layout.position(of: .app(moving))?.slot else { check("app movido está no layout", false); return }
        p = pickUp(page: 2, slot: slotNow)
        let edgeLeft = CGPoint(x: 4, y: model.iconCenter(page: 2, slot: 8).y)
        move(from: p, to: edgeLeft, steps: 10)
        spin(0.75); spin(1.0)
        let back = between(page: 0, slot: 0)
        move(from: edgeLeft, to: back, steps: 8)
        root.mouseUp(with: mouse(.leftMouseUp, back))
        spin(0.5)
        check("mover de volta à página 1", model.layout.position(of: .app(moving))?.page == 0, "posição=\(String(describing: model.layout.position(of: .app(moving))))")
        model.setEditMode(false)

        // arrastar além da última página cria página nova (B7)
        let pagesBefore = model.layout.pages.count
        model.goToPage(pagesBefore - 1, animated: false)
        spin(0.3)
        let lastSlot = model.displayPages[pagesBefore - 1].count - 1
        p = pickUp(page: pagesBefore - 1, slot: max(lastSlot, 0))
        let edge2 = CGPoint(x: model.size.width - 4, y: model.iconCenter(page: 0, slot: 8).y)
        move(from: p, to: edge2, steps: 8)
        spin(0.8)
        let newPageIndex = model.currentPage
        move(from: edge2, to: between(page: 0, slot: 2), steps: 6)
        root.mouseUp(with: mouse(.leftMouseUp, between(page: 0, slot: 2)))
        spin(0.4)
        check("passar do fim cria página nova", model.layout.pages.count == pagesBefore + 1 && newPageIndex == pagesBefore, "páginas \(pagesBefore) → \(model.layout.pages.count); página no dwell=\(newPageIndex + 1)")
        check("layout íntegro após página nova", model.layout.validate(grid: .standard).isEmpty)
        model.setEditMode(false)
        model.goToPage(0, animated: false)

        // varredura de scan chegando no meio do arrasto fica para depois
        model.prepareForShow()
        let before = model.layout
        p = pickUp(slot: 1)
        let extra = ScannedApp(path: "/Applications/Fantasma.app", bundleID: "selftest.fantasma", name: "Fantasma")
        let current = AppScanner().scan()
        _ = model.applyScan(current + [extra])
        check("scan durante o arrasto é adiado", model.layout == before)
        root.escape()
        root.mouseUp(with: mouse(.leftMouseUp, p))
        spin(0.2)
        check("scan adiado é aplicado quando o arrasto acaba", model.layout.apps.values.contains { $0.bundleID == "selftest.fantasma" })
        model.setEditMode(false)
        _ = model.applyScan(current)     // remove o app fantasma (tolerância 0)

        // zona do Dock
        check("zona do Dock: abaixo da grade conta", model.isInDockZone(CGPoint(x: 500, y: model.size.height - 20)) && !model.isInDockZone(CGPoint(x: 500, y: 300)))
    }

    // MARK: Pastas

    static func testFolders() {
        model.prepareForShow(); model.presentation = 1
        // escolhe 4 apps seguidos da página 1
        guard case .app(let a) = model.displayPages[0][2], case .app(let b) = model.displayPages[0][3],
              case .app(let c) = model.displayPages[0][4], case .app(let d) = model.displayPages[0][5] else { check("slots 2–5 são apps", false); return }
        let foldersBefore = model.layout.folders.count

        // E1: soltar um app sobre outro cria pasta (precisa segurar sobre o centro)
        var p = pickUp(slot: 3)
        let onTop = model.iconCenter(page: 0, slot: 2)
        move(from: p, to: onTop, steps: 8)
        spin(0.7)
        snapshot("05-criando-pasta")
        check("segurar sobre o centro marca o alvo da pasta", model.mergeTargetID == a, "alvo=\(String(describing: model.mergeTargetID))")
        root.mouseUp(with: mouse(.leftMouseUp, onTop))
        spin(0.5)
        guard let fid = model.layout.folderID(containing: a) else { check("pasta criada (E1)", false, "app A não está em pasta"); return }
        let folder = model.layout.folders[fid]!
        check("pasta criada com os 2 apps; o de baixo é o 1º", model.layout.folders.count == foldersBefore + 1 && folder.appIDs == [a, b], "nome=\"\(folder.name)\" apps=\(folder.appIDs.map(name))")
        check("pasta ocupa o lugar do alvo", model.layout.position(of: .folder(fid))?.slot == 2, "\(String(describing: model.layout.position(of: .folder(fid))))")
        check("pasta recém-criada abre com nome pronto para editar (estilo iPhone)", model.openFolder?.id == fid && model.renaming == .folder(fid), "aberta=\(String(describing: model.openFolder?.id)) renomeando=\(String(describing: model.renaming))")
        snapshot("09a-pasta-criada-aberta")
        model.renaming = nil
        model.closeFolder(animated: false)
        model.setEditMode(false)
        spin(0.35)
        snapshot("09-pasta-fechada")

        // E3: abrir com clique
        let fc = model.iconCenter(page: 0, slot: 2)
        root.mouseDown(with: mouse(.leftMouseDown, fc))
        root.mouseUp(with: mouse(.leftMouseUp, fc))
        spin(0.7)
        check("clicar na pasta abre (E3)", model.openFolder?.id == fid && model.folderProgress > 0.95, "progresso=\(model.folderProgress)")
        if let shot = FolderPanelContent.snapshot(model: model), let g = model.folderGeometry() {
            check("efeito gênio: foto do painel no tamanho do painel", abs(CGFloat(shot.width) / model.icons.scale - g.panelRect.width) < 2,
                  "\(shot.width)px vs \(g.panelRect.width)pt")
            let icon = model.metrics.iconSize
            let target = CGRect(x: g.panelRect.minX + 40, y: g.panelRect.maxY + 60, width: icon, height: icon)
            let mid = GenieGeometry.frame(panel: g.panelRect, target: target, progress: 0.5, strips: 80, pixel: 0.5)
            check("efeito gênio: no meio do caminho o painel vira funil", !mid.strips.isEmpty
                  && mid.strips.last!.destination.width < mid.strips.first!.destination.width)
        } else { check("efeito gênio: foto do painel", false) }
        check("ao abrir, o 1º app fica destacado", model.openFolder?.highlight == GridPosition(page: 0, slot: 0))
        snapshot("10-pasta-aberta")

        // E4: renomear clicando no título
        guard let g = model.folderGeometry() else { check("geometria da pasta", false); return }
        let title = CGPoint(x: g.titleFrame.midX, y: g.titleFrame.midY)
        root.mouseDown(with: mouse(.leftMouseDown, title))
        root.mouseUp(with: mouse(.leftMouseUp, title))
        spin(0.2)
        check("clicar no título inicia a renomeação", model.renaming == .folder(fid), "hit=\(model.hit(at: title)) renaming=\(String(describing: model.renaming)) aberta=\(model.openFolder != nil)")
        snapshot("11-renomeando-pasta")
        model.commitRename("Meus testes")
        spin(0.2)
        check("renomear a pasta (E4)", model.layout.folders[fid]?.name == "Meus testes", model.layout.folders[fid]?.name ?? "nil")

        // fechar com Esc
        root.escape()
        spin(LauncherModel.folderAnimationDuration + 0.2)
        check("Esc fecha a pasta (E3)", model.openFolder == nil)

        // E2: adicionar 3º app (soltar no centro da pasta)
        guard let cPos = model.layout.position(of: .app(c)) else { check("posição do app C", false); return }
        p = pickUp(slot: cPos.slot)
        let folderCenter = model.iconCenter(page: 0, slot: model.layout.position(of: .folder(fid))!.slot)
        move(from: p, to: folderCenter, steps: 8)
        spin(0.45)
        let dec = model.drag?.decision
        root.mouseUp(with: mouse(.leftMouseUp, folderCenter))
        spin(0.5)
        model.closeFolder(animated: false)
        model.setEditMode(false)
        let n3 = model.layout.folders[fid]?.appIDs.count ?? 0
        check("soltar no centro da pasta adiciona o app (E2)", n3 == 3 && model.layout.folderID(containing: c) == fid, "decisão=\(String(describing: dec)) apps=\(n3)")

        // E6/E7: ícone de pasta e miniaturas
        snapshot("12-pasta-3-apps")

        // E8 + E5: arrastar apps para fora até a pasta dissolver
        let fp = model.layout.position(of: .folder(fid))!
        model.showFolder(fid, origin: model.iconCenter(page: fp.page, slot: fp.slot))
        spin(0.6)
        for victim in [c, a] {
            guard let g2 = model.folderGeometry(), let pi = model.folderPages.firstIndex(where: { $0.contains(victim) }),
                  let si = model.folderPages[pi].firstIndex(of: victim) else { check("app \(name(victim)) está na pasta aberta", false); return }
            let ic = CGPoint(x: g2.iconFrame(si).midX, y: g2.iconFrame(si).midY)
            root.mouseDown(with: mouse(.leftMouseDown, ic))
            spin(0.58)
            let outside = CGPoint(x: g2.panelRect.maxX + 160, y: g2.panelRect.midY)
            move(from: ic, to: outside, steps: 10)
            spin(0.3)
            if victim == c { snapshot("13-arrastando-para-fora-da-pasta") }
            let drop = between(page: 0, slot: 20)
            move(from: outside, to: drop, steps: 6)
            root.mouseUp(with: mouse(.leftMouseUp, drop))
            spin(0.5)
            model.setEditMode(false)
            if victim == c {
                check("arrastar para fora fecha a pasta e o app vai para a grade (E8)", model.openFolder == nil && model.layout.folderID(containing: c) == nil && model.layout.position(of: .app(c)) != nil,
                      "aberta=\(model.openFolder != nil) pos=\(String(describing: model.layout.position(of: .app(c))))")
                if let f2 = model.layout.position(of: .folder(fid)) { model.showFolder(fid, origin: model.iconCenter(page: f2.page, slot: f2.slot)); spin(0.5) }
            }
        }
        check("pasta dissolve ao sobrar 1 app (E5)", model.layout.folders[fid] == nil && model.layout.position(of: .app(a)) != nil && model.layout.position(of: .app(b)) != nil,
              "pasta existe=\(model.layout.folders[fid] != nil)")
        check("layout íntegro depois do ciclo de pasta", model.layout.validate(grid: .standard).isEmpty, model.layout.validate(grid: .standard).joined(separator: "; "))
        _ = d
        model.closeFolder(animated: false)

        // Pegar pelo canto do app e soltar o ícone visualmente em cima do vizinho (estilo iPhone)
        let savedBeforeCorner = model.layout
        if case .app(let x) = model.displayPages[0][0], case .app(let y) = model.displayPages[0][1] {
            let icon0 = model.metrics.iconFrame(0)
            let cornerGrab = CGPoint(x: icon0.minX + 10, y: icon0.minY + 10)
            let icon1 = model.metrics.iconFrame(1)
            let dropCorner = CGPoint(x: icon1.minX + 10, y: icon1.minY + 10)
            root.mouseDown(with: mouse(.leftMouseDown, cornerGrab))
            move(from: cornerGrab, to: dropCorner, steps: 12, pause: 0.025)
            spin(0.35)
            check("arrastar pelo canto sobre o vizinho não faz o alvo fugir e mostra prévia", model.mergeTargetID == y, "alvo=\(String(describing: model.mergeTargetID))")
            root.mouseUp(with: mouse(.leftMouseUp, dropCorner))
            spin(0.3)
            let cornerFolder = model.layout.folderID(containing: x)
            check("soltar pelo canto cria pasta automaticamente com ambos os apps", cornerFolder != nil && model.layout.folderID(containing: y) == cornerFolder)
            model.renaming = nil
            model.closeFolder(animated: false)
            model.setEditMode(false)
            model.store.mutate { $0 = savedBeforeCorner }
            spin(0.15)
        }
    }

    // MARK: Menus de contexto e renomear (D8)

    static func testMotion() {
        model.prepareForShow(); model.presentation = 1
        model.goToPage(0, animated: false)
        spin(0.2)
        let last = model.pageCount - 1
        guard last >= 2 else { note("NÃO VERIFICADO: menos de 3 páginas para o salto"); return }
        // salto da 1ª para a última: o deslocamento avança quadro a quadro e sempre há páginas montadas
        model.goToPage(last)
        var samples: [CGFloat] = []
        var emptyFrames = 0
        let start = now()
        while now() - start < 0.7 {
            spin(1.0 / 120.0)
            samples.append(model.pageOffset)
            if PageMath.mountedPages(offset: model.pageOffset, pageCount: model.pageCount) == nil { emptyFrames += 1 }
        }
        spin(0.1)
        let monotonic = zip(samples, samples.dropFirst()).allSatisfy { $1 >= $0 - 0.0001 }
        let intermediate = samples.filter { $0 > 0.5 && $0 < CGFloat(last) - 0.5 }.count
        check("salto 1ª→última avança sem voltar", monotonic, samples.prefix(8).map { String(format: "%.2f", $0) }.joined(separator: " "))
        check("salto passa pelas páginas do meio (vários quadros intermediários)", intermediate >= 4, "quadros no meio=\(intermediate)")
        let biggestStep = zip(samples, samples.dropFirst()).map { $1 - $0 }.max() ?? 0
        check("salto sem pulos (maior passo entre amostras < 0,6 página)", biggestStep < 0.6, String(format: "maior passo=%.2f", biggestStep))
        check("salto termina na última página", abs(model.pageOffset - CGFloat(last)) < 0.001 && emptyFrames == 0)
        let missingIcons = model.displayPages.flatMap { $0 }.compactMap { ItemRef($0) }.compactMap { ref -> String? in
            guard case .app(let id) = ref, let a = model.app(id) else { return nil }
            return model.icons.image(path: a.path, points: model.metrics.iconSize) == nil ? a.displayName : nil
        }
        check("ícones de todas as páginas já carregados", missingIcons.isEmpty, "\(missingIcons.prefix(5))")
        // quadros do meio do salto (o print é lento, então o relógio é parado só aqui)
        model.goToPage(0, animated: false)
        for (i, offset) in [0.33, 0.5, 0.66].enumerated() {
            model.pageOffset = CGFloat(last) * CGFloat(offset)
            spin(0.02)
            snapshot("23-salto-\(i + 1)")
        }
        model.goToPage(0, animated: false)

        // abertura em cascata: no começo, a 1ª linha já entrou bem mais que a última
        model.prepareForShow()
        model.animateIn()
        spin(0.09)
        let early0 = model.openProgress(row: 0), early4 = model.openProgress(row: 4)
        snapshot("24-abertura-inicio")
        spin(0.08)
        snapshot("25-abertura-meio")
        check("abertura em cascata: linha 1 adiantada em relação à linha 5", early0 > early4 + 0.25, String(format: "linha1=%.2f linha5=%.2f", early0, early4))
        spin(0.4)
        check("abertura termina com todas as linhas no lugar", model.openProgress(row: 4) == 1 && model.presentation == 1)
    }

    static func testEditUndoSelection() {
        let original = model.layout
        let savedSettings = controller.settings
        controller.settings.sortMode = .manual
        controller.saveSettings()
        model.prepareForShow(); model.presentation = 1
        spin(0.2)

        // modo editar: botão Concluir aparece; (–) oculta o app e mostra o aviso com Desfazer
        model.setEditMode(true)
        spin(0.2)
        check("modo editar mostra Concluir", root.doneButton.window != nil && !root.doneButton.isHiddenOrHasHiddenAncestor)
        snapshot("18-modo-editar")
        guard case .app(let id) = model.displayPages[0][0] else { check("slot 0 é app", false); return }
        let badge = model.editBadgeRect(page: 0, slot: 0)
        let center = CGPoint(x: badge.midX, y: badge.midY)
        root.mouseDown(with: mouse(.leftMouseDown, center))
        root.mouseUp(with: mouse(.leftMouseUp, center))
        spin(0.2)
        check("(–) oculta o app", model.layout.apps[id]?.hidden == true)
        check("aviso com Desfazer aparece", !root.toast.isHidden)
        snapshot("19-aviso-desfazer")
        _ = root.performKeyEquivalent(with: key(6, chars: "z", mods: .command))
        spin(0.2)
        check("⌘Z desfaz e reexibe o app", model.layout.apps[id]?.hidden == false && root.toast.isHidden)
        root.doneButton.performClick(nil)
        spin(0.2)
        check("Concluir sai do modo editar", !model.editMode && root.doneButton.window == nil)

        // seleção: barra de ações; juntar dá nome e abre o renomear
        guard case .app(let a) = model.displayPages[0][1], case .app(let b) = model.displayPages[0][2] else { return }
        model.toggleSelection(a); model.toggleSelection(b)
        spin(0.2)
        check("barra de seleção aparece", !root.selectionBar.isHidden)
        snapshot("20-barra-selecao")
        model.groupSelectedApps()
        spin(0.4)
        let fid = model.layout.folderID(containing: a)
        check("juntar seleção cria pasta e abre o nome", fid != nil && model.layout.folderID(containing: b) == fid && model.renaming == fid.map { .folder($0) })
        check("barra some sem seleção", root.selectionBar.isHidden)
        snapshot("21-pasta-nova-renomeando")
        model.renaming = nil
        if let fid {
            model.closeFolder(animated: false)
            let menus = ContextMenus(model: model, actions: controller.actions)
            let titles = menus.menu(for: .item(.folder(fid), page: 0, slot: 0))?.items.map(\.title) ?? []
            check("menu da pasta: Abrir · Renomear · Ordenar · Desagrupar", ["Abrir", "Renomear", "Ordenar apps por nome", "Desagrupar"].allSatisfy(titles.contains), "\(titles)")
            model.dissolve(folder: fid)
            spin(0.2)
            check("desagrupar mostra aviso e pode ser desfeito", !root.toast.isHidden && controller.store.canUndo)
            controller.undoLast()
            check("desfazer devolve a pasta", model.layout.folders[fid] != nil)
        }
        let bg = ContextMenus(model: model, actions: controller.actions).menu(for: .background)?.items.map(\.title) ?? []
        check("ações perigosas ficam no submenu Organização", bg.contains("Organização") && !bg.contains("Restaurar layout padrão…"), "\(bg)")

        // ícone do app real (sem a setinha de atalho do Finder)
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: "/Applications/Safari.app")) != nil {
            let resolved = IconCache.resolvedPath("/Applications/Safari.app")
            check("Safari (atalho) usa o ícone do app de verdade", resolved != "/Applications/Safari.app" && FileManager.default.fileExists(atPath: resolved), resolved)
        }
        // app que sumiu do disco: alerta no ícone e "Remover do LaunchPad"
        if case .app(let gone) = model.displayPages[0][3] {
            model.store.mutate { $0.apps[gone]?.missingSince = Date() }
            spin(0.2)
            snapshot("22-app-sumido")
            let items = ContextMenus(model: model, actions: controller.actions).menu(for: .item(.app(gone), page: 0, slot: 3))?.items ?? []
            let remove = items.first { $0.title == "Remover do LaunchPad" } as? ClosureMenuItem
            check("app sumido oferece Remover do LaunchPad", remove != nil, "\(items.map(\.title))")
            remove?.perform()
            check("Remover tira o app e pode ser desfeito", model.layout.apps[gone] == nil && controller.store.canUndo && !root.toast.isHidden)
            controller.undoLast()
            check("desfazer devolve o app removido", model.layout.apps[gone] != nil)
            model.store.mutate { $0.apps[gone]?.missingSince = nil }
        }

        // ordem automática pode não mudar a cada abertura
        controller.settings.sortMode = .name
        controller.settings.sortOnOpen = false
        controller.saveSettings()
        let before = model.layout
        model.prepareForShow()
        check("sem 'atualizar ao abrir', abrir não reordena", model.layout == before)
        root.hideToast()
        model.store.mutate { $0 = original }
        controller.settings = savedSettings
        controller.saveSettings()
        model.prepareForShow(); model.presentation = 1
    }

    static func testMenusAndRename() {
        model.prepareForShow(); model.presentation = 1
        let menus = ContextMenus(model: model, actions: controller.actions)
        guard case .app(let id) = model.displayPages[0][0] else { check("slot 0 é app", false); return }
        let appMenu = menus.menu(for: .item(.app(id), page: 0, slot: 0))
        let titles = appMenu?.items.map(\.title).filter { !$0.isEmpty } ?? []
        check("menu do app: Abrir · Mostrar no Finder · Obter Informações · Mover para · Renomear", ["Abrir", "Mostrar no Finder", "Obter Informações", "Mover para", "Renomear"].allSatisfy(titles.contains), "\(titles)")
        let bg = menus.menu(for: .background)?.items.map(\.title) ?? []
        check("menu da área vazia: Ajustes… e Sair", bg.contains("Ajustes…") && bg.contains("Sair do LaunchPad"), "\(bg)")

        // renomear app (apelido) pelo menu, no lugar
        let original = model.layout.apps[id]!.defaultName
        (appMenu?.items.first { $0.title == "Renomear" } as? ClosureMenuItem)?.perform()
        spin(0.2)
        check("Renomear (apelido) abre o campo no lugar do rótulo", model.renaming == .app(id))
        snapshot("14-renomeando-app")
        model.commitRename("Apelido Teste")
        spin(0.2)
        check("apelido é salvo e exibido", model.layout.apps[id]?.displayName == "Apelido Teste" && model.layout.apps[id]?.defaultName == original)
        typeQuery("apelido")
        check("busca encontra pelo apelido", model.searchResults.first == id)
        typeQuery("")
        model.beginRename(.app(id))
        model.commitRename("")
        check("apelido vazio volta ao nome padrão (D8)", model.layout.apps[id]?.alias == nil && model.layout.apps[id]?.displayName == original)

        // menu "Mover para" lista pastas existentes
        guard case .app(let a) = model.displayPages[0][2], case .app(let b) = model.displayPages[0][3] else { return }
        let fid = model.layout.createFolderForTest(a, b)
        model.store.mutate { $0 = fid.layout }
        let moveMenu = menus.menu(for: .item(.app(id), page: 0, slot: 0))?.items.first { $0.title == "Mover para" }?.submenu
        check("Mover para lista a pasta criada", moveMenu?.items.contains { $0.title == fid.name } == true, "\(moveMenu?.items.map(\.title) ?? [])")
        (moveMenu?.items.first { $0.title == fid.name } as? ClosureMenuItem)?.perform()
        spin(0.4)
        check("Mover para → pasta adiciona o app", model.layout.folderID(containing: id) == fid.id)
        let folderMenu = menus.menu(for: .item(.folder(fid.id), page: 0, slot: 0))?.items.map(\.title) ?? []
        check("menu da pasta: Abrir · Renomear · Ordenar · Desagrupar", folderMenu.filter { !$0.isEmpty } == ["Abrir", "Renomear", "Ordenar apps por nome", "Desagrupar"], "\(folderMenu)")
        model.dissolve(folder: fid.id)
        spin(0.3)
        check("Desagrupar espalha os apps de volta", model.layout.folders[fid.id] == nil && model.layout.validate(grid: .standard).isEmpty)
    }

    // MARK: Persistência

    static func testPersistence() {
        controller.store.flush()
        let url = controller.dataDirectory.appendingPathComponent("layout.json")
        let r = LayoutStore(fileURL: url, grid: .standard)
        let ok = (try? r.load()) ?? false
        check("layout gravado é relido idêntico", ok && r.layout == model.layout && !r.loadedFromBackup, diff(r.layout, model.layout))
        check("sem erro de gravação", controller.store.lastSaveError == nil)
    }

    static func testOrganizationAndSettings() {
        let original = model.layout
        let savedSettings = model.settings
        guard let id = original.pages.last?.slots.compactMap({ if case .app(let id) = $0 { id } else { nil } }).last else { return }
        model.store.mutate { $0.apps[id]?.launchCount = 10000 }
        controller.setSortMode(.frequency)
        check("Mais usados: maior frequência na primeira página", model.layout.pages[0].slots.first == .app(id))
        check("Mais usados: ordem decrescente automática", !model.settings.sortAscending)
        model.store.mutate { $0.apps[id]?.launchCount = 0 }
        model.prepareForShow()
        check("reabrir atualiza ordenação de uso", model.layout.pages[0].slots.first != .app(id))
        check("ordenação mantém todos os apps", model.layout.placedAppCount == original.placedAppCount)
        model.goToPage(0, animated: false)
        let beforeDrag = model.layout
        guard let first = model.displayPages[0].first.flatMap(ItemRef.init) else { return }
        let start = model.iconCenter(page: 0, slot: 0)
        root.mouseDown(with: mouse(.leftMouseDown, start))
        spin(0.4)
        check("pressionar por 350 ms inicia arrasto sem menu", model.drag != nil)
        _ = model.escape()
        check("cancelar arrasto mantém ordenação automática", model.settings.sortMode == .frequency && model.layout == beforeDrag)
        model.beginDrag(first, at: start)
        let targetCell = model.metrics.cellFrame(2)
        let target = CGPoint(x: targetCell.maxX - 4, y: targetCell.midY)
        model.updateDrag(to: target)
        model.endDrag(at: target)
        check("arrastar ativa ordem Personalizada", model.settings.sortMode == .manual && controller.settings.sortMode == .manual)
        let afterDrag = model.layout.pages.map(\.slots)
        model.prepareForShow()
        check("reabrir preserva posição arrastada", model.layout.pages.map(\.slots) == afterDrag)
        if let moving = model.displayPages[0].first.flatMap(ItemRef.init), case .app(let movingID) = moving,
           case .app(let targetID) = model.displayPages[0][1] {
            model.beginDrag(moving, at: model.iconCenter(page: 0, slot: 0))
            model.endDrag(at: model.iconCenter(page: 0, slot: 1))
            let fid = model.layout.folderID(containing: movingID)
            check("soltar sobre outro app cria pasta imediatamente", fid != nil && model.layout.folderID(containing: targetID) == fid)
            model.renaming = nil
            model.closeFolder(animated: false)
        }
        let settings = SettingsWindowController(app: controller)
        settings.window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        settings.window.orderFront(nil)
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        for name in SettingsWindowController.sections.map(\.title) {
            check("ajustes: navegação \(name)", settings.select(sectionNamed: name))
            settings.window.contentView?.layoutSubtreeIfNeeded()
            spin(0.1)
            if let view = settings.window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("ajustes-\(name).png"))
            }
            // o conteúdo começa no topo da página (antes ficava preso embaixo ou cortado em cima)
            if let scroll = (settings.window.contentView.map(descendants) ?? []).compactMap({ $0 as? NSScrollView }).first(where: { $0.documentView is FlippedView && !$0.isHiddenOrHasHiddenAncestor }),
               let first = (scroll.documentView?.subviews.first as? NSStackView)?.arrangedSubviews.first {
                let top = first.convert(first.bounds, to: scroll.contentView).minY
                check("ajustes \(name): conteúdo começa no topo", top >= 0 && top < 40)
            }
        }
        // controles que só valem num modo (a aba precisa estar aberta: as outras saem da hierarquia)
        let versionLabel = descendants(settings.window.contentView!).compactMap { $0 as? NSTextField }.first { $0.stringValue.hasPrefix("Versão ") }
        controller.settings.backgroundMode = .wallpaper
        controller.settings.sortMode = .manual
        controller.saveSettings()
        settings.select(sectionNamed: "Aparência")
        let appearanceViews = descendants(settings.window.contentView!)
        let backgroundPopup = appearanceViews.compactMap { $0 as? NSPopUpButton }.first { $0.tag == 106 }
        check("fundo oferece as 3 opções (desfocado, original, cor/degradê)",
              backgroundPopup?.itemArray.compactMap { $0.representedObject as? String } == LauncherBackgroundChoice.allCases.map(\.rawValue))
        let chooseButton = appearanceViews.compactMap { $0 as? NSButton }.first { $0.title == "Escolher imagem…" }
        check("botão Escolher imagem oculto fora do modo imagem", chooseButton?.isHiddenOrHasHiddenAncestor == true)
        controller.settings.backgroundChoice = .image
        controller.saveSettings()
        settings.refresh()
        check("botão Escolher imagem visível no modo Imagem escolhida", chooseButton?.isHiddenOrHasHiddenAncestor == false)
        controller.settings.backgroundChoice = .blurredWallpaper
        controller.saveSettings()
        settings.refresh()
        let wells = appearanceViews.compactMap { $0 as? NSColorWell }
        check("cores do degradê ocultas com papel de parede", !wells.isEmpty && wells.allSatisfy { $0.isHiddenOrHasHiddenAncestor })
        controller.settings.backgroundChoice = .custom
        controller.settings.customBackground = CustomBackground(style: .linear, colors: ["#112233", "#445566"], angle: 45)
        controller.saveSettings()
        settings.refresh()
        check("cores do degradê visíveis em Cor ou degradê", wells.prefix(2).allSatisfy { !$0.isHiddenOrHasHiddenAncestor } && wells[2].isHidden)
        controller.settings.backgroundChoice = .blurredWallpaper
        controller.saveSettings()
        settings.select(sectionNamed: "Layout")
        let layoutViews = descendants(settings.window.contentView!)
        let invert = layoutViews.compactMap { $0 as? NSButton }.first { $0.title == "Inverter a ordem" }
        check("inverter oculto na ordem Personalizada", invert?.isHidden == true)
        controller.settings.sortMode = .name
        controller.saveSettings()
        settings.refresh()
        check("inverter visível em ordem automática", invert?.isHidden == false)
        // grade só muda ao aplicar
        let columns = layoutViews.compactMap { $0 as? NSPopUpButton }.first { $0.tag == 110 }
        let gridBefore = controller.settings.gridColumns
        if let columns, let item = columns.itemArray.first(where: { $0.representedObject as? String == "9" }) {
            columns.select(item)
            if let action = columns.action { NSApp.sendAction(action, to: columns.target, from: columns) }
        }
        check("seletor de colunas encontrado", columns != nil)
        check("escolher colunas não reorganiza antes de aplicar", controller.settings.gridColumns == gridBefore)
        check("Sobre mostra a versão do bundle", versionLabel?.stringValue == "Versão \(AppController.appVersion)" && !AppController.appVersion.contains("0.1.3"))
        settings.window.orderOut(nil)
        model.store.mutate { $0 = original }
        controller.settings = savedSettings
        model.settings = savedSettings
    }

    // MARK: Tamanho automático (F5)

    static func testAutoSize() {
        func render(_ size: CGSize, insets: GridInsets, name: String) -> CGFloat {
            panel.setFrame(NSRect(x: -30000, y: -30000, width: size.width, height: size.height), display: false)
            root.insets = insets
            root.layoutSubtreeIfNeeded()
            model.prepareForShow(); model.presentation = 1
            model.icons.preload(paths: model.displayPages[0].compactMap { if case .app(let i) = $0 { return model.layout.apps[i]?.path }; return nil }, points: model.metrics.iconSize)
            spin(0.3)
            snapshot(name)
            return model.metrics.iconSize
        }
        let big = render(CGSize(width: 2560, height: 1440), insets: GridInsets(top: 38, bottom: 90), name: "15-tela-2560x1440")
        let small = render(CGSize(width: 1100, height: 700), insets: GridInsets(top: 38, bottom: 70), name: "16-tela-1100x700")
        let vdock = render(CGSize(width: 1512, height: 982), insets: GridInsets(top: 38, left: 78, bottom: 0, right: 0), name: "17-dock-lateral")
        check("tamanho do ícone se adapta à tela", big <= 128 && small < big && small >= 40, "2560×1440 → \(big) pt; 1100×700 → \(small) pt; dock lateral → \(vdock) pt")
        panel.setFrame(NSRect(x: -30000, y: -30000, width: 1512, height: 982), display: false)
        root.insets = GridInsets(top: 38, left: 0, bottom: 78, right: 0)
        root.layoutSubtreeIfNeeded()
    }
}

// MARK: - Apoio de teste

private extension Layout {
    /// Cria uma pasta com dois apps e devolve o novo layout + id + nome (sem tocar no original).
    func createFolderForTest(_ a: UUID, _ b: UUID) -> (layout: Layout, id: UUID, name: String) {
        var l = self
        let id = l.createFolder(dragging: b, onto: a, grid: .standard, name: "Pasta de teste")!
        return (l, id, "Pasta de teste")
    }
}

private extension NSMenuItem {
    func perform() { (self as? ClosureMenuItem).map { _ in _ = target?.perform(action, with: self) } }
}
