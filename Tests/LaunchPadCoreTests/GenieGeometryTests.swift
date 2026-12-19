import CoreGraphics
import Testing
@testable import LaunchPadCore

@Suite("Efeito gênio da pasta")
struct GenieGeometryTests {
    let panel = CGRect(x: 400, y: 200, width: 600, height: 400)
    let iconBelow = CGRect(x: 300, y: 800, width: 80, height: 80)
    let iconRight = CGRect(x: 1400, y: 380, width: 80, height: 80)

    func union(_ f: GenieGeometry.Frame) -> CGRect { f.strips.map(\.destination).reduce(.null) { $0.union($1) } }

    @Test func openPanelIsUndistorted() {
        let f = GenieGeometry.frame(panel: panel, target: iconBelow, progress: 1)
        #expect(f.strips.count == 48 && f.opacity == 1 && !f.horizontal)
        let u = union(f)
        #expect(abs(u.minX - panel.minX) < 0.5 && abs(u.maxX - panel.maxX) < 0.5)
        #expect(abs(u.minY - panel.minY) < 0.5 && abs(u.maxY - panel.maxY) < 0.5)
        // fontes cobrem o painel inteiro, em ordem
        #expect(abs(f.strips.map(\.source.height).reduce(0, +) - 1) < 0.001)
    }

    @Test func closedPanelCollapsesIntoIcon() {
        let f = GenieGeometry.frame(panel: panel, target: iconBelow, progress: 0)
        #expect(f.opacity == 0)
        let u = union(f)
        if !u.isNull { #expect(u.insetBy(dx: -1, dy: -1).intersects(iconBelow) && u.width <= iconBelow.width + 1) }
    }

    @Test func midwayFormsAFunnelTowardTheIcon() {
        let f = GenieGeometry.frame(panel: panel, target: iconBelow, progress: 0.4)
        let first = f.strips.first!.destination, last = f.strips.last!.destination
        #expect(last.width < first.width)                       // estreita perto do ícone
        #expect(last.midX < first.midX)                          // e se inclina para o lado dele (à esquerda)
        #expect(last.maxY <= iconBelow.midY + 0.5)               // nada passa do ícone
        #expect(f.opacity == 1)
    }

    @Test func iconBesidePanelUsesColumns() {
        let f = GenieGeometry.frame(panel: panel, target: iconRight, progress: 0.4)
        #expect(f.horizontal)
        let first = f.strips.first!.destination, last = f.strips.last!.destination
        #expect(last.height < first.height && last.midX > first.midX)
    }

    @Test func progressIsMonotonicInSize() {
        var previous = CGFloat.infinity
        for step in stride(from: 1.0, through: 0.05, by: -0.05) {
            // área realmente coberta pelas fatias (a caixa envolvente cresce na direção do ícone, de propósito)
            let area = GenieGeometry.frame(panel: panel, target: iconBelow, progress: step).strips
                .reduce(CGFloat(0)) { $0 + $1.destination.width * $1.destination.height }
            #expect(area <= previous + 1)
            previous = area
        }
    }

    @Test func iconCoveredByPanelStillCollapses() {
        let inside = CGRect(x: 660, y: 360, width: 80, height: 80)
        let open = union(GenieGeometry.frame(panel: panel, target: inside, progress: 1))
        #expect(abs(open.height - panel.height) < 0.5)
        let f = GenieGeometry.frame(panel: panel, target: inside, progress: 0.05)
        let u = union(f)
        #expect(u.isNull || u.width < panel.width * 0.3)
    }
}
