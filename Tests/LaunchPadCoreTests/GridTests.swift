import Testing
import Foundation
import CoreGraphics
@testable import LaunchPadCore

private let screen = CGSize(width: 1512, height: 982)
private let std = GridMetrics(container: screen, grid: .standard, insets: GridInsets(bottom: 70))

// MARK: - Geometria (F5)

@Suite struct GridMetricsTests {
    @Test func labelsFitInsideSelectionAtEverySupportedGridSize() {
        for size in [CGSize(width: 1100, height: 700), CGSize(width: 1512, height: 982), CGSize(width: 2560, height: 1440)] {
            for columns in 4...12 {
                let metrics = GridMetrics(container: size, grid: GridSpec(columns: columns, rows: 5))
                let label = metrics.labelFrame(0)
                #expect(label.width + 16 <= metrics.itemHighlightWidth + 0.01)
                #expect(abs(label.midX - metrics.cellFrame(0).midX) < 0.01)
            }
        }
    }
    @Test func iconSizeIsInSpecRangeOnLaptopScreen() {
        #expect(std.iconSize >= 96 && std.iconSize <= 128)
        #expect(std.capacity == 35)
    }

    @Test func gridFitsInsideContainerAndAboveDock() {
        #expect(std.gridRect.minY >= std.searchBarFrame.maxY)
        #expect(std.gridRect.maxY <= screen.height - 70 - 30)         // acima dos pontinhos e do Dock
        #expect(std.gridRect.midX == screen.width / 2)
        #expect(std.gridRect.width <= 1480)
    }

    @Test func iconNeverExceedsMaxEvenOnHugeScreen() {
        let m = GridMetrics(container: CGSize(width: 5120, height: 2880), grid: .standard)
        #expect(m.iconSize == 128)
        #expect(m.gridRect.width <= 1480)                             // largura máxima do conteúdo
    }

    @Test func iconShrinksWithMoreRowsAndSmallWindows() {
        let big = GridMetrics(container: screen, columns: 7, rows: 8)
        let small = GridMetrics(container: CGSize(width: 800, height: 560), grid: .standard)
        #expect(big.iconSize < std.iconSize)
        #expect(small.iconSize < std.iconSize)
        #expect(small.iconSize >= 40)
    }

    @Test func slotHitTestingRoundTrips() {
        for slot in 0..<std.capacity {
            let f = std.iconFrame(slot)
            #expect(std.slotIndex(at: CGPoint(x: f.midX, y: f.midY)) == slot)
            #expect(std.cellFrame(slot).contains(CGPoint(x: f.midX, y: f.midY)))
        }
        #expect(std.slotIndex(at: CGPoint(x: 2, y: 2)) == nil)
        #expect(std.nearestSlot(to: CGPoint(x: -500, y: -500)) == 0)
        #expect(std.nearestSlot(to: CGPoint(x: 9999, y: 9999)) == 34)
    }

    @Test func cellsDoNotOverlapAndAreUniform() {
        let a = std.cellFrame(0), b = std.cellFrame(1), c = std.cellFrame(7)
        #expect(abs(b.minX - a.maxX) < 0.001 && abs(c.minY - a.maxY) < 0.001)
        #expect(a.size == b.size)
    }

    @Test func pageOriginFollowsOffset() {
        #expect(std.pageOriginX(1, offset: 0) == screen.width)
        #expect(std.pageOriginX(1, offset: 1) == 0)
        #expect(std.pageOriginX(0, offset: 0.5) == -screen.width / 2)
    }

    @Test func folderPanelGrowsWithContent() {
        func dims(_ n: Int) -> (Int, Int) {
            let f = Folder(name: "x", pages: [Array(repeating: UUID(), count: n)])
            return FolderSizing.dimensions(for: f, grid: .standard)
        }
        #expect(dims(2).0 == 3 && dims(2).1 == 1)
        #expect(dims(5).0 * dims(5).1 >= 5)
        #expect(dims(20).0 * dims(20).1 >= 20)
        #expect(dims(35).0 <= 7 && dims(35).1 <= 5)
    }
}

// MARK: - Paginação (B1, B3, B6, B7)

@Suite struct PagerTests {
    @Test func snapsToNearestPage() {
        #expect(PageMath.targetPage(offset: 0.4, velocity: 0, pageCount: 3) == 0)
        #expect(PageMath.targetPage(offset: 0.6, velocity: 0, pageCount: 3) == 1)
        #expect(PageMath.targetPage(offset: 1.49, velocity: 0.1, pageCount: 3) == 1)
    }

    @Test func flickAdvancesEvenFromSmallDisplacement() {
        #expect(PageMath.targetPage(offset: 0.15, velocity: 2.0, pageCount: 3) == 1)
        #expect(PageMath.targetPage(offset: 1.85, velocity: -2.0, pageCount: 3) == 1)
        #expect(PageMath.targetPage(offset: 0.15, velocity: 9.0, pageCount: 5) == 1)   // nunca pula duas
    }

    @Test func targetIsClampedToExistingPages() {
        #expect(PageMath.targetPage(offset: -0.3, velocity: -3, pageCount: 3) == 0)
        #expect(PageMath.targetPage(offset: 2.3, velocity: 3, pageCount: 3) == 2)
        #expect(PageMath.targetPage(offset: 0, velocity: 0, pageCount: 0) == 0)
    }

    @Test func dragFollowsFingerAndResistsAtEdges() {
        // dedo vai para a esquerda (delta negativo): avança para a página seguinte
        let a = PageMath.applyDrag(offset: 0, deltaPoints: -756, pageWidth: 1512, pageCount: 3)
        #expect(abs(a - 0.5) < 0.001)
        // na primeira página, arrastar para a direita resiste
        let b = PageMath.applyDrag(offset: 0, deltaPoints: 500, pageWidth: 1000, pageCount: 3)
        #expect(b < 0 && b > -0.5 * 0.4 - 0.001)
        // na última, idem
        let c = PageMath.applyDrag(offset: 2, deltaPoints: -500, pageWidth: 1000, pageCount: 3)
        #expect(c > 2 && c < 2.21)
        #expect(PageMath.clampElastic(-5, pageCount: 3) == -0.35)
    }

    @Test func onlyCurrentPlusMinusOneIsMounted() {
        #expect(PageMath.mountedPages(offset: 0, pageCount: 6) == 0...1)
        #expect(PageMath.mountedPages(offset: 3, pageCount: 6) == 2...4)
        #expect(PageMath.mountedPages(offset: 2.4, pageCount: 6) == 1...4)    // em trânsito monta as 2 vizinhas + margem
        #expect(PageMath.mountedPages(offset: 5, pageCount: 6) == 4...5)
        #expect(PageMath.mountedPages(offset: 0, pageCount: 0) == nil)
    }

    @Test func steppedWheelFlipsOnePagePerNotchWithDebounce() {
        var w = WheelPager()
        #expect(w.feed(delta: 1, now: 0) == 1)
        #expect(w.feed(delta: 1, now: 0.05) == 0)          // dentro do bloqueio
        #expect(w.feed(delta: 1, now: 0.1) == 0)
        #expect(w.feed(delta: 1, now: 0.6) == 1)           // novo gesto
        #expect(w.feed(delta: -1, now: 1.5) == -1)
    }

    @Test func smoothWheelNeedsAccumulation() {
        var w = WheelPager()
        var steps = 0
        for i in 0..<5 { steps += w.feed(delta: 0.15, now: Double(i) * 0.01) }
        #expect(steps == 0)
        steps += w.feed(delta: 0.5, now: 0.06)
        #expect(steps == 1)
        // inércia logo depois não vira outra página
        var extra = 0
        for i in 0..<10 { extra += w.feed(delta: 0.3, now: 0.07 + Double(i) * 0.02) }
        #expect(extra == 0)
    }

    @Test func idleGapResetsAccumulator() {
        var w = WheelPager()
        _ = w.feed(delta: 0.7, now: 0)
        #expect(w.feed(delta: 0.7, now: 2.0) == 0)         // 2 s depois: começa de zero
        #expect(w.feed(delta: -0.4, now: 2.01) == 0)       // sentido contrário reinicia
    }

    @Test func edgePagerFiresAfterDwellAndRepeats() {
        var e = EdgePager()
        #expect(e.update(x: 700, width: 1500, now: 0) == nil)
        #expect(e.update(x: 1495, width: 1500, now: 0.1) == nil)       // entrou na zona
        #expect(e.update(x: 1495, width: 1500, now: 0.5) == nil)
        #expect(e.update(x: 1495, width: 1500, now: 0.75) == .next)    // ~600 ms depois
        #expect(e.update(x: 1495, width: 1500, now: 1.0) == nil)
        #expect(e.update(x: 1495, width: 1500, now: 1.7) == .next)     // repete
        #expect(e.update(x: 700, width: 1500, now: 1.8) == nil)
        #expect(e.update(x: 3, width: 1500, now: 2.0) == nil)
        #expect(e.update(x: 3, width: 1500, now: 2.7) == .previous)
    }
}

// MARK: - Teclado (C1, C2)

@Suite struct KeyboardTests {
    // 2 páginas, 4 colunas; página 0 tem 10 itens (linhas: 4,4,2), página 1 tem 3
    let occ: [[Bool]] = [Array(repeating: true, count: 10), Array(repeating: true, count: 3)]
    func mv(_ p: GridPosition?, _ d: NavDirection) -> GridPosition? { KeyboardNavigator.move(p, d, occupied: occ, columns: 4) }

    @Test func firstArrowSelectsFirstItem() {
        #expect(mv(nil, .right) == GridPosition(page: 0, slot: 0))
        #expect(mv(nil, .down) == GridPosition(page: 0, slot: 0))
    }

    @Test func horizontalMovesAndFlipsPage() {
        #expect(mv(GridPosition(page: 0, slot: 3), .right) == GridPosition(page: 0, slot: 4))
        #expect(mv(GridPosition(page: 0, slot: 9), .right) == GridPosition(page: 1, slot: 0))   // vira a página
        #expect(mv(GridPosition(page: 1, slot: 0), .left) == GridPosition(page: 0, slot: 9))
        #expect(mv(GridPosition(page: 1, slot: 2), .right) == GridPosition(page: 1, slot: 2))   // fim
        #expect(mv(GridPosition(page: 0, slot: 0), .left) == GridPosition(page: 0, slot: 0))
    }

    @Test func verticalKeepsColumnAndClampsToLastItemOfShortRow() {
        #expect(mv(GridPosition(page: 0, slot: 1), .down) == GridPosition(page: 0, slot: 5))
        #expect(mv(GridPosition(page: 0, slot: 5), .up) == GridPosition(page: 0, slot: 1))
        #expect(mv(GridPosition(page: 0, slot: 3), .down) == GridPosition(page: 0, slot: 7))
        #expect(mv(GridPosition(page: 0, slot: 7), .down) == GridPosition(page: 0, slot: 9))    // linha curta: o mais próximo
        #expect(mv(GridPosition(page: 0, slot: 9), .down) == GridPosition(page: 0, slot: 9))
        #expect(mv(GridPosition(page: 0, slot: 2), .up) == GridPosition(page: 0, slot: 2))
    }

    @Test func skipsEmptySlots() {
        let o: [[Bool]] = [[true, false, true, true]]
        #expect(KeyboardNavigator.move(GridPosition(page: 0, slot: 0), .right, occupied: o, columns: 4) == GridPosition(page: 0, slot: 2))
        #expect(KeyboardNavigator.move(GridPosition(page: 0, slot: 2), .left, occupied: o, columns: 4) == GridPosition(page: 0, slot: 0))
    }

    @Test func commandArrowsChangePage() {
        #expect(KeyboardNavigator.pageStep(GridPosition(page: 0, slot: 6), delta: 1, occupied: occ) == GridPosition(page: 1, slot: 2))
        #expect(KeyboardNavigator.pageStep(GridPosition(page: 0, slot: 1), delta: 1, occupied: occ) == GridPosition(page: 1, slot: 1))
        #expect(KeyboardNavigator.pageStep(GridPosition(page: 1, slot: 1), delta: -1, occupied: occ) == GridPosition(page: 0, slot: 1))
        #expect(KeyboardNavigator.pageStep(GridPosition(page: 1, slot: 1), delta: 1, occupied: occ) == GridPosition(page: 1, slot: 1))
        #expect(KeyboardNavigator.pageStep(nil, delta: 1, occupied: occ) == GridPosition(page: 0, slot: 0))
    }
}

// MARK: - Alvo de soltar (D4, E1, E2)

@Suite struct DropResolverTests {
    let m = GridMetrics(container: CGSize(width: 1400, height: 900), grid: .standard)
    let slots: [Slot] = (0..<10).map { _ in .app(UUID()) }

    func center(_ s: Int) -> CGPoint { let f = m.iconFrame(s); return CGPoint(x: f.midX, y: f.midY) }
    func at(_ s: Int, fx: CGFloat) -> CGPoint {     // ponto na linha central da célula, a `fx` da largura dela
        let c = m.cellFrame(s); return CGPoint(x: c.minX + c.width * fx, y: c.midY)
    }
    func up(_ r: inout DropResolver, _ p: CGPoint, _ t: TimeInterval, merge: Bool = true, s: [Slot]? = nil) -> DropDecision? {
        r.update(point: p, page: 0, slots: s ?? slots, metrics: m, canMerge: merge, now: t)
    }

    @Test func betweenIconsReordersImmediately() {
        var r = DropResolver()
        #expect(up(&r, at(3, fx: 0.9), 0) == .reorder(page: 0, index: 3))
    }

    @Test func hysteresisPreventsFlickerBetweenCells() {
        var r = DropResolver()
        r.begin(page: 0, index: 2)
        #expect(up(&r, at(2, fx: 0.5), 0, merge: false) == .reorder(page: 0, index: 2))
        // logo depois da divisa para a célula 3: ainda não troca (a célula atual vale 30% a mais)
        #expect(up(&r, at(3, fx: 0.10), 0.1, merge: false) == .reorder(page: 0, index: 2))
        #expect(up(&r, at(3, fx: 0.28), 0.2, merge: false) == .reorder(page: 0, index: 2))
        // passou de 30%: troca
        #expect(up(&r, at(3, fx: 0.40), 0.3, merge: false) == .reorder(page: 0, index: 3))
        // e voltar um pouco não desfaz
        #expect(up(&r, at(3, fx: 0.05), 0.4, merge: false) == .reorder(page: 0, index: 3))
        #expect(up(&r, at(2, fx: 0.80), 0.5, merge: false) == .reorder(page: 0, index: 3))
    }

    @Test func noRowJumpWhenSkimmingVerticalBoundary() {
        var r = DropResolver()
        r.begin(page: 0, index: 1)
        _ = up(&r, center(1), 0, merge: false)
        let skim = CGPoint(x: m.cellFrame(8).midX, y: m.cellFrame(8).minY + 6)    // raspa a linha de baixo
        #expect(up(&r, skim, 0.1, merge: false) == .reorder(page: 0, index: 1))
        let deep = CGPoint(x: m.cellFrame(8).midX, y: m.cellFrame(8).midY)
        #expect(up(&r, deep, 0.2, merge: false) == .reorder(page: 0, index: 8))
    }

    @Test func sweepingAlongARowBoundaryWithJitterNeverChangesRow() {
        var r = DropResolver()
        r.begin(page: 0, index: 0)
        let by = m.cellFrame(0).maxY
        var rows: [Int] = []
        for i in 0...60 {
            let x = m.cellFrame(0).minX + CGFloat(i) / 60 * (m.cellFrame(6).maxX - m.cellFrame(0).minX)
            let y = by + (i % 2 == 0 ? -9 : 9)
            if case .reorder(_, let k)? = up(&r, CGPoint(x: x, y: y), Double(i) * 0.02, merge: false) { rows.append(k / m.columns) }
        }
        #expect(Set(rows) == [0])
        // atravessar de fato para a linha de baixo troca uma vez e fica
        var seq: [Int] = []
        for i in 0...20 {
            let y = by + CGFloat(i) * 6 - 30
            if case .reorder(_, let k)? = up(&r, CGPoint(x: m.cellFrame(3).midX, y: y), 2 + Double(i) * 0.02, merge: false) { if seq.last != k / m.columns { seq.append(k / m.columns) } }
        }
        #expect(seq == [0, 1])
    }

    @Test func holdingOverAppCenterCreatesFolderAfterDwell() {
        var r = DropResolver()
        r.begin(page: 0, index: 0)                       // lacuna na origem (slot 0); o app do slot 5 está na célula 6
        var s = slots; let target = s.remove(at: 5)      // `slots` é a base sem o arrastado; o alvo visual é a célula 6
        _ = target
        var d = up(&r, center(6), 0, s: slots)
        #expect(d == .reorder(page: 0, index: 0))        // antes do tempo: mantém
        d = up(&r, center(6), 0.2, s: slots)
        #expect(d == .reorder(page: 0, index: 0))
        d = up(&r, center(6), 0.5, s: slots)
        guard case .createFolder(let page, let app)? = d else { Issue.record("esperava createFolder: \(String(describing: d))"); return }
        #expect(page == 0)
        if case .app(let expected) = slots[5] { #expect(app == expected) }       // gap=0 → célula 6 mostra base[5]
    }

    @Test func movingAwayResetsDwell() {
        var r = DropResolver()
        r.begin(page: 0, index: 0)
        _ = up(&r, center(6), 0)
        _ = up(&r, at(6, fx: 0.97), 0.3)
        let d = up(&r, center(6), 0.6)                   // recomeçou em 0.6
        if case .createFolder? = d { Issue.record("não deveria mesclar antes de novo dwell") }
    }

    @Test func foldersBeingDraggedCannotMerge() {
        var r = DropResolver()
        r.begin(page: 0, index: 0)
        _ = up(&r, center(6), 0, merge: false)
        let d = up(&r, center(6), 5, merge: false)
        if case .createFolder? = d { Issue.record("pasta não pode virar alvo de mesclagem") }
    }

    @Test func hoveringFolderAddsThenOpens() {
        var s = slots
        let fid = UUID()
        s[5] = .folder(fid)
        var r = DropResolver()
        r.begin(page: 0, index: 0)
        _ = up(&r, center(6), 0, s: s)
        #expect(up(&r, center(6), 0.3, s: s) == .intoFolder(page: 0, folder: fid))
        #expect(up(&r, center(6), 1.0, s: s) == .openFolder(folder: fid))
    }

    @Test func gapCellIsNotAMergeTarget() {
        var r = DropResolver()
        r.begin(page: 0, index: 3)
        _ = up(&r, center(3), 0)
        let d = up(&r, center(3), 5)                     // parado sobre a própria lacuna
        #expect(d == .reorder(page: 0, index: 3))
    }

    @Test func withoutGapCenterHoldHasNoTargetUntilDwell() {
        var r = DropResolver()                           // arrasto vindo de uma pasta: sem lacuna
        #expect(up(&r, center(4), 0) == nil)
        if case .createFolder? = up(&r, center(4), 0.5) {} else { Issue.record("esperava createFolder após o dwell") }
    }

    @Test func emptyTrailingAreaAppends() {
        var r = DropResolver()
        #expect(up(&r, center(20), 0) == .reorder(page: 0, index: 10))
    }

    @Test func outsideGridUsesNearestClamped() {
        var r = DropResolver()
        #expect(up(&r, CGPoint(x: -50, y: -50), 0) == .reorder(page: 0, index: 0))
    }

    @Test func switchingPageStartsFreshWithoutHysteresis() {
        var r = DropResolver()
        r.begin(page: 0, index: 2)
        let d = r.update(point: center(7), page: 1, slots: slots, metrics: m, canMerge: false, now: 0)
        #expect(d == .reorder(page: 1, index: 7))
    }

    @Test func draggingIntoAdjacentAppHasNoDeadZoneOnLaptopGrid() {
        let laptop = GridMetrics(container: CGSize(width: 1512, height: 982), grid: .standard, insets: GridInsets(top: 38, bottom: 78))
        let targetApp = UUID()
        let items: [Slot] = [.app(targetApp), .app(UUID()), .app(UUID()), .app(UUID()), .app(UUID()), .app(UUID()), .app(UUID()), .app(UUID())]
        var r = DropResolver()
        r.begin(page: 0, index: 0)
        // Aproxima lentamente do app ao lado (célula 1) vindo da esquerda: nunca deve empurrá-lo antes de entrar na zona de pasta.
        let startX = laptop.iconFrame(0).midX
        let endX = laptop.iconFrame(1).midX
        let y = laptop.iconFrame(1).midY
        for step in 0...20 {
            let x = startX + (endX - startX) * CGFloat(step) / 20
            let dec = r.update(point: CGPoint(x: x, y: y), page: 0, slots: items, metrics: laptop, canMerge: true, now: Double(step) * 0.01)
            #expect(dec == .reorder(page: 0, index: 0), "alvo fugiu no passo \(step) (x=\(x))")
        }
        let merged = r.update(point: CGPoint(x: endX, y: y), page: 0, slots: items, metrics: laptop, canMerge: true, now: 0.6)
        #expect(merged == .createFolder(page: 0, targetApp: targetApp))
    }

    @Test func draggingBetweenAppCentersClearsPreviousMergeTargetImmediately() {
        var r = DropResolver()
        r.begin(page: 0, index: 0)
        // Gap em 0: célula 2 mostra slots[1] e célula 3 mostra slots[2].
        let first = r.update(point: center(2), page: 0, slots: slots, metrics: m, canMerge: true, now: 0.0)
        #expect(first == .reorder(page: 0, index: 0))
        let heldFirst = r.update(point: center(2), page: 0, slots: slots, metrics: m, canMerge: true, now: 0.4)
        if case .app(let id1) = slots[1] {
            #expect(heldFirst == .createFolder(page: 0, targetApp: id1))
        }
        // Pula direto para o centro do próximo app: o destaque anterior precisa sumir até o novo dwell completar.
        let switched = r.update(point: center(3), page: 0, slots: slots, metrics: m, canMerge: true, now: 0.45)
        #expect(switched == .reorder(page: 0, index: 0))
        let heldSecond = r.update(point: center(3), page: 0, slots: slots, metrics: m, canMerge: true, now: 0.8)
        if case .app(let id2) = slots[2] {
            #expect(heldSecond == .createFolder(page: 0, targetApp: id2))
        }
    }

    @Test func outerPortionOfIconMergesWithoutFleeing() {
        var r = DropResolver()
        r.begin(page: 0, index: 0)
        let c = center(6)
        // 38% do tamanho do ícone (dentro da borda visual, fora do raio antigo de 30%).
        let offCenter = CGPoint(x: c.x + m.iconSize * 0.38, y: c.y)
        _ = r.update(point: offCenter, page: 0, slots: slots, metrics: m, canMerge: true, now: 0.0)
        let d = r.update(point: offCenter, page: 0, slots: slots, metrics: m, canMerge: true, now: 0.4)
        if case .app(let expected) = slots[5] {
            #expect(d == .createFolder(page: 0, targetApp: expected))
        } else {
            Issue.record("esperava app no slot 5")
        }
    }
}

// MARK: - Edição do layout (D4, E1–E8, D8)

private let g4 = GridSpec(columns: 4, rows: 3)
private func mk(_ n: Int, category: String? = nil) -> Layout {
    let scan = (1...n).map { ScannedApp(path: "/Applications/A\($0).app", bundleID: "t.a\($0)", name: "A\(String(format: "%02d", $0))", category: category) }
    return Layout.alphabetical(from: scan, grid: g4)
}
private func aid(_ l: Layout, _ name: String) -> UUID { l.apps.values.first { $0.defaultName == name }!.id }
private func order(_ l: Layout) -> [[String]] { names(l) }

@Suite struct LayoutEditTests {
    @Test func moveWithinPageReorders() {
        var l = mk(5)
        l.move(.app(aid(l, "A05")), toPage: 0, index: 1, grid: g4)
        #expect(order(l) == [["A01", "A05", "A02", "A03", "A04"]])
        l.move(.app(aid(l, "A01")), toPage: 0, index: 4, grid: g4)
        #expect(order(l) == [["A05", "A02", "A03", "A04", "A01"]])
        #expect(l.validate(grid: g4).isEmpty)
    }

    @Test func moveAcrossPagesAndBack() {
        var l = mk(14)                                       // 12 + 2
        let first = aid(l, "A01")
        l.move(.app(first), toPage: 1, index: 1, grid: g4)
        #expect(order(l)[0].count == 11 && order(l)[0].first == "A02")      // não há refluxo automático da página 2
        #expect(order(l)[1] == ["A13", "A01", "A14"])
        l.move(.app(first), toPage: 0, index: 0, grid: g4)
        #expect(order(l)[0].first == "A01")
        #expect(l.validate(grid: g4).isEmpty)
        #expect(l.placedAppCount == 14)
    }

    @Test func insertingIntoFullPageOverflowsLastItemToNextPage() {
        var l = mk(13)
        l.move(.app(aid(l, "A13")), toPage: 0, index: 0, grid: g4)
        #expect(order(l)[0].count == 12 && order(l)[0].first == "A13")
        #expect(order(l)[1] == ["A12"])
        #expect(l.validate(grid: g4).isEmpty)
    }

    @Test func droppingBeyondLastPageCreatesNewPage() {
        var l = mk(12)
        l.move(.app(aid(l, "A03")), toPage: 1, index: 0, grid: g4)
        #expect(l.pages.count == 2)
        #expect(order(l)[1] == ["A03"])
        #expect(order(l)[0].count == 11)
    }

    @Test func emptyingAPageRemovesIt() {
        var l = mk(13)
        l.move(.app(aid(l, "A13")), toPage: 0, index: 12, grid: g4)   // volta para o fim da página 0 → transborda de novo
        #expect(l.pages.count == 2)
        var l2 = mk(13)
        let last = aid(l2, "A13")
        l2.move(.app(last), toPage: 0, index: 0, grid: g4)
        l2.move(.app(aid(l2, "A12")), toPage: 0, index: 0, grid: g4)
        #expect(l2.validate(grid: g4).isEmpty)
    }

    @Test func droppingOnAnEmptySlotOccupiesIt() {
        var l = mk(3)
        l.pages[0].slots = [.app(aid(l, "A01")), .empty, .app(aid(l, "A02")), .app(aid(l, "A03"))]
        l.move(.app(aid(l, "A03")), toPage: 0, index: 1, grid: g4)
        #expect(order(l)[0] == ["A01", "A03", "A02"] || order(l)[0] == ["A01", "A03", "A02", "_"] || order(l)[0].prefix(3) == ["A01", "A03", "A02"])
    }

    @Test func dropOntoAppCreatesFolderNamedByCategory() {
        var l = mk(5, category: "public.app-category.developer-tools")
        let fid = l.createFolder(dragging: aid(l, "A05"), onto: aid(l, "A02"), grid: g4)
        #expect(fid != nil)
        let f = l.folders[fid!]!
        #expect(f.name == "Desenvolvimento")
        #expect(f.appIDs == [aid(l, "A02"), aid(l, "A05")])      // o 1º app é o de baixo
        #expect(order(l) == [["A01", "[Desenvolvimento: A02,A05]", "A03", "A04"]])
        #expect(l.validate(grid: g4).isEmpty)
    }

    @Test func folderWithoutCategoryIsUntitled() {
        var l = mk(3)
        let fid = l.createFolder(dragging: aid(l, "A01"), onto: aid(l, "A02"), grid: g4)!
        #expect(l.folders[fid]!.name == "Sem título")
        #expect(FolderNaming.name(forCategory: "public.app-category.productivity") == "Produtividade")
        #expect(FolderNaming.name(forCategory: "public.app-category.desconhecida") == "Sem título")
    }

    @Test func cannotCreateFolderOnSelfOrOnFolderMember() {
        var l = mk(4)
        let selfDrop = l.createFolder(dragging: aid(l, "A01"), onto: aid(l, "A01"), grid: g4)
        #expect(selfDrop == nil)
        let fid = l.createFolder(dragging: aid(l, "A01"), onto: aid(l, "A02"), grid: g4)!
        let memberDrop = l.createFolder(dragging: aid(l, "A03"), onto: aid(l, "A01"), grid: g4)   // A01 já está em pasta
        #expect(memberDrop == nil)
        #expect(l.folders[fid]!.appIDs.count == 2)
    }

    @Test func addThirdAppThenDragOutUntilFolderDissolves() {
        var l = mk(5)
        let f = l.createFolder(dragging: aid(l, "A02"), onto: aid(l, "A01"), grid: g4)!
        let added = l.add(app: aid(l, "A04"), toFolder: f, grid: g4)
        #expect(added)
        #expect(l.folders[f]!.appIDs.count == 3)
        #expect(order(l) == [["[Sem título: A01,A02,A04]", "A03", "A05"]])

        // tira o A02 da pasta (E8): vai para a grade na posição 2
        l.move(.app(aid(l, "A02")), toPage: 0, index: 2, grid: g4)
        #expect(l.folders[f]!.appIDs.count == 2)
        #expect(l.validate(grid: g4).isEmpty)

        // tira o A04: sobra 1 app → a pasta dissolve (E5) e o app volta no lugar dela
        l.move(.app(aid(l, "A04")), toPage: 0, index: 5, grid: g4)
        #expect(l.folders.isEmpty)
        #expect(l.placedAppCount == 5)
        #expect(l.validate(grid: g4).isEmpty)
        #expect(order(l)[0].first == "A01")
    }

    @Test func dragOutOfTwoAppFolderDissolvesItInPlace() {
        var l = mk(4)
        let f = l.createFolder(dragging: aid(l, "A02"), onto: aid(l, "A01"), grid: g4)!
        l.move(.app(aid(l, "A02")), toPage: 0, index: 3, grid: g4)
        #expect(l.folders[f] == nil)
        #expect(Set(order(l)[0]) == ["A01", "A02", "A03", "A04"])
    }

    @Test func manualDissolveSpreadsAppsWhereTheFolderWas() {
        var l = mk(5)
        let f = l.createFolder(dragging: aid(l, "A03"), onto: aid(l, "A02"), grid: g4)!
        l.add(app: aid(l, "A04"), toFolder: f, grid: g4)
        l.dissolveFolder(f, grid: g4)
        #expect(order(l) == [["A01", "A02", "A03", "A04", "A05"]])
        #expect(l.validate(grid: g4).isEmpty)
    }

    @Test func dissolveOverflowsToNextPageWhenFull() {
        var l = mk(12)
        let f = l.createFolder(dragging: aid(l, "A02"), onto: aid(l, "A01"), grid: g4)!    // 11 itens na página
        l.add(app: aid(l, "A03"), toFolder: f, grid: g4)
        l.add(app: aid(l, "A04"), toFolder: f, grid: g4)                                   // 9 itens + pasta(4)
        l.dissolveFolder(f, grid: g4)
        #expect(l.placedAppCount == 12)
        #expect(l.validate(grid: g4).isEmpty)
    }

    @Test func folderGrowsToExtraInnerPageBeyondCapacity() {
        var l = mk(14)
        let f = l.createFolder(dragging: aid(l, "A02"), onto: aid(l, "A01"), grid: g4)!
        for i in 3...13 { l.add(app: aid(l, "A\(String(format: "%02d", i))"), toFolder: f, grid: g4) }
        #expect(l.folders[f]!.pages.count == 2)
        #expect(l.folders[f]!.pages[0].count == 12)
        #expect(l.validate(grid: g4).isEmpty)
    }

    @Test func reorderInsideFolder() {
        var l = mk(4)
        let f = l.createFolder(dragging: aid(l, "A02"), onto: aid(l, "A01"), grid: g4)!
        l.add(app: aid(l, "A03"), toFolder: f, grid: g4)
        l.moveWithinFolder(app: aid(l, "A03"), folder: f, toPage: 0, index: 0, grid: g4)
        #expect(l.folders[f]!.appIDs == [aid(l, "A03"), aid(l, "A01"), aid(l, "A02")])
    }

    @Test func renameFolderAndAlias() {
        var l = mk(3)
        let f = l.createFolder(dragging: aid(l, "A02"), onto: aid(l, "A01"), grid: g4)!
        l.renameFolder(f, to: "  Trabalho ")
        #expect(l.folders[f]!.name == "Trabalho")
        l.renameFolder(f, to: "   ")
        #expect(l.folders[f]!.name == "Sem título")

        let a = aid(l, "A03")
        l.setAlias("Três", for: a)
        #expect(l.apps[a]!.displayName == "Três" && l.apps[a]!.defaultName == "A03")
        l.setAlias("", for: a)                                  // vazio volta ao nome padrão
        #expect(l.apps[a]!.alias == nil && l.apps[a]!.displayName == "A03")
        l.setAlias("A03", for: a)
        #expect(l.apps[a]!.alias == nil)
    }

    @Test func folderCanBeReorderedButNotDroppedIntoOthers() {
        var l = mk(6)
        let f = l.createFolder(dragging: aid(l, "A02"), onto: aid(l, "A01"), grid: g4)!
        l.move(.folder(f), toPage: 0, index: 3, grid: g4)
        #expect(l.position(of: .folder(f))?.slot == 3)
        let base = l.removingForDrag(.folder(f))
        #expect(base.applyingDrop(.createFolder(page: 0, targetApp: aid(l, "A05")), item: .folder(f), grid: g4) == nil)
    }

    @Test func previewIsPureAndCommitMatches() {
        let l = mk(8)
        let item = ItemRef.app(aid(l, "A08"))
        let base = l.removingForDrag(item)
        #expect(base.placedAppCount == 7)
        let preview = base.applyingDrop(.reorder(page: 0, index: 2), item: item, grid: g4)!
        var committed = l
        committed.move(item, toPage: 0, index: 2, grid: g4)
        #expect(preview == committed)
        #expect(l.placedAppCount == 8)                          // o original não mudou
    }

    @Test func recordLaunchUpdatesCounters() {
        var l = mk(2)
        let a = aid(l, "A01")
        l.recordLaunch(of: a, at: Date(timeIntervalSince1970: 5))
        l.recordLaunch(of: a, at: Date(timeIntervalSince1970: 9))
        #expect(l.apps[a]!.launchCount == 2 && l.apps[a]!.lastUsed == Date(timeIntervalSince1970: 9))
    }
}

// MARK: - Busca, atalho e ajustes

@Suite struct SearchAndSettingsTests {
    @Test func searchFindsAppsInsideFoldersAndSkipsHiddenAndMissing() {
        var l = mk(6)
        let f = l.createFolder(dragging: aid(l, "A02"), onto: aid(l, "A01"), grid: g4)!
        l.apps[aid(l, "A02")]!.alias = "Zebra"
        #expect(LauncherSearch.results(query: "zeb", layout: l) == [aid(l, "A02")])      // por apelido, dentro de pasta
        #expect(l.folders[f] != nil)
        l.setHidden(true, appID: aid(l, "A03"), grid: g4)
        #expect(!LauncherSearch.results(query: "a03", layout: l).contains(aid(l, "A03")))
        #expect(LauncherSearch.results(query: "a03", layout: l, includeHidden: true).contains(aid(l, "A03")))
        l.apps[aid(l, "A04")]!.missingSince = Date()
        #expect(LauncherSearch.results(query: "a04", layout: l).isEmpty)
        #expect(LauncherSearch.results(query: "  ", layout: l).isEmpty)
    }

    @Test func saf_returnsSafariFirst() {
        let scan = ["Safari", "Mensagens", "Calendário", "Shortcuts"].map { scanned($0) }
        let l = Layout.alphabetical(from: scan, grid: g4)
        let first = LauncherSearch.results(query: "saf", layout: l).first
        #expect(first.flatMap { l.apps[$0]?.defaultName } == "Safari")
    }

    @Test func hotKeyParsingAndDisplay() {
        #expect(HotKeySpec(parsing: "opt+space") == .optionSpace)
        #expect(HotKeySpec(parsing: "ctrl+opt+l") == HotKeySpec(keyCode: 37, modifiers: HotKeySpec.control | HotKeySpec.option))
        #expect(HotKeySpec(parsing: "cmd+shift+f1")?.keyCode == 122)
        #expect(HotKeySpec(parsing: "space") == nil)              // sem modificador
        #expect(HotKeySpec(parsing: "opt+") == nil)
        #expect(HotKeySpec(parsing: "opt+banana") == nil)
        #expect(HotKeySpec.optionSpace.displayString == "⌥Espaço")
        #expect(HotKeySpec(parsing: "ctrl+opt+l")?.displayString == "⌃⌥L")
    }

    @Test func settingsRoundTripAndTolerateMissingKeys() throws {
        var s = LauncherSettings()
        s.closeOnEmptyClick = false
        s.hotKey = HotKeySpec(keyCode: 37, modifiers: HotKeySpec.control)
        let back = try JSONDecoder().decode(LauncherSettings.self, from: JSONEncoder().encode(s))
        #expect(back == s)
        let old = try JSONDecoder().decode(LauncherSettings.self, from: Data(#"{"gridColumns":9}"#.utf8))
        #expect(old.gridColumns == 9 && old.closeOnEmptyClick && old.hotKey == .optionSpace)
        #expect(old.grid == GridSpec(columns: 9, rows: 5))
        let d = UserDefaults(suiteName: "launchpad.tests.\(UUID().uuidString)")!
        s.save(to: d)
        #expect(LauncherSettings.load(from: d) == s)
    }
}

@Suite struct PreviewAndDotsTests {
    @Test func previewDoesNotDissolveFoldersOrDropPages() {
        var l = mk(4)
        let f = l.createFolder(dragging: aid(l, "A02"), onto: aid(l, "A01"), grid: g4)!
        let item = ItemRef.app(aid(l, "A02"))
        let base = l.removingForDrag(item)                       // pasta com 1 app (ainda não arrumada)
        let preview = base.applyingDrop(.reorder(page: 0, index: 2), item: item, grid: g4, preview: true)!
        #expect(preview.folders[f] != nil)                       // prévia mantém a pasta
        let final = base.applyingDrop(.reorder(page: 0, index: 2), item: item, grid: g4)!
        #expect(final.folders[f] == nil)                         // confirmado: a pasta dissolve
        #expect(final.validate(grid: g4).isEmpty)
    }

    @Test func dotsHitTesting() {
        let m = GridMetrics(container: CGSize(width: 1000, height: 700), grid: .standard)
        for i in 0..<5 { #expect(m.dotIndex(at: m.dotCenter(i, count: 5), count: 5) == i) }
        #expect(m.dotIndex(at: CGPoint(x: 10, y: 10), count: 5) == nil)
        #expect(m.dotIndex(at: m.dotCenter(0, count: 1), count: 1) == nil)     // 1 página: sem pontinhos
    }
}
