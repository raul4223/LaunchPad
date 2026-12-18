import AppKit
import Observation

/// Cache de ícones já renderizados no tamanho exato da célula (plano 5.5): memória + disco.
/// `image(...)` devolve `nil` na primeira chamada e agenda o carregamento em segundo plano; as views releem
/// quando `revision` muda (agrupado, para não redesenhar a grade a cada ícone).
@MainActor
@Observable
final class IconCache {
    static let shared = IconCache()

    private(set) var revision = 0
    @ObservationIgnored private var memory: [String: CGImage] = [:]
    @ObservationIgnored private var inflight = Set<String>()
    @ObservationIgnored private var bumpScheduled = false
    @ObservationIgnored private let queue = DispatchQueue(label: "dev.raul.launchpad.icons", qos: .userInitiated, attributes: .concurrent)
    /// Escala de pixels (2 em telas Retina).
    @ObservationIgnored var scale: CGFloat = max(2, NSScreen.screens.map(\.backingScaleFactor).max() ?? 2)

    private init() {
        // ícones acompanham o modo claro/escuro (G6): limpa o cache quando a aparência muda
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
                                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.clear() }
        }
    }

    func clear() {
        memory.removeAll()
        inflight.removeAll()
        revision += 1
    }

    private func pixels(_ points: CGFloat) -> Int { max(16, Int((points * scale).rounded())) }

    func image(path: String, points: CGFloat) -> CGImage? {
        _ = revision          // registra a dependência para as views
        let px = pixels(points)
        let key = "\(path)|\(px)"
        if let img = memory[key] { return img }
        if inflight.insert(key).inserted {
            queue.async { [weak self] in
                let img = IconCache.loadOrRender(path: path, px: px)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.inflight.remove(key)
                        if let img { self.memory[key] = img }
                        self.scheduleBump()
                    }
                }
            }
        }
        return nil
    }

    /// Carrega agora, bloqueando (usado na autoverificação para renderizar PNGs completos).
    func preload(paths: [String], points: CGFloat) {
        let px = pixels(points)
        for path in paths {
            let key = "\(path)|\(px)"
            if memory[key] == nil, let img = IconCache.loadOrRender(path: path, px: px) { memory[key] = img }
        }
        revision += 1
    }

    var cachedCount: Int { memory.count }

    private func scheduleBump() {
        guard !bumpScheduled else { return }
        bumpScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            MainActor.assumeIsolated {
                self?.bumpScheduled = false
                self?.revision += 1
            }
        }
    }

    // MARK: Renderização e disco

    nonisolated private static let diskDir: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("dev.raul.launchpad/icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    nonisolated private static func diskURL(path: String, px: Int) -> URL {
        let mtime = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let appearance = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") ?? "Light"
        var h: UInt64 = 14695981039346656037          // FNV-1a
        for b in "v2|\(path)|\(mtime)|\(appearance)".utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return diskDir.appendingPathComponent(String(h, radix: 16) + "-\(px).png")
    }

    nonisolated static func loadOrRender(path: String, px: Int) -> CGImage? {
        let url = diskURL(path: path, px: px)
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) { return img }
        guard let img = render(path: path, px: px) else { return nil }
        if let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, img, nil)
            CGImageDestinationFinalize(dest)
        }
        return img
    }

    /// Caminho do app de verdade: atalhos (links simbólicos e apelidos do Finder) ganham a setinha de atalho
    /// no ícone do sistema. No macOS 26, Safari e alguns apps do sistema em /Applications são links para o cryptex.
    nonisolated static func resolvedPath(_ path: String) -> String {
        var url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        if let target = try? URL(resolvingAliasFileAt: url) { url = target.resolvingSymlinksInPath() }
        return FileManager.default.fileExists(atPath: url.path) ? url.path : path
    }

    nonisolated static func render(path: String, px: Int) -> CGImage? {
        let icon = NSWorkspace.shared.icon(forFile: resolvedPath(path))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        icon.draw(in: NSRect(x: 0, y: 0, width: px, height: px), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }
}
