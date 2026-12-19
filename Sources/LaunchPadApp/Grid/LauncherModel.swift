import AppKit
import QuartzCore
import SwiftUI
import Observation
import LaunchPadCore

/// O que há sob o cursor.
enum Hit: Equatable {
    case item(ItemRef, page: Int, slot: Int)
    case dot(Int)
    case folderApp(UUID, page: Int, slot: Int)
    case folderTitle
    case folderPanel
    case background
}

enum RenameTarget: Equatable {
    case folder(UUID)
    case app(UUID)
}

struct OpenFolderState: Equatable {
    var id: UUID
    /// Centro do ícone da pasta na grade (coordenadas da janela), de onde a animação parte.
    var origin: CGPoint
    var page: Int = 0
    var highlight: GridPosition?
    var selectedApps: Set<UUID> = []
}

/// Geometria do painel de pasta aberta (tudo em coordenadas da janela).
struct FolderGeometry {
    var panelRect: CGRect
    var titleFrame: CGRect
    var inner: GridMetrics          // coordenadas locais ao painel (origem = canto do conteúdo)
    var innerOrigin: CGPoint
    var columns: Int
    var rows: Int

    func cellFrame(_ slot: Int) -> CGRect { inner.cellFrame(slot).offsetBy(dx: innerOrigin.x, dy: innerOrigin.y) }
    func iconFrame(_ slot: Int) -> CGRect { inner.iconFrame(slot).offsetBy(dx: innerOrigin.x, dy: innerOrigin.y) }
}

struct DragState {
    enum Origin: Equatable { case grid, folder(UUID) }
    var item: ItemRef
    var origin: Origin
    /// Layout sem o item arrastado (nada foi gravado: cancelar é só descartar isto).
    var base: Layout
    /// Prévia: base + a lacuna na posição escolhida.
    var preview: Layout
    var pointer: CGPoint
    var grab: CGSize
    var resolver = DropResolver()
    var edge = EdgePager()
    /// Pasta cujo painel está sob o cursor (reordena dentro dela).
    var folderContext: UUID?
    var folderResolver = DropResolver()
    var folderDecision: (page: Int, index: Int)?
    var decision: DropDecision?
}

@MainActor
@Observable
final class LauncherModel {
    // MARK: Dependências
    let store: LayoutStore
    var settings: LauncherSettings
    let icons = IconCache.shared

    // MARK: Geometria
    private(set) var size: CGSize = CGSize(width: 1512, height: 982)
    private(set) var insets: GridInsets = .zero
    private(set) var metrics: GridMetrics

    // MARK: Estado de interface
    var pageOffset: CGFloat = 0
    var verticalScrollOffset: CGFloat = 0
    private(set) var currentPage = 0
    private(set) var query = ""
    private(set) var searchResults: [UUID] = []
    var highlight: GridPosition?
    var selectedApps: Set<UUID> = []
    var editMode = false
    private(set) var openFolder: OpenFolderState?
    /// 0 → 1 enquanto a pasta abre/fecha (animação de escala a partir do ícone).
    var folderProgress: CGFloat = 0
    /// Foto do painel da pasta para o efeito gênio (feita ao abrir e ao fechar).
    var folderSnapshot: CGImage?
    /// A pasta está encolhendo para o ícone: cliques já vão para a grade (não se perdem durante a animação).
    private(set) var isClosingFolder = false
    /// Pasta aberta e não encolhendo (a grade fica desfocada e não rola).
    var folderIsShown: Bool { openFolder != nil && !isClosingFolder }
    var drag: DragState?
    /// Propriedades estreitas observadas pela grade: evitam invalidar todas as células quando só o ponteiro muda.
    private(set) var dragItem: ItemRef?
    private(set) var mergeTargetID: UUID?
    private(set) var dragPreviewLayout: Layout?
    var renaming: RenameTarget?
    var pressed: ItemRef?
    var launchingID: UUID?
    /// 0 = escondido (escala 1,15 + transparente), 1 = visível.
    var presentation: CGFloat = 0
    /// `true` enquanto o launcher abre (a grade entra em cascata); ao fechar, tudo sai junto.
    var isOpening = false
    var reduceMotion = false
    var reduceTransparency = false
    /// Para renderização fora da tela (autoverificação): troca o material do sistema por um fundo simulado.
    var simulatedWallpaper = false
    /// Papel de parede do monitor atual, carregado pelo NSWorkspace ao preparar o painel.
    var desktopWallpaper: NSImage?
    enum WallpaperStatus: Equatable { case unknown, ready, needsScreenCapture, unavailable }
    /// Estado da preparação do papel de parede (os Ajustes mostram um aviso quando falta permissão).
    var wallpaperStatus = WallpaperStatus.unknown
    @ObservationIgnored private(set) var wallpaperSource: WallpaperSourceKind?
    private(set) var isPanning = false

    // MARK: Ações ligadas pelo controlador
    var onLaunch: ((AppItem) -> Void)?
    var onManualOrganization: (() -> Void)?
    var onRequestHide: (() -> Void)?
    var onDockDragRequested: (() -> Void)?
    /// Alteração grande que pode ser desfeita (o launcher mostra um aviso com "Desfazer").
    var onUndoableChange: ((String) -> Void)?

    @ObservationIgnored private var panSamples: [(t: TimeInterval, offset: CGFloat)] = []
    @ObservationIgnored private var dragTimer: Timer?
    @ObservationIgnored private var pageTimer: Timer?
    @ObservationIgnored private var presentationTimer: Timer?
    @ObservationIgnored private var pendingScan: [ScannedApp]?
    @ObservationIgnored private var closeFolderTask: Task<Void, Never>?
    private static let desktopWallpaperCache: NSCache<NSString, PreparedWallpaper> = {
        let cache = NSCache<NSString, PreparedWallpaper>()
        cache.countLimit = 4      // poucas telas/variações; cada imagem Retina tem ~24 MB
        return cache
    }()
    @ObservationIgnored private var wallpaperRequest: String?
    @ObservationIgnored private var wallpaperTask: Task<Void, Never>?

    init(store: LayoutStore, settings: LauncherSettings = LauncherSettings()) {
        self.store = store
        self.settings = settings
        metrics = GridMetrics(container: CGSize(width: 1512, height: 982), grid: settings.grid)
    }

    // MARK: - Geometria

    var grid: GridSpec { settings.grid }
    var layout: Layout { store.layout }

    func setGeometry(size: CGSize, insets: GridInsets) {
        guard size != self.size || insets != self.insets || metrics.columns != grid.columns || metrics.rows != grid.rows else { return }
        self.size = size
        self.insets = insets
        metrics = GridMetrics(container: size, grid: grid, insets: insets)
        syncIconPrefetch()
    }

    /// Prepara o papel de parede da tela (em segundo plano, com cache). `force` refaz a captura, usado ao fechar
    /// o launcher quando a imagem veio da captura da janela do papel de parede (papéis de parede em vídeo mudam).
    func updateDesktopWallpaper(for screen: NSScreen, force: Bool = false) {
        guard settings.usesImageBackground else { return }
        let chosenImage = settings.backgroundMode == .image
        let url: URL? = chosenImage
            ? settings.customImagePath.map { URL(fileURLWithPath: $0) }
            : NSWorkspace.shared.desktopImageURL(for: screen)
        let size = screen.frame.size
        let scale = screen.backingScaleFactor
        let blur = settings.backgroundImageBlurred
        let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        let modified = url.flatMap { (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 } ?? 0
        let key = "\(chosenImage ? "img" : "wp")|\(url?.path ?? "-")|\(modified)|\(size)|\(scale)|\(blur)|\(displayID)"
        // Sem permissão de captura, só tenta de novo quando ela for concedida (antes repetia a cada abertura).
        let captureGranted = CGPreflightScreenCaptureAccess()
        if !force, wallpaperRequest == key, !(wallpaperStatus == .needsScreenCapture && captureGranted) { return }
        wallpaperRequest = key
        if !force, let cached = Self.desktopWallpaperCache.object(forKey: key as NSString) {
            desktopWallpaper = cached.image
            wallpaperSource = cached.kind
            wallpaperStatus = .ready
            return
        }
        wallpaperTask?.cancel()
        wallpaperTask = Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                await WallpaperRenderer.prepare(url: url, displayID: displayID, size: size, scale: scale, blur: blur, allowCapture: !chosenImage)
            }.value
            guard !Task.isCancelled, let self, self.wallpaperRequest == key else { return }
            switch outcome {
            case .ready(let image, let kind):
                let prepared = NSImage(cgImage: image, size: size)
                Self.desktopWallpaperCache.setObject(PreparedWallpaper(image: prepared, kind: kind), forKey: key as NSString)
                self.desktopWallpaper = prepared
                self.wallpaperSource = kind
                self.wallpaperStatus = .ready
            case .needsScreenCapture:
                if !force { self.desktopWallpaper = nil }
                self.wallpaperStatus = .needsScreenCapture
            case .unavailable:
                if !force { self.desktopWallpaper = nil }
                self.wallpaperStatus = .unavailable
            }
        }
    }

    /// Ao fechar: um papel de parede capturado (vídeo de outro app) é recapturado para a próxima abertura.
    func refreshCapturedWallpaperIfNeeded(for screen: NSScreen) {
        guard settings.backgroundMode == .wallpaper, wallpaperSource == .capture else { return }   // imagem escolhida nunca é capturada
        updateDesktopWallpaper(for: screen, force: true)
    }

    /// Pede ao cache os ícones das páginas montadas (atual ± 1).
    func syncIconPrefetch() {
        let pages = displayPages
        if settings.navigationMode == .vertical, let page = pages.first {
            for i in visibleVerticalSlotRange(in: page) { prefetch(page[i]) }
            return
        }
        guard let range = PageMath.mountedPages(offset: CGFloat(currentPage), pageCount: pages.count) else { return }
        for p in range {
            for slot in pages[p] { prefetch(slot) }
        }
        // depois as demais páginas: num salto longo as do meio passam pela tela e não podem estar vazias
        for p in pages.indices where !range.contains(p) {
            for slot in pages[p] { prefetch(slot) }
        }
    }

    private func prefetch(_ slot: Slot) {
        switch slot {
        case .app(let id): if let a = layout.apps[id] { _ = icons.image(path: a.path, points: metrics.iconSize) }
        case .folder(let fid):
            for id in (layout.folders[fid]?.appIDs ?? []).prefix(9) {
                if let a = layout.apps[id] { _ = icons.image(path: a.path, points: metrics.iconSize * 0.22) }
            }
        case .empty: break
        }
    }

    // MARK: - Páginas exibidas

    var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var displayPages: [[Slot]] {
        if isSearching {
            let slots = searchResults.map { Slot.app($0) }
            guard !slots.isEmpty else { return [[]] }
            if settings.navigationMode == .vertical { return [slots] }
            let cap = metrics.capacity
            return stride(from: 0, to: slots.count, by: cap).map { Array(slots[$0 ..< min($0 + cap, slots.count)]) }
        }
        let source = dragPreviewLayout ?? layout
        if settings.navigationMode == .vertical { return [source.pages.flatMap(\.slots)] }
        var pages = source.pages.map(\.slots)
        if dragItem != nil, (pages.last.map { $0.contains { $0 != .empty } } ?? true) { pages.append([]) }   // página nova disponível (B7)
        return pages.isEmpty ? [[]] : pages
    }

    var pageCount: Int { settings.navigationMode == .vertical ? 1 : displayPages.count }

    var verticalContentHeight: CGFloat {
        let count = displayPages.first?.count ?? 0
        let rows = Int(ceil(Double(max(count, 1)) / Double(max(metrics.columns, 1))))
        return max(size.height, metrics.gridRect.minY + CGFloat(rows) * metrics.cellSize.height + metrics.bottomBarHeight)
    }

    func scrollVertically(delta: CGFloat) {
        guard settings.navigationMode == .vertical else { return }
        verticalScrollOffset = min(max(verticalScrollOffset + delta, 0), max(verticalContentHeight - size.height, 0))
        syncIconPrefetch()
    }

    private func contentPoint(_ point: CGPoint) -> CGPoint {
        openFolder == nil && settings.navigationMode == .vertical
            ? CGPoint(x: point.x, y: point.y + verticalScrollOffset)
            : point
    }

    func visibleVerticalSlotRange(in slots: [Slot]) -> Range<Int> {
        guard settings.navigationMode == .vertical else { return slots.indices }
        let firstRow = max(0, Int(verticalScrollOffset / max(metrics.cellSize.height, 1)) - 1)
        let rows = metrics.rows + 2
        let start = min(slots.count, firstRow * metrics.columns)
        let end = min(slots.count, start + rows * metrics.columns)
        return start..<end
    }

    func app(_ id: UUID) -> AppItem? { (dragPreviewLayout ?? layout).apps[id] }
    func folder(_ id: UUID) -> Folder? { (dragPreviewLayout ?? layout).folders[id] }

    func locate(_ ref: ItemRef) -> (page: Int, slot: Int)? {
        for (pi, slots) in displayPages.enumerated() {
            if let si = slots.firstIndex(of: ref.slot) { return (pi, si) }
        }
        return nil
    }

    var occupancy: [[Bool]] { displayPages.map { $0.map { $0 != .empty } } }

    // MARK: - Pasta aberta: geometria

    var folderPages: [[UUID]] {
        guard let f = openFolder, let folder = folder(f.id) else { return [] }
        return folder.pages
    }

    func folderGeometry() -> FolderGeometry? {
        guard let f = openFolder, let folder = folder(f.id) else { return nil }
        let (cols, rows) = FolderSizing.dimensions(for: folder, grid: grid)
        let cellW = min(max(metrics.cellSize.width * 0.9, 96), 170)
        let cellH = min(max(metrics.cellSize.height * 0.9, 110), 170)
        // O título fica dentro do painel, no topo: legível sobre qualquer fundo e sem cobrir a grade.
        let pad: CGFloat = 30, titleH: CGFloat = 52, dotsH: CGFloat = folder.pages.count > 1 ? 26 : 0
        let contentW = CGFloat(cols) * cellW, contentH = CGFloat(rows) * cellH
        let panelW = max(contentW + pad * 2, 320), panelH = titleH + contentH + pad * 1.4 + dotsH
        let availTop = insets.top, availBottom = size.height - insets.bottom
        let top = max(availTop + 8, availTop + (availBottom - availTop - panelH) / 2 - 10)
        let cx = insets.left + (size.width - insets.left - insets.right) / 2
        let panel = CGRect(x: cx - panelW / 2, y: top, width: panelW, height: panelH)
        let titleW = min(520, panelW - 40)
        let title = CGRect(x: cx - titleW / 2, y: panel.minY + 10, width: titleW, height: titleH - 8)
        let inner = GridMetrics(container: CGSize(width: contentW, height: contentH), columns: cols, rows: rows,
                                topBarHeight: 0, bottomBarHeight: 0, maxContentWidth: .infinity, sideMarginFraction: 0,
                                minIconSize: 36, maxIconSize: metrics.iconSize * 0.92)
        return FolderGeometry(panelRect: panel, titleFrame: title, inner: inner,
                              innerOrigin: CGPoint(x: cx - contentW / 2, y: panel.minY + titleH + pad * 0.4), columns: cols, rows: rows)
    }

    // MARK: - Hit testing

    func hit(at p: CGPoint) -> Hit {
        if let f = openFolder, !isClosingFolder, let g = folderGeometry() {
            let pages = folderPages
            let page = min(f.page, max(pages.count - 1, 0))
            if pages.indices.contains(page) {
                let local = CGPoint(x: p.x - g.innerOrigin.x, y: p.y - g.innerOrigin.y)
                if let s = g.inner.slotIndex(at: local), s < pages[page].count {
                    let r = g.iconFrame(s).union(g.inner.labelFrame(s).offsetBy(dx: g.innerOrigin.x, dy: g.innerOrigin.y)).insetBy(dx: -8, dy: -4)
                    if r.contains(p) { return .folderApp(pages[page][s], page: page, slot: s) }
                }
            }
            if g.titleFrame.contains(p) { return .folderTitle }
            if g.panelRect.contains(p) { return .folderPanel }
            return .background
        }
        if settings.navigationMode != .vertical, let i = metrics.dotIndex(at: p, count: pageCount) { return .dot(i) }
        let pages = displayPages
        guard pages.indices.contains(currentPage) else { return .background }
        let content = contentPoint(p)
        let local = CGPoint(x: content.x - metrics.pageOriginX(currentPage, offset: pageOffset), y: content.y)
        let slotIndex = settings.navigationMode == .vertical ? metrics.verticalSlotIndex(at: local) : metrics.slotIndex(at: local)
        if let s = slotIndex, s < pages[currentPage].count, let ref = ItemRef(pages[currentPage][s]) {
            let r = metrics.iconFrame(s).union(metrics.labelFrame(s)).insetBy(dx: -8, dy: -4)
            if r.contains(local) { return .item(ref, page: currentPage, slot: s) }
        }
        return .background
    }

    /// Centro do ícone (coordenadas da janela) de um item da grade.
    func iconCenter(page: Int, slot: Int) -> CGPoint {
        let f = metrics.iconFrame(slot)
        return CGPoint(x: f.midX + metrics.pageOriginX(page, offset: pageOffset), y: f.midY - (settings.navigationMode == .vertical ? verticalScrollOffset : 0))
    }

    // MARK: - Apresentação

    func prepareForShow(initialPage: Int = 0) {
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        launchingID = nil
        cancelDrag()
        if openFolder != nil { closeFolder(animated: false) }
        editMode = false
        selectedApps.removeAll()
        renaming = nil
        setQuery("")
        if settings.sortOnOpen { applySorting(recordUndo: false) }
        highlight = nil
        currentPage = settings.navigationMode == .vertical ? 0 : min(max(initialPage, 0), max(pageCount - 1, 0))
        pageOffset = CGFloat(currentPage)
        if settings.navigationMode == .vertical && initialPage == 0 { verticalScrollOffset = 0 }
        presentation = reduceMotion ? 0.999 : 0
        syncIconPrefetch()
    }

    /// Abertura: `presentation` avança no tempo (0 → 1) e cada linha da grade calcula a própria entrada
    /// (cascata em `openProgress`). Feito quadro a quadro para o atraso por linha ser real.
    static let openDuration: Double = 0.34

    @Sendable nonisolated static func easeOutCubic(_ x: Double) -> Double {
        let u = 1 - x
        return 1 - u * u * u
    }

    @Sendable nonisolated static func easeInOutCubic(_ x: Double) -> Double {
        if x < 0.5 { return 4 * x * x * x }
        let u = -2 * x + 2
        return 1 - u * u * u / 2
    }
    static let openRowStagger: Double = 0.03

    func animateIn() {
        isOpening = true
        if reduceMotion { presentation = 1; return }
        runFrames(&presentationTimer, duration: Self.openDuration, from: presentation, to: 1, curve: { $0 }) { [weak self] v in
            self?.presentation = v
        }
    }

    /// Progresso (0…1, já suavizado) de uma linha durante a abertura.
    func openProgress(row: Int) -> CGFloat {
        guard isOpening, !reduceMotion else { return 1 }
        let r = Double(min(max(row, 0), 5))
        let span = Self.openDuration - 5 * Self.openRowStagger
        let x = min(1, max(0, (Double(presentation) * Self.openDuration - r * Self.openRowStagger) / span))
        return CGFloat(1 - pow(1 - x, 3))
    }

    /// Anima um valor quadro a quadro (≈120 Hz, também durante rolagem/arrasto). Cancela a animação anterior do mesmo timer.
    private func runFrames(_ timer: inout Timer?, duration: Double, from start: CGFloat, to end: CGFloat,
                           curve: @escaping @Sendable (Double) -> Double, update: @escaping @MainActor @Sendable (CGFloat) -> Void,
                           done: (@MainActor @Sendable () -> Void)? = nil) {
        timer?.invalidate()
        timer = nil
        guard duration > 0, abs(end - start) > 0.0005 else { update(end); done?(); return }
        let t0 = CACurrentMediaTime()
        let t = Timer(timeInterval: 1.0 / 120.0, repeats: true) { t in
            let x = min(1, (CACurrentMediaTime() - t0) / duration)
            let value = start + (end - start) * CGFloat(curve(x))
            if x >= 1 { t.invalidate() }
            MainActor.assumeIsolated {
                update(value)
                if x >= 1 { done?() }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func animateOut(_ done: @escaping @MainActor @Sendable () -> Void) {
        isOpening = false
        runFrames(&presentationTimer, duration: reduceMotion ? 0.1 : 0.16, from: presentation, to: 0, curve: { $0 * $0 },
                  update: { [weak self] v in self?.presentation = v }, done: done)
    }

    // MARK: - Paginação

    func goToPage(_ page: Int, animated: Bool = true) {
        let target = min(max(page, 0), max(pageCount - 1, 0))
        currentPage = target
        syncIconPrefetch()
        // Quadro a quadro (não withAnimation): as páginas montadas acompanham o deslocamento real a cada quadro,
        // então um salto da 1ª à última passa pelas do meio em vez de sumir com a origem e "voar" o destino.
        guard animated, !reduceMotion else {
            pageTimer?.invalidate(); pageTimer = nil
            pageOffset = CGFloat(target)
            return
        }
        let distance = abs(CGFloat(target) - pageOffset)
        // Uma página (ou soltar o gesto): sai rápido e assenta. Várias: acelera e desacelera, sem pulo no 1º quadro.
        let long = distance > 1.2
        let duration = long ? 0.34 + 0.05 * Double(min(distance - 1, 4)) : 0.26
        let curve: @Sendable (Double) -> Double = long ? Self.easeInOutCubic : Self.easeOutCubic
        runFrames(&pageTimer, duration: duration, from: pageOffset, to: CGFloat(target), curve: curve,
                  update: { [weak self] v in self?.pageOffset = v })
    }

    func panBegan() {
        pageTimer?.invalidate(); pageTimer = nil
        isPanning = true
        panSamples = [(CACurrentMediaTime(), pageOffset)]
    }

    func panChanged(deltaX: CGFloat) {
        guard isPanning else { return }
        pageOffset = PageMath.clampElastic(
            PageMath.applyDrag(offset: pageOffset, deltaPoints: deltaX, pageWidth: size.width, pageCount: pageCount), pageCount: pageCount)
        panSamples.append((CACurrentMediaTime(), pageOffset))
        if panSamples.count > 12 { panSamples.removeFirst(panSamples.count - 12) }
    }

    func panEnded() {
        guard isPanning else { return }
        isPanning = false
        let now = CACurrentMediaTime()
        let recent = panSamples.filter { now - $0.t < 0.12 }
        var velocity: CGFloat = 0
        if let first = recent.first, let last = recent.last, last.t - first.t > 0.01 {
            velocity = (last.offset - first.offset) / CGFloat(last.t - first.t)
        }
        goToPage(PageMath.targetPage(offset: pageOffset, velocity: velocity, pageCount: pageCount))
    }

    // MARK: - Busca (C6, C7)

    func setQuery(_ text: String) {
        guard text != query else { return }
        query = text
        if openFolder != nil { closeFolder(animated: false) }
        if isSearching {
            searchResults = LauncherSearch.results(query: text, layout: layout, includeHidden: settings.showHiddenAppsInSearch)
            highlight = searchResults.isEmpty ? nil : GridPosition(page: 0, slot: 0)    // Enter abre o 1º
            cancelDrag()
            editMode = false
        } else {
            searchResults = []
            highlight = nil
        }
        currentPage = 0
        pageOffset = 0
        syncIconPrefetch()
    }

    // MARK: - Teclado (C1–C4)

    func moveHighlight(_ dir: NavDirection) {
        if openFolder != nil { moveFolderHighlight(dir); return }
        let pos = KeyboardNavigator.move(highlight, dir, occupied: occupancy, columns: metrics.columns)
        setHighlight(pos)
    }

    func pageStepHighlight(_ delta: Int) {
        if let f = openFolder {
            let pages = folderPages
            let np = min(max(f.page + delta, 0), max(pages.count - 1, 0))
            openFolder?.page = np
            openFolder?.highlight = pages.indices.contains(np) && !pages[np].isEmpty ? GridPosition(page: np, slot: 0) : nil
            return
        }
        guard let highlight else {
            goToPage(currentPage + delta)
            return
        }
        let pos = KeyboardNavigator.pageStep(highlight, delta: delta, occupied: occupancy)
        if let pos { setHighlight(pos) }
    }

    private func setHighlight(_ pos: GridPosition?) {
        highlight = pos
        if let pos, pos.page != currentPage { goToPage(pos.page) }
    }

    private func moveFolderHighlight(_ dir: NavDirection) {
        guard let f = openFolder, let g = folderGeometry() else { return }
        let occ = folderPages.map { Array(repeating: true, count: $0.count) }
        let pos = KeyboardNavigator.move(f.highlight, dir, occupied: occ, columns: g.columns)
        openFolder?.highlight = pos
        if let pos { openFolder?.page = pos.page }
    }

    /// Enter: abre o app ou a pasta destacada.
    func activateHighlight() {
        if let f = openFolder {
            guard let h = f.highlight, folderPages.indices.contains(h.page), folderPages[h.page].indices.contains(h.slot) else { return }
            launch(folderPages[h.page][h.slot])
            return
        }
        guard let h = highlight, displayPages.indices.contains(h.page), displayPages[h.page].indices.contains(h.slot),
              let ref = ItemRef(displayPages[h.page][h.slot]) else {
            if isSearching, let first = searchResults.first { launch(first) }
            return
        }
        activate(ref, page: h.page, slot: h.slot)
    }

    func activate(_ ref: ItemRef, page: Int, slot: Int) {
        switch ref {
        case .app(let id): launch(id)
        case .folder(let fid): showFolder(fid, origin: iconCenter(page: page, slot: slot))
        }
    }

    func launch(_ id: UUID) {
        guard let app = layout.apps[id], !app.isMissing else { NSSound.beep(); return }
        launchingID = id
        store.mutate { $0.recordLaunch(of: id) }
        onLaunch?(app)
    }

    func recordActivation(bundleID: String, at date: Date = Date()) {
        guard let app = layout.apps.values.first(where: { $0.bundleID == bundleID }) else { return }
        // launch(_:) já conta as aberturas iniciadas pelo próprio LaunchPad.
        if let last = app.lastUsed, date.timeIntervalSince(last) < 3 { return }
        store.mutate { $0.recordLaunch(of: app.id, at: date) }
    }

    /// Esc em cascata (C4): cancela arrasto → cancela renomear → sai do modo editar → limpa busca → fecha pasta → fecha o launcher.
    /// Devolve o que foi desfeito (para teste e diagnóstico).
    @discardableResult
    func escape() -> String {
        if drag != nil { cancelDrag(); return "arrasto" }
        if renaming != nil { renaming = nil; return "renomear" }
        if editMode { setEditMode(false); return "edição" }
        if isSearching { setQuery(""); return "busca" }
        if openFolder != nil && !isClosingFolder { closeFolder(); return "pasta" }
        onRequestHide?()
        return "launcher"
    }

    func setEditMode(_ on: Bool) {
        guard editMode != on else { return }
        editMode = on
    }

    // MARK: - Pastas (E3)

    /// Abrir e fechar a pasta usam a mesma duração e curvas espelhadas (entra desacelerando, sai acelerando).
    static let folderAnimationDuration = 0.42
    static let folderOpenAnimation = Animation.timingCurve(0.3, 0.0, 0.25, 1.0, duration: folderAnimationDuration)
    static let folderCloseAnimation = Animation.timingCurve(0.75, 0.0, 0.7, 1.0, duration: folderAnimationDuration)

    func showFolder(_ fid: UUID, origin: CGPoint) {
        guard folder(fid) != nil else { return }
        closeFolderTask?.cancel()
        isClosingFolder = false
        openFolder = OpenFolderState(id: fid, origin: origin, page: 0, highlight: GridPosition(page: 0, slot: 0))
        folderProgress = 0
        syncFolderIcons()
        // Efeito gênio: o painel sai do ícone da pasta pelo funil; fechar é o mesmo caminho ao contrário.
        if reduceMotion { folderSnapshot = nil; folderProgress = 1 } else {
            folderSnapshot = FolderPanelContent.snapshot(model: self)
            withAnimation(Self.folderOpenAnimation) { folderProgress = 1 }
        }
    }

    func closeFolder(animated: Bool = true) {
        guard openFolder != nil else { return }
        if isClosingFolder && animated { return }          // já está encolhendo
        renaming = nil
        closeFolderTask?.cancel()
        if animated && !reduceMotion {
            folderSnapshot = FolderPanelContent.snapshot(model: self)   // estado atual (página, nome, apps)
            isClosingFolder = true
            withAnimation(Self.folderCloseAnimation) { folderProgress = 0 }
            closeFolderTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(Int(Self.folderAnimationDuration * 1000) + 10))
                guard !Task.isCancelled else { return }
                self?.openFolder = nil
                self?.folderSnapshot = nil
                self?.isClosingFolder = false
            }
        } else {
            folderProgress = 0
            openFolder = nil
            folderSnapshot = nil
            isClosingFolder = false
        }
    }

    private func syncFolderIcons() {
        guard let g = folderGeometry() else { return }
        for id in folderPages.flatMap({ $0 }) {
            if let a = app(id) { _ = icons.image(path: a.path, points: g.inner.iconSize) }
        }
    }

    func dissolve(folder fid: UUID) {
        if openFolder?.id == fid { closeFolder(animated: false) }
        let g = grid
        let name = folder(fid)?.name ?? "pasta"
        withAnimation(.spring(duration: 0.35)) { store.mutateDestructive { $0.dissolveFolder(fid, grid: g) } }
        highlight = nil
        onUndoableChange?("Pasta \u{201C}\(name)\u{201D} desagrupada")
    }

    // MARK: - Renomear (D8, E4)

    func beginRename(_ target: RenameTarget) {
        cancelDrag()
        renaming = target
    }

    func commitRename(_ text: String) {
        guard let target = renaming else { return }
        renaming = nil
        switch target {
        case .folder(let fid): store.mutate { $0.renameFolder(fid, to: text) }
        case .app(let id): store.mutate { $0.setAlias(text, for: id) }
        }
        if isSearching { searchResults = LauncherSearch.results(query: query, layout: layout, includeHidden: settings.showHiddenAppsInSearch) }
    }

    func setHidden(_ hidden: Bool, appID: UUID) {
        let grid = self.grid
        let name = app(appID)?.displayName ?? "App"
        store.mutateDestructive { $0.setHidden(hidden, appID: appID, grid: grid) }
        if isSearching { searchResults = LauncherSearch.results(query: query, layout: layout, includeHidden: settings.showHiddenAppsInSearch) }
        selectedApps.remove(appID)
        syncIconPrefetch()
        if hidden { onUndoableChange?("\(name) foi ocultado") }
    }

    func toggleSelection(_ appID: UUID) {
        if selectedApps.contains(appID) { selectedApps.remove(appID) }
        else { selectedApps.insert(appID) }
    }

    func clearSelection() { selectedApps.removeAll() }

    func selectAllVisible() {
        selectedApps = Set(layout.apps.values.filter { !$0.hidden && !$0.isMissing }.map(\.id))
    }

    func hideSelectedApps() {
        let ids = selectedApps
        guard !ids.isEmpty else { return }
        let grid = self.grid
        store.mutateDestructive { layout in for id in ids { layout.setHidden(true, appID: id, grid: grid) } }
        selectedApps.removeAll()
        onUndoableChange?(ids.count == 1 ? "1 app ocultado" : "\(ids.count) apps ocultados")
        if isSearching { searchResults = LauncherSearch.results(query: query, layout: layout, includeHidden: settings.showHiddenAppsInSearch) }
    }

    func moveSelectedApps(toFolder folderID: UUID) {
        let ids = selectedApps.sorted { (layout.apps[$0]?.displayName ?? "").localizedStandardCompare(layout.apps[$1]?.displayName ?? "") == .orderedAscending }
        guard !ids.isEmpty else { return }
        let grid = self.grid
        store.mutateDestructive { layout in
            for id in ids where layout.folders[folderID] != nil { _ = layout.add(app: id, toFolder: folderID, grid: grid) }
            layout.tidy(grid: grid)
        }
        selectedApps.removeAll()
    }

    /// Junta os apps selecionados numa pasta nova, nomeada pela categoria do primeiro app, e já abre o nome para edição.
    func groupSelectedApps(name: String? = nil) {
        let ids = selectedApps.sorted { (layout.apps[$0]?.displayName ?? "").localizedStandardCompare(layout.apps[$1]?.displayName ?? "") == .orderedAscending }
        guard ids.count >= 2 else { return }
        let grid = self.grid
        var created: UUID?
        store.mutateDestructive { layout in
            guard let folderID = layout.createFolder(dragging: ids[1], onto: ids[0], grid: grid, name: name) else { return }
            for id in ids.dropFirst(2) { _ = layout.add(app: id, toFolder: folderID, grid: grid) }
            created = folderID
        }
        selectedApps.removeAll()
        guard let created else { return }
        onManualOrganization?()
        if let pos = locate(.folder(created)) {
            showFolder(created, origin: iconCenter(page: pos.page, slot: pos.slot))
            beginRename(.folder(created))
        }
    }

    /// Tira do LaunchPad um app que não existe mais no disco.
    func removeMissingApp(_ id: UUID) {
        guard let name = app(id)?.displayName else { return }
        let grid = self.grid
        store.mutateDestructive { $0.removeApp(id); $0.tidy(grid: grid) }
        selectedApps.remove(id)
        if isSearching { searchResults = LauncherSearch.results(query: query, layout: layout, includeHidden: settings.showHiddenAppsInSearch) }
        onUndoableChange?("\(name) foi removido do LaunchPad")
    }

    func sortFolderByName(_ fid: UUID) {
        let grid = self.grid
        store.mutate { _ = $0.sortFolderByName(fid, grid: grid) }
    }

    /// Botão (–) do modo editar, no canto superior esquerdo do ícone.
    func editBadgeRect(page: Int, slot: Int) -> CGRect {
        let icon = metrics.iconFrame(slot)
        let x = icon.minX + metrics.pageOriginX(page, offset: pageOffset)
        let y = icon.minY - (settings.navigationMode == .vertical ? verticalScrollOffset : 0)
        return CGRect(x: x - 10, y: y - 10, width: 26, height: 26)
    }

    /// Aplica a ordenação escolhida ao layout inteiro e, opcionalmente, dentro das pastas.
    func applySorting(recordUndo: Bool = true) {
        let mode = settings.sortMode
        guard mode != .manual else { return }
        let ascending = settings.sortAscending
        let sortFolders = settings.sortFolders
        let grid = self.grid
        var sorted = layout
        sorted.reorganize(by: mode, ascending: ascending, grid: grid, sortFolders: sortFolders)
        guard sorted != layout else { return }
        if recordUndo { store.mutateDestructive { $0 = sorted } }
        else { store.mutate { $0 = sorted } }
        closeFolder(animated: false)
        highlight = nil
        verticalScrollOffset = 0
        currentPage = min(currentPage, max(pageCount - 1, 0))
        goToPage(currentPage, animated: false)
        syncIconPrefetch()
    }

    var renamingText: String {
        switch renaming {
        case .folder(let fid)?: return layout.folders[fid]?.name ?? ""
        case .app(let id)?: return layout.apps[id]?.displayName ?? ""
        case nil: return ""
        }
    }

    // MARK: - Arrastar e soltar (D4, B7, E1, E2, E8)

    func beginDrag(_ ref: ItemRef, at p: CGPoint) {
        guard drag == nil, !isSearching else { return }
        var origin: DragState.Origin = .grid
        var gapPage: Int?, gapIndex: Int?
        var grab = CGSize.zero
        switch hit(at: p) {
        case .item(_, let page, let slot):
            gapPage = page; gapIndex = slot
            let c = iconCenter(page: page, slot: slot)
            grab = CGSize(width: c.x - p.x, height: c.y - p.y)
        case .folderApp(_, let page, let slot):
            if let f = openFolder, let g = folderGeometry() {
                origin = .folder(f.id)
                let c = CGPoint(x: g.iconFrame(slot).midX, y: g.iconFrame(slot).midY)
                grab = CGSize(width: c.x - p.x, height: c.y - p.y)
                gapPage = page; gapIndex = slot
            }
        default: break
        }
        let base = layout.removingForDrag(ref)
        var state = DragState(item: ref, origin: origin, base: base, preview: base, pointer: p, grab: grab)
        if origin == .grid, let page = gapPage, let index = gapIndex {
            // a lacuna fica onde o item estava (a posição real na grade, não na busca)
            let pos = layout.position(of: ref)
            state.resolver.begin(page: pos?.page ?? page, index: pos?.slot ?? index)
        } else {
            state.resolver.begin(page: nil, index: nil)
        }
        if case .folder(let fid) = origin {
            state.folderContext = fid
            if let page = gapPage, let index = gapIndex {
                state.folderResolver.begin(page: page, index: index)
                state.folderDecision = (page, index)
            }
        }
        drag = state
        refreshPreview()
        startDragTimer()
        setEditMode(true)
    }

    func updateDrag(to p: CGPoint, now: TimeInterval = ProcessInfo.processInfo.systemUptime, finishing: Bool = false) {
        guard var d = drag else { return }
        d.pointer = p
        let dragCenter = CGPoint(x: p.x + d.grab.width, y: p.y + d.grab.height)
        let canMerge: Bool = { if case .app = d.item { return true } else { return false } }()

        // 1. dentro do painel de uma pasta aberta: reordena dentro dela
        if let f = openFolder, let g = folderGeometry() {
            if g.panelRect.insetBy(dx: -6, dy: -6).contains(p) {
                d.folderContext = f.id
                let pages = d.base.folders[f.id]?.pages ?? []
                let page = min(f.page, max(pages.count - 1, 0))
                let slots = (pages.indices.contains(page) ? pages[page] : []).map { Slot.app($0) }
                let local = CGPoint(x: dragCenter.x - g.innerOrigin.x, y: dragCenter.y - g.innerOrigin.y)
                let dec = d.folderResolver.update(point: local, page: page, slots: slots, metrics: g.inner, canMerge: false, now: now)
                if case .reorder(let pg, let idx)? = dec { d.folderDecision = (pg, idx) }
                drag = d
                refreshPreview()
                return
            } else if d.folderContext != nil {
                // saiu do painel: fecha a pasta e segue o arrasto na grade (E8)
                d.folderContext = nil
                d.folderDecision = nil
                d.resolver.begin(page: nil, index: nil)
                drag = d
                closeFolder()
                d = drag!
            }
        }

        // 2. entrega ao Dock quando o cursor sai da grade pela borda do Dock (D6)
        if case .app = d.item, isInDockZone(p) {
            drag = d
            onDockDragRequested?()
            return
        }

        // 3. grade: alvo de soltar + página automática na borda
        if settings.navigationMode == .paged, let edge = d.edge.update(x: p.x, width: size.width, now: now) {
            drag = d
            goToPage(currentPage + (edge == .next ? 1 : -1))
            d = drag!
        }
        let activePage = currentPage
        let activeSlots = d.base.pages.indices.contains(activePage) ? d.base.pages[activePage].slots : []
        let dec = d.resolver.update(point: contentPoint(dragCenter), page: activePage, slots: activeSlots, metrics: metrics, canMerge: canMerge, now: now, isDrop: finishing)
        d.decision = dec
        drag = d
        if case .openFolder(let fid)? = dec, openFolder == nil, let pos = layout.position(of: .folder(fid)) {
            showFolder(fid, origin: iconCenter(page: pos.page, slot: pos.slot))
        }
        refreshPreview()
    }

    /// Faixa do Dock (quando ele está visível numa borda): sair da grade por ali leva o app ao Dock.
    func isInDockZone(_ p: CGPoint) -> Bool {
        if insets.bottom > 8, p.y > size.height - insets.bottom + 4 { return true }
        if insets.left > 8, p.x < insets.left - 4 { return true }
        if insets.right > 8, p.x > size.width - insets.right + 4 { return true }
        return false
    }

    private func refreshPreview() {
        guard var d = drag else { return }
        var preview = d.base
        if let fid = d.folderContext, let dec = d.folderDecision, case .app(let id) = d.item {
            preview.insert(app: id, intoFolder: fid, page: dec.page, index: dec.index, grid: grid)
        } else if d.folderContext == nil, let gap = d.resolver.gap,
                  let p = d.base.applyingDrop(.reorder(page: gap.page, index: gap.index), item: d.item, grid: grid, preview: true) {
            preview = p
        }
        d.preview = preview
        drag = d
        syncDragObservation(drag: d)
    }

    func endDrag(at p: CGPoint) {
        guard var d = drag else { return }
        updateDrag(to: p, finishing: true)
        guard let current = drag else { return }
        d = current
        stopDragTimer()
        let g = grid
        let previousFolders = Set(layout.folders.keys)
        var createdFolderID: UUID?
        var result: Layout?
        if let fid = d.folderContext, case .app(let id) = d.item {
            var l = d.base
            let dec = d.folderDecision ?? (0, l.folders[fid]?.pages.last?.count ?? 0)
            l.insert(app: id, intoFolder: fid, page: dec.page, index: dec.index, grid: g)
            l.tidy(grid: g)
            result = l
        } else {
            var decision = d.decision ?? d.resolver.decision
            if decision == nil {
                let dragCenter = CGPoint(x: p.x + d.grab.width, y: p.y + d.grab.height)
                let nearest = metrics.nearestSlot(to: contentPoint(dragCenter))
                let n = d.base.pages.indices.contains(currentPage) ? d.base.pages[currentPage].slots.count : 0
                decision = .reorder(page: currentPage, index: min(nearest, n))
            }
            result = d.base.applyingDrop(decision!, item: d.item, grid: g)
            if case .createFolder? = decision, let res = result {
                createdFolderID = res.folders.keys.first { !previousFolders.contains($0) }
            }
        }
        let final = result ?? layout
        if final != layout, settings.sortMode != .manual {
            settings.sortMode = .manual
            onManualOrganization?()
        }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
            drag = nil
            syncDragObservation(drag: nil)
            store.mutate { $0 = final }
        }
        if currentPage >= pageCount { goToPage(pageCount - 1, animated: false) }
        // se uma pasta aberta virou 1 app (ou sumiu), fecha
        if let f = openFolder, store.layout.folders[f.id] == nil { closeFolder(animated: false) }
        // Como no iPhone / Launchpad clássico: ao criar uma pasta soltando um app sobre outro, abre-a com o nome pronto para editar.
        if let created = createdFolderID, let pos = locate(.folder(created)) {
            showFolder(created, origin: iconCenter(page: pos.page, slot: pos.slot))
            beginRename(.folder(created))
        }
        syncIconPrefetch()
        flushDeferredScan()
    }

    func cancelDrag() {
        guard drag != nil else { return }
        stopDragTimer()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            drag = nil
            syncDragObservation(drag: nil)
        }
        flushDeferredScan()
    }

    private func startDragTimer() {
        stopDragTimer()
        // o cursor parado também conta tempo (dwell para criar pasta e virar página), inclusive durante tracking loops
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let d = self.drag else { return }
                self.updateDrag(to: d.pointer)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        dragTimer = timer
    }

    private func stopDragTimer() { dragTimer?.invalidate(); dragTimer = nil }

    private func syncDragObservation(drag d: DragState?) {
        let newItem = d?.item
        if dragItem != newItem { dragItem = newItem }
        let newMerge = Self.mergeTarget(for: d?.decision)
        if mergeTargetID != newMerge { mergeTargetID = newMerge }
        let newPreview = d?.preview
        if dragPreviewLayout != newPreview { dragPreviewLayout = newPreview }
    }

    private static func mergeTarget(for decision: DropDecision?) -> UUID? {
        switch decision {
        case .createFolder(_, let app)?: return app
        case .intoFolder(_, let f)?: return f
        default: return nil
        }
    }

    // MARK: - Mover entre pasta e grade (menu de contexto)

    func moveApp(_ appID: UUID, toFolder fid: UUID) {
        let g = grid
        withAnimation(.spring(duration: 0.35)) { store.mutate { _ = $0.add(app: appID, toFolder: fid, grid: g) } }
        if openFolder != nil, store.layout.folders[openFolder!.id] == nil { closeFolder(animated: false) }
    }

    /// Tira o app da pasta e o coloca logo depois dela na grade (E8, pelo menu).
    func removeFromFolder(_ appID: UUID) {
        let g = grid
        guard let fid = layout.folderID(containing: appID), let pos = layout.position(of: .folder(fid)) else { return }
        withAnimation(.spring(duration: 0.35)) { store.mutate { $0.move(.app(appID), toPage: pos.page, index: pos.slot + 1, grid: g) } }
        if let f = openFolder, store.layout.folders[f.id] == nil { closeFolder(animated: false) }
    }

    // MARK: - Scan

    /// Aplica o resultado de um scan; durante um arrasto, espera para não mexer no layout em uso.
    @discardableResult
    func applyScan(_ scan: [ScannedApp]) -> ReconcileReport? {
        if drag != nil { pendingScan = scan; return nil }
        let report = store.reconcile(with: scan)
        applySorting(recordUndo: false)
        if isSearching { searchResults = LauncherSearch.results(query: query, layout: layout) }
        syncIconPrefetch()
        return report
    }

    private func flushDeferredScan() {
        if let scan = pendingScan { pendingScan = nil; applyScan(scan) }
    }
}
