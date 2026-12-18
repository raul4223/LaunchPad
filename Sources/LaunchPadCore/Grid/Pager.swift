import Foundation
import CoreGraphics

/// Matemática da paginação horizontal (B1, B3–B6). Deslocamentos em "páginas" (1,0 = uma página inteira).
public enum PageMath {
    /// Página de destino ao soltar: a mais próxima, ou a seguinte/anterior se o gesto foi um "flick".
    public static func targetPage(offset: CGFloat, velocity: CGFloat, pageCount: Int, flickVelocity: CGFloat = 0.6) -> Int {
        guard pageCount > 0 else { return 0 }
        var target: Int
        if abs(velocity) > flickVelocity {
            target = velocity > 0 ? Int(floor(offset)) + 1 : Int(ceil(offset)) - 1
        } else {
            target = Int(offset.rounded())
        }
        // um flick nunca pula mais que uma página a partir da mais próxima
        let nearest = Int(offset.rounded())
        target = min(max(target, nearest - 1), nearest + 1)
        return min(max(target, 0), pageCount - 1)
    }

    /// Acompanha o dedo: `deltaPoints` positivo = conteúdo foi para a direita (offset diminui). Resiste nas pontas.
    public static func applyDrag(offset: CGFloat, deltaPoints: CGFloat, pageWidth: CGFloat, pageCount: Int,
                                 resistance: CGFloat = 0.4) -> CGFloat {
        guard pageWidth > 0 else { return offset }
        var d = -deltaPoints / pageWidth
        let maxOffset = CGFloat(max(pageCount - 1, 0))
        if (offset <= 0 && d < 0) || (offset >= maxOffset && d > 0) { d *= resistance }
        else if offset + d < 0 { d = -offset + (d + offset) * resistance }
        else if offset + d > maxOffset { d = (maxOffset - offset) + (d - (maxOffset - offset)) * resistance }
        return offset + d
    }

    /// Mantém o deslocamento dentro de [-0.35, n-1+0.35] (limite do "elástico").
    public static func clampElastic(_ offset: CGFloat, pageCount: Int) -> CGFloat {
        min(max(offset, -0.35), CGFloat(max(pageCount - 1, 0)) + 0.35)
    }

    /// Páginas que precisam estar montadas: a atual ± 1 (plano 5.5), conforme o deslocamento contínuo.
    public static func mountedPages(offset: CGFloat, pageCount: Int) -> ClosedRange<Int>? {
        guard pageCount > 0 else { return nil }
        let lo = max(0, Int(floor(offset)) - 1)
        let hi = min(pageCount - 1, Int(ceil(offset)) + 1)
        return lo <= hi ? lo...hi : nil
    }
}

/// Roda do mouse (sem fases): acumula o delta e vira no máximo uma página por "gesto" (B3).
/// Funciona para rodas de passos (cada clique ≈ 1) e rodas lisas (muitos deltas pequenos).
public struct WheelPager: Sendable {
    public var threshold: CGFloat
    public var lockDuration: TimeInterval
    public var idleReset: TimeInterval
    private var accumulated: CGFloat = 0
    private var lastEvent: TimeInterval = -.infinity
    private var lockedUntil: TimeInterval = -.infinity

    public init(threshold: CGFloat = 1.0, lockDuration: TimeInterval = 0.32, idleReset: TimeInterval = 0.25) {
        self.threshold = threshold
        self.lockDuration = lockDuration
        self.idleReset = idleReset
    }

    /// `delta` positivo = ir para a próxima página. Devolve -1, 0 ou +1.
    public mutating func feed(delta: CGFloat, now: TimeInterval) -> Int {
        if now - lastEvent > idleReset { accumulated = 0 }
        lastEvent = now
        guard now >= lockedUntil else { return 0 }
        // sentido contrário ao acumulado reinicia (o usuário mudou de ideia)
        if accumulated != 0, (accumulated > 0) != (delta > 0) { accumulated = 0 }
        accumulated += delta
        if abs(accumulated) >= threshold {
            let step = accumulated > 0 ? 1 : -1
            accumulated = 0
            lockedUntil = now + lockDuration
            return step
        }
        return 0
    }

    public mutating func reset() { accumulated = 0; lockedUntil = -.infinity; lastEvent = -.infinity }
}

/// Página automática ao arrastar um item até a borda (B7): ~600 ms dentro da zona da borda.
public struct EdgePager: Sendable {
    public enum Direction: Sendable { case previous, next }
    public var dwell: TimeInterval
    public var zoneFraction: CGFloat
    public var repeatInterval: TimeInterval
    private var zoneStart: TimeInterval?
    private var zoneSide: Direction?
    private var lastFire: TimeInterval = -.infinity

    public init(dwell: TimeInterval = 0.6, zoneFraction: CGFloat = 0.04, repeatInterval: TimeInterval = 0.9) {
        self.dwell = dwell
        self.zoneFraction = zoneFraction
        self.repeatInterval = repeatInterval
    }

    public mutating func update(x: CGFloat, width: CGFloat, now: TimeInterval) -> Direction? {
        let zone = max(24, width * zoneFraction)
        let side: Direction? = x <= zone ? .previous : (x >= width - zone ? .next : nil)
        guard let side else { zoneStart = nil; zoneSide = nil; return nil }
        if side != zoneSide { zoneSide = side; zoneStart = now; return nil }
        guard let start = zoneStart else { zoneStart = now; return nil }
        let waited = now - max(start, lastFire)
        let needed = lastFire >= start ? repeatInterval : dwell
        if waited >= needed { lastFire = now; return side }
        return nil
    }

    public mutating func reset() { zoneStart = nil; zoneSide = nil; lastFire = -.infinity }
}
