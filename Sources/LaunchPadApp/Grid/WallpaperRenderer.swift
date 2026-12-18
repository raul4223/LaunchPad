import AppKit
import AVFoundation
import CoreImage
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// De onde veio a imagem do papel de parede (mostrado nos Ajustes).
enum WallpaperSourceKind: String, Sendable {
    case file          // imagem estática lida do disco
    case video         // quadro de um papel de parede em vídeo
    case capture       // captura da janela do papel de parede (sem os ícones da mesa)
}

/// Resultado da preparação do papel de parede.
enum WallpaperOutcome: Sendable {
    case ready(CGImage, WallpaperSourceKind)
    /// O arquivo não pôde ser lido (vídeo de outro app, protegido) e falta a permissão de Gravação de Tela.
    case needsScreenCapture
    case unavailable
}

/// Prepara o papel de parede uma vez, fora da thread principal: lê (imagem, vídeo ou captura da janela do
/// papel de parede), redimensiona/recorta para a tela e desfoca se pedido. Clamp antes do blur mantém as
/// bordas opacas (um perímetro transparente deixava aparecer o que estava por trás).
enum WallpaperRenderer {
    nonisolated private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Arquivo do papel de parede: imagem → ImageIO; vídeo → 1º quadro pelo AVFoundation;
    /// sem leitura (vídeo de app de terceiros, em contêiner protegido) → captura da janela do papel de parede.
    nonisolated static func prepare(url: URL?, displayID: CGDirectDisplayID, size: CGSize, scale: CGFloat, blur: Bool,
                                    allowCapture: Bool = true) async -> WallpaperOutcome {
        let pixelSize = outputPixels(size: size, scale: scale, blur: blur)
        if let url {
            if let image = loadImage(url: url, maxPixel: max(pixelSize.width, pixelSize.height) * 2),
               let out = render(image: image, pixels: pixelSize, blur: blur, outputScale: blur ? min(scale, 1) : scale) {
                return .ready(out, .file)
            }
            if isMovie(url), let frame = await videoFrame(url: url, maxPixel: max(pixelSize.width, pixelSize.height)),
               let out = render(image: frame, pixels: pixelSize, blur: blur, outputScale: blur ? min(scale, 1) : scale) {
                return .ready(out, .video)
            }
        }
        guard allowCapture else { return .unavailable }
        guard CGPreflightScreenCaptureAccess() else { return .needsScreenCapture }
        if let shot = await captureWallpaperWindow(displayID: displayID, pixels: CGSize(width: size.width * scale, height: size.height * scale)),
           let out = render(image: shot, pixels: pixelSize, blur: blur, outputScale: blur ? min(scale, 1) : scale) {
            return .ready(out, .capture)
        }
        return .unavailable
    }

    /// Compatível com a autoverificação: só arquivo de imagem.
    nonisolated static func render(url: URL, size: CGSize, scale: CGFloat, blur: Bool) -> CGImage? {
        let pixels = outputPixels(size: size, scale: scale, blur: blur)
        guard let image = loadImage(url: url, maxPixel: max(pixels.width, pixels.height) * 2) else { return nil }
        return render(image: image, pixels: pixels, blur: blur, outputScale: blur ? min(scale, 1) : scale)
    }

    /// Imagem escolhida pelo usuário: lê a foto (ou o 1º quadro de um vídeo) e grava uma cópia JPEG em `destination`,
    /// limitada a `maxPixel`. Assim o fundo não depende do arquivo original nem de permissão nenhuma.
    nonisolated static func importStill(from url: URL, to destination: URL, maxPixel: Int) async -> Bool {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        var still = loadImage(url: url, maxPixel: maxPixel)
        if still == nil, isMovie(url) { still = await videoFrame(url: url, maxPixel: maxPixel) }
        guard let still else { return false }
        try? FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = destination.deletingLastPathComponent().appendingPathComponent(".fundo-\(UUID().uuidString).jpg")
        guard let dest = CGImageDestinationCreateWithURL(temp as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, still, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { try? FileManager.default.removeItem(at: temp); return false }
        _ = try? FileManager.default.removeItem(at: destination)
        do { try FileManager.default.moveItem(at: temp, to: destination) } catch { return false }
        return true
    }

    // MARK: Fontes

    nonisolated private static func outputPixels(size: CGSize, scale: CGFloat, blur: Bool) -> (width: Int, height: Int) {
        // Um papel de parede desfocado não precisa de resolução Retina.
        let outputScale = blur ? min(scale, 1) : scale
        return (max(1, Int((size.width * outputScale).rounded())), max(1, Int((size.height * outputScale).rounded())))
    }

    nonisolated static func isMovie(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
        return type.conforms(to: .movie) || type.conforms(to: .audiovisualContent)
    }

    nonisolated private static func loadImage(url: URL, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetType(source) != nil,
              CGImageSourceGetCount(source) > 0 else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                                        kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    nonisolated private static func videoFrame(url: URL, maxPixel: Int) async -> CGImage? {
        guard FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity
        return try? await generator.image(at: .zero).image
    }

    /// Captura só a janela do papel de parede da tela pedida (camada abaixo dos ícones da mesa): o resultado
    /// é o papel de parede como está sendo exibido (inclusive os de vídeo), sem pastas nem arquivos da mesa.
    nonisolated private static func captureWallpaperWindow(displayID: CGDirectDisplayID, pixels: CGSize) async -> CGImage? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else { return nil }
        let iconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
        let candidates = content.windows.filter { window in
            window.windowLayer < iconLevel && window.isOnScreen &&
            window.frame.width >= display.frame.width * 0.9 && window.frame.height >= display.frame.height * 0.9 &&
            abs(window.frame.midX - display.frame.midX) < 2 && abs(window.frame.midY - display.frame.midY) < 2
        }
        // a do papel de parede chama-se "Wallpaper" (WindowManager/Dock); se não houver, a de camada mais alta abaixo dos ícones
        let wallpaper = candidates.first { ($0.title ?? "").localizedCaseInsensitiveContains("wallpaper") && !($0.title ?? "").localizedCaseInsensitiveContains("offscreen") }
            ?? candidates.filter { !($0.title ?? "").localizedCaseInsensitiveContains("backstop") }.max { $0.windowLayer < $1.windowLayer }
        guard let wallpaper else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: wallpaper)
        let config = SCStreamConfiguration()
        config.width = max(1, Int(pixels.width))
        config.height = max(1, Int(pixels.height))
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    // MARK: Processamento

    nonisolated private static func render(image: CGImage, pixels: (width: Int, height: Int), blur: Bool, outputScale: CGFloat) -> CGImage? {
        let width = pixels.width, height = pixels.height
        let input = CIImage(cgImage: image)
        guard input.extent.width > 0, input.extent.height > 0 else { return nil }
        let ratio = max(CGFloat(width) / input.extent.width, CGFloat(height) / input.extent.height)
        let scaled = input.transformed(by: CGAffineTransform(scaleX: ratio, y: ratio))
        let originX: CGFloat = scaled.extent.minX + (scaled.extent.width - CGFloat(width)) / 2
        let originY: CGFloat = scaled.extent.minY + (scaled.extent.height - CGFloat(height)) / 2
        let crop = CGRect(x: originX, y: originY, width: CGFloat(width), height: CGFloat(height))
        let fitted = scaled.cropped(to: crop)
        let output = blur
            ? fitted.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 36 * outputScale]).cropped(to: crop)
            : fitted
        return context.createCGImage(output, from: crop)
    }
}

/// Entrada do cache de papéis de parede já preparados.
final class PreparedWallpaper: NSObject {
    let image: NSImage
    let kind: WallpaperSourceKind
    init(image: NSImage, kind: WallpaperSourceKind) {
        self.image = image
        self.kind = kind
    }
}
