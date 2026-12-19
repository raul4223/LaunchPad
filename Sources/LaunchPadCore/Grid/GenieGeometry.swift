import CoreGraphics

/// Geometria do efeito gênio (como minimizar uma janela no Dock): o painel é cortado em fatias e cada fatia
/// é estreitada e deslocada ao longo de um funil que termina no ícone de destino.
/// `progress` 1 = painel inteiro; 0 = engolido pelo ícone. Abrir é o mesmo caminho ao contrário.
public enum GenieGeometry {
    public struct Strip: Equatable, Sendable {
        /// Trecho do painel, em coordenadas normalizadas (0…1) do próprio painel.
        public let source: CGRect
        /// Onde a fatia é desenhada, em coordenadas da tela (caixa envolvente do trapézio).
        public let destination: CGRect
        /// Trapézio da fatia (4 cantos, em ordem), para laterais lisas em vez de escadinha.
        public let quad: [CGPoint]
    }

    public struct Frame: Equatable, Sendable {
        public let strips: [Strip]
        /// Opacidade geral (some só no finzinho, quando já cabe no ícone).
        public let opacity: Double
        /// `true` quando as fatias são colunas (ícone ao lado do painel, não acima/abaixo).
        public let horizontal: Bool
    }

    static func smooth(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }

    static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: Double) -> CGFloat { a + (b - a) * CGFloat(t) }

    static func transpose(_ r: CGRect) -> CGRect { CGRect(x: r.minY, y: r.minX, width: r.height, height: r.width) }

    /// O funil segue o eixo em que o ícone está mais afastado do painel.
    public static func isHorizontal(panel: CGRect, target: CGRect) -> Bool {
        let gapY = max(panel.minY - target.maxY, target.minY - panel.maxY, 0)
        let gapX = max(panel.minX - target.maxX, target.minX - panel.maxX, 0)
        return gapX > gapY
    }

    /// `pixel` alinha as emendas entre fatias à grade de pixels (ex.: 0,5 numa tela Retina), o que evita
    /// linhas mais escuras onde duas fatias translúcidas se encostam.
    public static func frame(panel: CGRect, target: CGRect, progress: Double, strips count: Int = 48, pixel: CGFloat = 0) -> Frame {
        let horizontal = isHorizontal(panel: panel, target: target)
        let p = horizontal ? transpose(panel) : panel
        let t = horizontal ? transpose(target) : target
        let c = 1 - min(max(progress, 0), 1)                   // 0 aberto → 1 fechado
        let funnel = smooth(c / 0.45)                          // 1ª parte: as laterais se curvam até o ícone
        let slide = smooth((c - 0.2) / 0.8)                    // 2ª parte: o conteúdo escorre pelo funil
        let towardsMax = t.midY >= p.midY                      // ícone abaixo do painel (no eixo do funil)
        let dir: CGFloat = towardsMax ? 1 : -1
        let far = towardsMax ? p.minY : p.maxY                 // borda do painel mais longe do ícone
        let sink = t.midY
        let length = max(abs(sink - far), 1)
        let n = max(count, 1)

        func position(_ v: Double) -> CGFloat {
            let base = far + dir * CGFloat(v) * p.height
            if dir * (base - sink) <= 0 {
                let moved = base + dir * CGFloat(slide) * length
                return dir > 0 ? min(moved, sink) : max(moved, sink)
            }
            return lerp(base, sink, slide)                     // trecho que já começa depois do ícone
        }
        func edges(at y: CGFloat) -> (CGFloat, CGFloat) {
            let s = smooth(Double((y - far) * dir / length))
            let left = lerp(p.minX, lerp(p.minX, t.minX, s), funnel)
            let right = lerp(p.maxX, lerp(p.maxX, t.maxX, s), funnel)
            return (left, right)
        }

        var strips: [Strip] = []
        strips.reserveCapacity(n)
        for i in 0..<n {
            let v0 = Double(i) / Double(n), v1 = Double(i + 1) / Double(n)
            func snapped(_ y: CGFloat) -> CGFloat { pixel > 0 ? (y / pixel).rounded() * pixel : y }
            let y0 = snapped(position(v0)), y1 = snapped(position(v1))
            let top = min(y0, y1), height = abs(y1 - y0)
            guard height > 0.01 else { continue }
            let (l0, r0) = edges(at: y0), (l1, r1) = edges(at: y1)
            let left = min(l0, l1), right = max(r0, r1)
            let srcTop = towardsMax ? v0 : 1 - v1
            var source = CGRect(x: 0, y: srcTop, width: 1, height: v1 - v0)
            var destination = CGRect(x: left, y: top, width: max(right - left, 0.5), height: height)
            var quad = [CGPoint(x: l0, y: y0), CGPoint(x: r0, y: y0), CGPoint(x: r1, y: y1), CGPoint(x: l1, y: y1)]
            if horizontal {
                source = transpose(source); destination = transpose(destination)
                quad = quad.map { CGPoint(x: $0.y, y: $0.x) }
            }
            strips.append(Strip(source: source, destination: destination, quad: quad))
        }
        let opacity = c > 0.9 ? max(0, (1 - c) / 0.1) : 1
        return Frame(strips: strips, opacity: opacity, horizontal: horizontal)
    }
}
