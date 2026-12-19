import SwiftUI
import AppKit
import LaunchPadCore

// MARK: - Raiz

struct LauncherRootView: View {
    let model: LauncherModel

    var body: some View {
        ZStack(alignment: .topLeading) {
            Backdrop(model: model)
            ZStack(alignment: .topLeading) {
                // a grade volta a ficar nítida junto com o gênio encolhendo, não só depois
                PagesLayer(model: model)
                    .blur(radius: model.folderIsShown ? 22 : 0)
                    .opacity(model.folderIsShown ? 0.35 : 1)
                    .scaleEffect(model.folderIsShown ? 0.97 : 1)
                    .animation(.easeInOut(duration: LauncherModel.folderAnimationDuration), value: model.folderIsShown)
                PageDots(model: model)
                    .opacity(model.folderIsShown ? 0.2 : 1)
                if model.isSearching && !model.searchResults.isEmpty {
                    Text("↩ abre o destacado   ·   setas escolhem   ·   ⎋ limpa")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                        .position(x: model.metrics.searchBarFrame.midX, y: model.metrics.searchBarFrame.maxY + 16)
                        .allowsHitTesting(false)
                }
            }
            .scaleEffect(model.reduceMotion || model.isOpening ? 1 : 0.96 + 0.04 * model.presentation, anchor: .center)
            .opacity(model.isOpening ? min(1, model.presentation * 4) : model.presentation)
            FolderOverlay(model: model)
            DragGhost(model: model)
        }
        .frame(width: model.size.width, height: model.size.height, alignment: .topLeading)
        .clipped()
    }
}

// MARK: - Fundo (G1)

struct Backdrop: View {
    let model: LauncherModel

    var body: some View {
        let s = model.settings
        let choice = s.backgroundChoice
        ZStack {
            if model.simulatedWallpaper {
                // só na autoverificação (o papel de parede real não é lido fora da tela)
                LinearGradient(colors: [Color(red: 0.16, green: 0.29, blue: 0.55), Color(red: 0.47, green: 0.22, blue: 0.52),
                                        Color(red: 0.85, green: 0.45, blue: 0.35)], startPoint: .topLeading, endPoint: .bottomTrailing)
            } else if choice == .custom {
                CustomBackdrop(background: s.customBackground, size: model.size)
            } else {
                // fundo opaco enquanto o papel de parede é preparado: a mesa (pastas, arquivos) nunca aparece por trás
                Color(red: 0.025, green: 0.04, blue: 0.09)
                if let desktopWallpaper = model.desktopWallpaper {
                    Image(nsImage: desktopWallpaper)
                        .resizable()
                        .interpolation(.medium)
                        .frame(width: model.size.width, height: model.size.height)
                        .accessibilityHidden(true)
                }
            }
            // véu escuro (spec 8: ~20–30% no desfocado); com "Reduzir transparência" o desfocado fica bem mais escuro
            let blurredImage = s.usesImageBackground && s.backgroundImageBlurred
            let dim = model.reduceTransparency && blurredImage ? max(0.78, s.effectiveBackgroundDim) : s.effectiveBackgroundDim
            if dim > 0.001 { Color.black.opacity(dim) }
        }
        .frame(width: model.size.width, height: model.size.height)
        .clipped()
        .allowsHitTesting(false)
    }
}

/// Cor sólida ou degradê (linear com ângulo, ou radial a partir do centro) escolhidos pelo usuário.
struct CustomBackdrop: View {
    let background: CustomBackground
    let size: CGSize

    var body: some View {
        let colors = background.rgbColors.map { Color(red: $0.red, green: $0.green, blue: $0.blue) }
        switch background.style {
        case .solid:
            colors[0]
        case .linear:
            let p = background.linearPoints
            LinearGradient(colors: colors, startPoint: UnitPoint(x: p.start.x, y: p.start.y), endPoint: UnitPoint(x: p.end.x, y: p.end.y))
        case .radial:
            RadialGradient(colors: colors, center: .center, startRadius: 0, endRadius: max(size.width, size.height) * 0.72)
        }
    }
}

// MARK: - Páginas (B1)

struct PagesLayer: View {
    let model: LauncherModel
    var body: some View {
        let pages = model.displayPages
        let range = PageMath.mountedPages(offset: model.pageOffset, pageCount: pages.count)
        ZStack(alignment: .topLeading) {
            if let range {
                ForEach(Array(range), id: \.self) { p in
                    PageView(model: model, page: p, slots: pages[p])
                        .offset(x: model.metrics.pageOriginX(p, offset: model.pageOffset))
                        .offset(y: model.settings.navigationMode == .vertical ? -model.verticalScrollOffset : 0)
                }
            }
            if model.isSearching && model.searchResults.isEmpty {
                EmptyState(text: "Sem resultados")
            } else if !model.isSearching && model.layout.apps.isEmpty && model.dragItem == nil {
                EmptyState(text: "Nenhum app")
            }
        }
        .frame(width: model.size.width, height: model.size.height, alignment: .topLeading)
    }
}

struct EmptyState: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 22, weight: .regular)).foregroundStyle(.white.opacity(0.75))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct PageView: View {
    let model: LauncherModel
    let page: Int
    let slots: [Slot]

    var body: some View {
        let range = model.visibleVerticalSlotRange(in: slots)
        let entries: [(ref: ItemRef, slot: Int)] = slots.enumerated().filter { range.contains($0.offset) }.compactMap { i, s in ItemRef(s).map { ($0, i) } }
        ZStack(alignment: .topLeading) {
            ForEach(entries, id: \.ref) { entry in
                ItemCell(model: model, ref: entry.ref, page: page, slot: entry.slot)
            }
        }
        .frame(width: model.size.width, height: model.size.height, alignment: .topLeading)
    }
}

// MARK: - Célula (ícone + rótulo)

struct ItemCell: View {
    let model: LauncherModel
    let ref: ItemRef
    let page: Int
    let slot: Int

    var body: some View {
        let m = model.metrics
        let cell = m.cellFrame(slot)
        let id: UUID = { switch ref { case .app(let i): return i; case .folder(let i): return i } }()
        let isHighlighted = model.highlight == GridPosition(page: page, slot: slot) && model.openFolder == nil
        let isSelected = { if case .app(let appID) = ref { model.selectedApps.contains(appID) } else { false } }()
        let isMergeTarget = model.mergeTargetID == id
        let isLaunching = model.launchingID == id
        let isDragged = model.dragItem == ref      // o ícone em mãos aparece no cursor; na grade fica só a lacuna
        let isWiggling = model.editMode && !model.reduceMotion && !isDragged && model.openFolder == nil
            && (page == model.currentPage || model.isPanning)
        let fading = model.launchingID != nil && !isLaunching
        let renamingThis: Bool = {
            switch (model.renaming, ref) {
            case (.app(let a)?, .app(let b)): return a == b
            case (.folder(let a)?, .folder(let b)): return a == b
            default: return false
            }
        }()

        ZStack {
            if isHighlighted || isSelected {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(isSelected ? .blue.opacity(0.34) : .white.opacity(0.20))
                    .frame(width: m.itemHighlightWidth, height: m.blockHeight + 16)
            }
            VStack(spacing: GridMetrics.labelGap) {
                Group {
                    switch ref {
                    case .app(let appID):
                        // Prévia de pasta estilo iPhone: a placa translúcida expande e o app alvo encolhe para o canto superior esquerdo.
                        ZStack {
                            GlassPlate(model: model, cornerRadius: m.iconSize * 0.25, systemGlass: false)
                                .opacity(isMergeTarget ? 1 : 0)
                                .scaleEffect(isMergeTarget ? 1.26 : 0.8)
                            AppIconImage(model: model, appID: appID, size: m.iconSize)
                                .scaleEffect(isMergeTarget ? 0.38 : 1)
                                .offset(x: isMergeTarget ? -m.iconSize * 0.28 : 0, y: isMergeTarget ? -m.iconSize * 0.28 : 0)
                        }
                    case .folder(let fid):
                        FolderIcon(model: model, folderID: fid, size: m.iconSize)
                            .scaleEffect(isMergeTarget ? 1.16 : 1)
                            .overlay {
                                if isMergeTarget {
                                    RoundedRectangle(cornerRadius: m.iconSize * 0.24, style: .continuous)
                                        .stroke(.white.opacity(0.9), lineWidth: 2.5)
                                        .scaleEffect(1.16)
                                }
                            }
                    }
                }
                .frame(width: m.iconSize, height: m.iconSize)
                .overlay(alignment: .bottomTrailing) {
                    if case .app(let appID) = ref, model.app(appID)?.isMissing == true {
                        MissingBadge().offset(x: 4, y: 4)
                    }
                }
                ItemLabel(model: model, ref: ref, width: m.labelFrame(slot).width)
                    .opacity(renamingThis ? 0 : (isMergeTarget ? 0.45 : 1))
                    .frame(height: GridMetrics.labelHeight)
            }
            .scaleEffect(isLaunching ? 1.3 : (model.pressed == ref ? 0.94 : 1))
            .opacity(fading ? 0 : (isLaunching ? 0.0 : 1))
            .animation(.easeOut(duration: 0.18), value: model.launchingID)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isMergeTarget)
        }
        .frame(width: cell.width, height: cell.height)
        .overlay(alignment: .topLeading) {
            if model.editMode, case .app = ref, !isDragged, !isMergeTarget {
                let icon = m.iconFrame(slot)
                EditBadge()
                    .position(x: icon.minX - cell.minX + 3, y: icon.minY - cell.minY + 3)
            }
        }
        .modifier(Wiggle(active: isWiggling, seed: Double(abs(id.hashValue % 100)) / 100))
        .opacity(isDragged ? 0 : 1)
        .modifier(OpenCascade(progress: model.openProgress(row: slot / max(m.columns, 1))))
        .position(x: cell.midX, y: cell.midY)
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: slot)
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: page)
    }
}

struct ItemLabel: View {
    let model: LauncherModel
    let ref: ItemRef
    let width: CGFloat
    var body: some View {
        let (name, hidden, missing): (String, Bool, Bool) = {
            switch ref {
            case .app(let id):
                let a = model.app(id)
                return (a?.displayName ?? "", model.settings.hideAppNames, a?.isMissing ?? false)
            case .folder(let fid):
                return (model.folder(fid)?.name ?? "", model.settings.hideFolderNames, false)
            }
        }()
        Text(hidden ? " " : name)
            .font(.system(size: 12, weight: .regular))
            .foregroundStyle(.white.opacity(missing ? 0.5 : 1))
            .shadow(color: .black.opacity(0.55), radius: 2, x: 0, y: 1)
            .lineLimit(1)
            .truncationMode(.middle)     // "Configuração…MIDI": o fim do nome costuma ser o que diferencia
            .frame(width: width)
            .clipped()
            .help(name)
            .accessibilityLabel(name)
    }
}

/// Abertura em cascata: cada linha sobe e aparece um instante depois da anterior (`LauncherModel.openProgress`).
struct OpenCascade: ViewModifier {
    let progress: CGFloat
    func body(content: Content) -> some View {
        content
            .scaleEffect(0.9 + 0.1 * progress)
            .offset(y: (1 - progress) * 34)
            .opacity(progress)
    }
}

/// Aviso de app que sumiu do disco (o menu oferece "Remover do LaunchPad").
struct MissingBadge: View {
    var body: some View {
        ZStack {
            Circle().fill(Color.orange)
            Image(systemName: "exclamationmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
        }
        .frame(width: 20, height: 20)
        .overlay(Circle().stroke(.white.opacity(0.85), lineWidth: 1.2))
        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
        .accessibilityLabel("App não encontrado")
    }
}

/// Botão (–) do modo editar: oculta o app (a ação pode ser desfeita).
struct EditBadge: View {
    var body: some View {
        ZStack {
            Circle().fill(Color(white: 0.18).opacity(0.92))
            Circle().stroke(.white.opacity(0.35), lineWidth: 0.8)
            Rectangle().fill(.white).frame(width: 10, height: 2).clipShape(Capsule())
        }
        .frame(width: 22, height: 22)
        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
        .accessibilityLabel("Ocultar")
    }
}

/// Tremer (modo editar): rotação ±2° com fase e cadência próprias via `phaseAnimator`.
/// Ao contrário do `TimelineView` (que reavaliava cada célula na CPU a cada quadro), a interpolação roda no compositor gráfico
/// na taxa nativa do monitor (até 120 Hz no ProMotion), mantendo custo mínimo na thread principal mesmo durante o arrasto.
struct Wiggle: ViewModifier {
    let active: Bool
    let seed: Double
    func body(content: Content) -> some View {
        if active {
            let dir = seed < 0.5 ? -1.0 : 1.0
            let halfPeriod = 0.095 + seed * 0.032
            content
                .compositingGroup()
                .phaseAnimator([dir, -dir]) { view, d in
                    view.rotationEffect(.degrees(d * 2.0))
                } animation: { _ in
                    .easeInOut(duration: halfPeriod)
                }
        } else {
            content
        }
    }
}

// MARK: - Ícone de app

struct AppIconImage: View {
    let model: LauncherModel
    let appID: UUID
    let size: CGFloat

    var body: some View {
        if let app = model.app(appID), let img = model.icons.image(path: app.path, points: size) {
            Image(decorative: img, scale: model.icons.scale)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .opacity(app.isMissing ? 0.4 : 1)
        } else {
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                .fill(.white.opacity(0.10))
                .frame(width: size, height: size)
        }
    }
}

/// Vidro de apoio: Liquid Glass; com "Reduzir transparência", um fundo sólido.
struct GlassPlate: View {
    let model: LauncherModel
    let cornerRadius: CGFloat
    /// Preenchimento por baixo do vidro: mais alto = mais sólido e legível.
    var fill: Color = .white.opacity(0.10)
    /// `false` desenha uma placa própria, sem o vidro do sistema: o Liquid Glass é composto à parte e,
    /// sob rotação (tremer do modo editar), a borda dele se deforma fora de sincronia com o conteúdo.
    var systemGlass: Bool = true
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if model.reduceTransparency {
            shape.fill(Color(white: 0.22))
        } else if !systemGlass {
            shape.fill(LinearGradient(colors: [.white.opacity(0.30), .white.opacity(0.16)], startPoint: .top, endPoint: .bottom))
                .overlay(shape.stroke(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.12)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
                .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
        } else {
            shape.fill(fill)
                .glassEffect(.regular, in: shape)
                .overlay(shape.stroke(.white.opacity(0.18), lineWidth: 0.8))
        }
    }
}

// MARK: - Ícone de pasta (E7)

struct FolderIcon: View {
    let model: LauncherModel
    let folderID: UUID
    let size: CGFloat

    var body: some View {
        let apps = (model.folder(folderID)?.appIDs ?? []).prefix(9)
        let mini = size * 0.245
        let gap = size * 0.035
        ZStack {
            GlassPlate(model: model, cornerRadius: size * 0.24, systemGlass: false)
            VStack(spacing: gap) {
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: gap) {
                        ForEach(0..<3, id: \.self) { col in
                            let idx = row * 3 + col
                            if idx < apps.count, let id = Array(apps)[safe: idx] {
                                AppIconImage(model: model, appID: id, size: mini)
                            } else {
                                Color.clear.frame(width: mini, height: mini)
                            }
                        }
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .compositingGroup()
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

// MARK: - Pontinhos (B9)

struct PageDots: View {
    let model: LauncherModel
    var body: some View {
        let count = model.pageCount
        if count > 1 {
            // A página atual é uma pílula; durante o gesto a largura acompanha o deslocamento, sem saltos.
            let offset = min(max(model.pageOffset, 0), CGFloat(count - 1))
            ZStack {
                ForEach(0..<count, id: \.self) { i in
                    let c = model.metrics.dotCenter(i, count: count)
                    let nearness = max(0, 1 - abs(offset - CGFloat(i)))
                    Capsule()
                        .fill(.white.opacity(0.35 + 0.65 * nearness))
                        .frame(width: 7 + 13 * nearness, height: 7)
                        .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                        .position(x: c.x, y: c.y)
                }
            }
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Arrastar

struct DragGhost: View {
    let model: LauncherModel
    var body: some View {
        if let d = model.drag {
            let m = model.metrics
            let center = CGPoint(x: d.pointer.x + d.grab.width, y: d.pointer.y + d.grab.height)
            let targetID = model.mergeTargetID
            let creatingFolder = targetID.map { model.layout.apps[$0] != nil } ?? false
            let isMerging = targetID != nil
            Group {
                switch d.item {
                case .app(let id): AppIconImage(model: model, appID: id, size: m.iconSize)
                case .folder(let fid): FolderIcon(model: model, folderID: fid, size: m.iconSize)
                }
            }
            .frame(width: m.iconSize, height: m.iconSize)
            .scaleEffect(creatingFolder ? 0.52 : (isMerging ? 0.64 : 1.1))
            .shadow(color: .black.opacity(isMerging ? 0.25 : 0.4), radius: isMerging ? 8 : 14, y: isMerging ? 4 : 8)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isMerging)
            .position(center)
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Pasta aberta (E3, E4, E6)

struct FolderOverlay: View {
    let model: LauncherModel

    var body: some View {
        if let f = model.openFolder, let g = model.folderGeometry(), let folder = model.folder(f.id) {
            let p = model.folderProgress
            let icon = model.metrics.iconSize
            let target = CGRect(x: f.origin.x - icon / 2, y: f.origin.y - icon / 2, width: icon, height: icon)
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.42 * p).allowsHitTesting(false)
                FolderGenie(progress: Double(p), panel: g.panelRect, target: target, snapshot: model.folderSnapshot,
                            snapshotScale: model.icons.scale, size: model.size) {
                    FolderPanelContent(model: model, folder: folder, state: f, geometry: g, staticPlate: false)
                }
            }
            .frame(width: model.size.width, height: model.size.height, alignment: .topLeading)
            .allowsHitTesting(false)
        }
    }
}

/// Conteúdo do painel da pasta (placa, título, apps e bolinhas), em coordenadas da tela.
/// `staticPlate` troca o Liquid Glass por uma placa desenhada, para poder virar imagem (o vidro não é capturável).
struct FolderPanelContent: View {
    let model: LauncherModel
    let folder: Folder
    let state: OpenFolderState
    let geometry: FolderGeometry
    let staticPlate: Bool

    var body: some View {
        let g = geometry, f = state
        let pages = folder.pages
        let page = min(f.page, max(pages.count - 1, 0))
        let shape = RoundedRectangle(cornerRadius: 34, style: .continuous)
        ZStack(alignment: .topLeading) {
            Group {
                if staticPlate {
                    shape.fill(Color.black.opacity(0.46))
                        .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.16), .white.opacity(0.07)], startPoint: .top, endPoint: .bottom)))
                        .overlay(shape.stroke(.white.opacity(0.2), lineWidth: 0.8))
                } else {
                    GlassPlate(model: model, cornerRadius: 34, fill: .black.opacity(0.42))
                }
            }
            .frame(width: g.panelRect.width, height: g.panelRect.height)
            .position(x: g.panelRect.midX, y: g.panelRect.midY)
            Text(folder.name)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                .lineLimit(1)
                .frame(width: g.titleFrame.width, height: g.titleFrame.height)
                .opacity(model.renaming == .folder(f.id) ? 0 : 1)
                .position(x: g.titleFrame.midX, y: g.titleFrame.midY)
            if pages.indices.contains(page) {
                ForEach(Array(pages[page].enumerated()), id: \.element) { i, id in
                    FolderAppCell(model: model, appID: id, geometry: g, slot: i,
                                  highlighted: !staticPlate && f.highlight == GridPosition(page: page, slot: i))
                }
            }
            if pages.count > 1 {
                ForEach(0..<pages.count, id: \.self) { i in
                    Circle().fill(.white.opacity(i == page ? 1 : 0.35)).frame(width: 7, height: 7)
                        .position(x: g.panelRect.midX + (CGFloat(i) - CGFloat(pages.count - 1) / 2) * 16, y: g.panelRect.maxY - 18)
                }
            }
        }
    }

    /// Foto do painel (só o retângulo dele), usada pelo efeito gênio.
    @MainActor
    static func snapshot(model: LauncherModel) -> CGImage? {
        guard let f = model.openFolder, let g = model.folderGeometry(), let folder = model.folder(f.id) else { return nil }
        let panel = g.panelRect
        let content = FolderPanelContent(model: model, folder: folder, state: f, geometry: g, staticPlate: true)
            .frame(width: model.size.width, height: model.size.height, alignment: .topLeading)
            .offset(x: -panel.minX, y: -panel.minY)
            .frame(width: panel.width, height: panel.height, alignment: .topLeading)
            .clipped()
            .environment(\.colorScheme, ColorScheme.dark)
        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(panel.size)
        renderer.scale = model.icons.scale
        renderer.isOpaque = false
        return renderer.cgImage
    }
}

/// Efeito gênio: enquanto anima, desenha a foto do painel em fatias ao longo de um funil até o ícone da pasta.
/// Com o painel aberto (progresso 1) mostra o conteúdo de verdade, com o vidro e interação.
struct FolderGenie<Content: View>: View, @preconcurrency Animatable {
    var progress: Double
    let panel: CGRect
    let target: CGRect
    let snapshot: CGImage?
    let snapshotScale: CGFloat
    let size: CGSize
    @ViewBuilder let content: () -> Content

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    private var frameAxisLength: CGFloat {
        GenieGeometry.isHorizontal(panel: panel, target: target) ? panel.width : panel.height
    }

    var body: some View {
        if progress >= 0.999 || snapshot == nil {
            // sem foto (ex.: Reduzir movimento), cai no zoom simples a partir do ícone
            let anchor = UnitPoint(x: target.midX / max(size.width, 1), y: target.midY / max(size.height, 1))
            content()
                .scaleEffect(snapshot == nil ? 0.2 + 0.8 * progress : 1, anchor: anchor)
                .opacity(snapshot == nil ? min(1, progress * 1.6) : 1)
        } else if let snapshot {
            // uma fatia a cada ~5 pt do painel; emendas alinhadas aos pixels da tela
            let count = min(max(Int((frameAxisLength / 5).rounded()), 40), 120)
            let frame = GenieGeometry.frame(panel: panel, target: target, progress: progress, strips: count,
                                            pixel: 1 / max(snapshotScale, 1))
            let image = Image(decorative: snapshot, scale: snapshotScale)
            Canvas(opaque: false, rendersAsynchronously: false) { ctx, _ in
                ctx.opacity = frame.opacity
                for strip in frame.strips {
                    let s = strip.source, d = strip.destination
                    // escala que leva o trecho do painel à caixa da fatia (o trapézio recorta as laterais)
                    let sx = d.width / (s.width * panel.width), sy = d.height / (s.height * panel.height)
                    let full = CGRect(x: d.minX - s.minX * panel.width * sx, y: d.minY - s.minY * panel.height * sy,
                                      width: panel.width * sx, height: panel.height * sy)
                    var path = Path()
                    path.addLines(strip.quad)
                    path.closeSubpath()
                    var slice = ctx            // cópia do contexto: recorta sem criar camada extra
                    slice.clip(to: path)
                    slice.draw(image, in: full)
                }
            }
            .frame(width: size.width, height: size.height)
        }
    }
}

struct FolderAppCell: View {
    let model: LauncherModel
    let appID: UUID
    let geometry: FolderGeometry
    let slot: Int
    let highlighted: Bool

    var body: some View {
        let cell = geometry.cellFrame(slot)
        let size = geometry.inner.iconSize
        let isLaunching = model.launchingID == appID
        let renamingThis = model.renaming == .app(appID)
        ZStack {
            if highlighted {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.2))
                    .frame(width: min(cell.width - 6, size + 28), height: geometry.inner.blockHeight + 14)
            }
            VStack(spacing: GridMetrics.labelGap) {
                AppIconImage(model: model, appID: appID, size: size).frame(width: size, height: size)
                ItemLabel(model: model, ref: .app(appID), width: cell.width - 4)
                    .opacity(renamingThis ? 0 : 1)
                    .frame(height: GridMetrics.labelHeight)
            }
            .scaleEffect(isLaunching ? 1.3 : (model.pressed == .app(appID) ? 0.94 : 1))
            .opacity(isLaunching ? 0 : 1)
            .animation(.easeOut(duration: 0.18), value: model.launchingID)
        }
        .frame(width: cell.width, height: cell.height)
        .modifier(Wiggle(active: model.editMode && !model.reduceMotion, seed: Double(abs(appID.hashValue % 100)) / 100))
        .position(x: cell.midX, y: cell.midY)
        .animation(.spring(response: 0.3, dampingFraction: 0.82), value: slot)
    }
}
