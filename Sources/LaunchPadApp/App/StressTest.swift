import AppKit
import SwiftUI
import LaunchPadCore

/// Teste de estresse na tela real (`LAUNCHPAD_STRESS=<segundos>`): abre o launcher, rola as páginas com eventos
/// de trackpad e roda sintéticos, abre/fecha várias vezes e imprime a memória (phys_footprint) a cada segundo.
/// Use com `LAUNCHPAD_DATA_DIR` apontando para uma cópia do layout.
@MainActor
enum StressTest {
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }

    static func scroll(dx: Int32, phase: Int64?, momentum: Int64? = nil, units: CGScrollEventUnit = .pixel) -> NSEvent? {
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 2, wheel1: 0, wheel2: dx, wheel3: 0) else { return nil }
        cg.timestamp = CGEventTimestamp(DispatchTime.now().uptimeNanoseconds)
        if let phase {
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        }
        if let momentum {
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        }
        return NSEvent(cgEvent: cg)
    }

    static func run(controller: AppController, seconds: Double) {
        let wc = controller.windowController
        let root = wc.root
        let start = ProcessInfo.processInfo.systemUptime
        var tick = 0
        var lastPrint = start
        var peak = 0.0
        var direction: Int32 = -1
        var step = 0
        var gestureFrames = 0
        // LAUNCHPAD_STRESS_IMAGE=<arquivo>[|nitido]: testa a imagem escolhida só em memória (não grava os ajustes)
        if let spec = ProcessInfo.processInfo.environment["LAUNCHPAD_STRESS_IMAGE"] {
            let parts = spec.components(separatedBy: "|")
            let dest = controller.dataDirectory.appendingPathComponent("fundo-personalizado.jpg")
            let sem = DispatchSemaphore(value: 0)
            Task.detached { _ = await WallpaperRenderer.importStill(from: URL(fileURLWithPath: parts[0]), to: dest, maxPixel: 3024); sem.signal() }
            sem.wait()
            var s = controller.model.settings
            s.backgroundChoice = .image
            s.customImagePath = dest.path
            s.blurCustomImage = !parts.contains("nitido")
            controller.model.settings = s
            if let screen = NSScreen.main { controller.model.updateDesktopWallpaper(for: screen) }
        }
        // LAUNCHPAD_STRESS_SETTINGS=<aba>: abre os Ajustes nessa aba em vez do launcher (para conferir a tela)
        if let section = ProcessInfo.processInfo.environment["LAUNCHPAD_STRESS_SETTINGS"] {
            controller.openSettings(section: section)
        } else {
            wc.show()
            // LAUNCHPAD_STRESS_GENIE=<0…1>: abre a 1ª pasta da página 1 e congela o efeito gênio nesse ponto
            if let value = ProcessInfo.processInfo.environment["LAUNCHPAD_STRESS_GENIE"].flatMap(Double.init) {
                let model = controller.model
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    let folders = model.layout.folders.keys.compactMap { fid in model.layout.position(of: .folder(fid)).map { (fid, $0) } }
                    guard let (fid, pos) = folders.min(by: { ($0.1.page, $0.1.slot) < ($1.1.page, $1.1.slot) }) else { return }
                    model.showFolder(fid, origin: model.iconCenter(page: pos.page, slot: pos.slot))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        model.folderSnapshot = FolderPanelContent.snapshot(model: model)
                        var t = Transaction(); t.disablesAnimations = true
                        withTransaction(t) { model.folderProgress = CGFloat(value) }
                    }
                }
            }
            // LAUNCHPAD_STRESS_GENIE_BENCH=1: mede a foto do painel e o desenho dos quadros do gênio
            if ProcessInfo.processInfo.environment["LAUNCHPAD_STRESS_GENIE_BENCH"] != nil {
                let model = controller.model
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    let folders = model.layout.folders.keys.compactMap { fid in model.layout.position(of: .folder(fid)).map { (fid, $0) } }
                    guard let (fid, pos) = folders.min(by: { ($0.1.page, $0.1.slot) < ($1.1.page, $1.1.slot) }) else { return }
                    model.showFolder(fid, origin: model.iconCenter(page: pos.page, slot: pos.slot))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        var shots: [Double] = []
                        for _ in 0..<10 {
                            let t0 = CACurrentMediaTime()
                            _ = FolderPanelContent.snapshot(model: model)
                            shots.append((CACurrentMediaTime() - t0) * 1000)
                        }
                        print(String(format: "GENIE foto do painel: média %.1f ms, máx %.1f ms", shots.reduce(0, +) / 10, shots.max() ?? 0))
                        // quadros: força 60 valores de progresso e mede o tempo até a tela atualizar
                        let window = controller.windowController.root.window
                        var frames: [Double] = []
                        for i in 0..<60 {
                            let t0 = CACurrentMediaTime()
                            model.folderProgress = CGFloat(1 - Double(i) / 60)
                            window?.contentView?.layoutSubtreeIfNeeded()
                            window?.displayIfNeeded()
                            CATransaction.flush()
                            frames.append((CACurrentMediaTime() - t0) * 1000)
                        }
                        print("GENIE quadros:", frames.map { String(format: "%.0f", $0) }.joined(separator: " "))
                        let sorted = frames.sorted()
                        print(String(format: "GENIE quadro: mediana %.1f ms, p95 %.1f ms, máx %.1f ms", sorted[30], sorted[56], sorted.last ?? 0))
                    }
                }
            }
            // LAUNCHPAD_STRESS_QUERY=<texto>: digita uma busca (para conferir resultados na tela)
            if let query = ProcessInfo.processInfo.environment["LAUNCHPAD_STRESS_QUERY"] { controller.model.setQuery(query) }
        }
        FileHandle.standardError.write(Data("STRESS start footprint=\(String(format: "%.0f", footprintMB()))MB\n".utf8))
        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { _ in
            MainActor.assumeIsolated {
                let now = ProcessInfo.processInfo.systemUptime
                tick += 1
                let mb = footprintMB()
                peak = max(peak, mb)
                if now - lastPrint >= 1 {
                    lastPrint = now
                    FileHandle.standardError.write(Data(String(format: "STRESS t=%.0fs footprint=%.0fMB peak=%.0fMB page=%d wallpaper=%@ source=%@\n", now - start, mb, peak, controller.model.currentPage, "\(controller.model.wallpaperStatus)", controller.model.wallpaperSource?.rawValue ?? "-").utf8))
                }
                if now - start > seconds {
                    wc.hide(animated: false)
                    FileHandle.standardError.write(Data(String(format: "STRESS end footprint=%.0fMB peak=%.0fMB\n", footprintMB(), peak).utf8))
                    exit(0)
                }
                let mode = ProcessInfo.processInfo.environment["LAUNCHPAD_STRESS_MODE"] ?? ""
                if mode.contains("edit"), wc.isVisible, !controller.model.editMode { controller.model.setEditMode(true) }
                if mode.contains("hidden"), tick == 120 { wc.hide(animated: false) }
                if mode.contains("folder"), tick == 60, let fid = controller.model.layout.folders.keys.first { controller.model.showFolder(fid, origin: CGPoint(x: 400, y: 400)) }
                if mode.contains("idle") || mode.contains("hidden") { return }
                guard wc.isVisible else { if tick % 30 == 0 { wc.show() }; return }
                if mode.contains("fuzz") {
                    fuzz(controller: controller, root: root, tick: tick)
                    return
                }
                // gesto de trackpad: começa, ~14 quadros de movimento, termina; a cada 6 gestos fecha e reabre
                switch gestureFrames {
                case 0:
                    if let e = scroll(dx: 0, phase: 1) { root.scrollWheel(with: e) }
                case 1...14:
                    if let e = scroll(dx: direction * 90, phase: 2) { root.scrollWheel(with: e) }
                case 15:
                    if let e = scroll(dx: 0, phase: 4) { root.scrollWheel(with: e) }
                case 16...26:
                    if let e = scroll(dx: direction * 20, phase: nil, momentum: gestureFrames == 16 ? 1 : (gestureFrames == 26 ? 3 : 2)) { root.scrollWheel(with: e) }
                default: break
                }
                gestureFrames += 1
                if gestureFrames > 40 {
                    gestureFrames = 0
                    step += 1
                    let model = controller.model
                    if model.currentPage >= model.pageCount - 1 { direction = 1 }
                    if model.currentPage <= 0 { direction = -1 }
                    if step % 6 == 0 { wc.hide(animated: true) }
                    if step % 9 == 0, let e = scroll(dx: 0, phase: nil, units: .line) { _ = e; model.goToPage(model.currentPage == 0 ? model.pageCount - 1 : 0) }
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    /// Sequência aleatória (mas reproduzível) de gestos e ações: fases trocadas, deltas enormes, busca, pastas, modo editar.
    static var rng = SystemRandomNumberGenerator()
    static var fuzzPhaseOpen = false
    static var fuzzMouseDown = false
    static var fuzzMouse = CGPoint.zero
    static func fuzz(controller: AppController, root: LauncherRootNSView, tick: Int) {
        let model = controller.model
        let r = Int.random(in: 0..<1000, using: &rng)
        let dx = Int32.random(in: -2400...2400, using: &rng)
        switch r {
        case 0..<300:
            if !fuzzPhaseOpen, let e = scroll(dx: 0, phase: 1) { root.scrollWheel(with: e); fuzzPhaseOpen = true }
            if let e = scroll(dx: dx / 8, phase: 2) { root.scrollWheel(with: e) }
        case 300..<360:
            if let e = scroll(dx: 0, phase: Bool.random() ? 4 : 8) { root.scrollWheel(with: e) }
            fuzzPhaseOpen = false
        case 360..<460:
            if let e = scroll(dx: dx / 20, phase: nil, momentum: Int64([1, 2, 2, 2, 3].randomElement()!)) { root.scrollWheel(with: e) }
        case 460..<560:
            if let e = scroll(dx: dx / 300, phase: nil, units: .line) { root.scrollWheel(with: e) }
        case 560..<580:
            model.goToPage(Int.random(in: -2...(model.pageCount + 2)))
        case 580..<590:
            model.setQuery(["", "a", "sa", "zzzz", "co", ""].randomElement()!)
        case 590..<596:
            if let fid = model.layout.folders.keys.randomElement() { model.showFolder(fid, origin: CGPoint(x: 300, y: 300)) }
        case 596..<603:
            model.closeFolder(animated: Bool.random())
        case 603..<606:
            model.setEditMode(!model.editMode)
        case 606..<609:
            controller.windowController.hide(animated: Bool.random())
        case 609..<615:
            let p = CGPoint(x: CGFloat.random(in: 0...model.size.width), y: CGFloat.random(in: 0...model.size.height))
            _ = model.hit(at: p)
        case 615..<700:
            // arrasto com o mouse: começa num ponto qualquer (ícone ou fundo), anda e solta
            let w = model.size.width, h = model.size.height
            func ev(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: NSPoint(x: p.x, y: h - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: root.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            }
            if !fuzzMouseDown {
                fuzzMouse = CGPoint(x: .random(in: 0...w), y: .random(in: 0...h))
                if let e = ev(.leftMouseDown, fuzzMouse) { root.mouseDown(with: e); fuzzMouseDown = true }
            } else if r < 690 {
                fuzzMouse.x = min(max(fuzzMouse.x + .random(in: -160...160), -50), w + 50)
                fuzzMouse.y = min(max(fuzzMouse.y + .random(in: -60...60), -50), h + 50)
                if let e = ev(.leftMouseDragged, fuzzMouse) { root.mouseDragged(with: e) }
            } else {
                if let e = ev(.leftMouseUp, fuzzMouse) { root.mouseUp(with: e) }
                fuzzMouseDown = false
            }
        default: break
        }
    }
}
