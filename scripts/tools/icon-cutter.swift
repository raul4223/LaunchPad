// icon-cutter: recorta o ícone por GEOMETRIA (máscara de superelipse), sem olhar a cor do fundo.
// Uso: icon-cutter <entrada.png> <saida.png> [--canvas 1024] [--icon 824] [--inset 3.5]
//
// 1. Mede a borda real do ícone varrendo a luminância (pico de gradiente) a partir das 4 bordas.
// 2. Usa uma forma de lados retos com cantos superelípticos (raio e expoente medidos no ícone escuro).
// 3. Desenha o ícone dentro do clip da superelipse num canvas transparente, com o squircle
//    ocupando `icon` px e centralizado (margem padrão de ícone do macOS).
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

func fail(_ m: String) -> Never { FileHandle.standardError.write(Data((m + "\n").utf8)); exit(1) }

var args = Array(CommandLine.arguments.dropFirst())
func opt(_ name: String, _ def: Double) -> Double {
    if let i = args.firstIndex(of: name), i + 1 < args.count, let v = Double(args[i + 1]) {
        args.removeSubrange(i...(i + 1)); return v
    }
    return def
}
let canvas = Int(opt("--canvas", 1024))
let iconSide = opt("--icon", 824)
let inset = opt("--inset", 3.5)
let explicitLeft = opt("--left", -1), explicitTop = opt("--top", -1), explicitSide = opt("--side", -1)
let cornerFrac = opt("--radius", 0.248), cornerExp = opt("--exp", 2.1)
guard args.count == 2 else { fail("uso: icon-cutter <entrada.png> <saida.png> [--canvas N] [--icon N] [--inset N]") }

guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[0]) as CFURL, nil),
      let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { fail("não consegui abrir \(args[0])") }
let w = img.width, h = img.height
var px = [UInt8](repeating: 0, count: w * h * 4)
do {
    let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
}
func lum(_ x: Int, _ y: Int) -> Double {
    let i = (y * w + x) * 4
    return 0.299 * Double(px[i]) + 0.587 * Double(px[i + 1]) + 0.114 * Double(px[i + 2])
}
/// Posição (em passos) do maior gradiente de luminância ao longo de um raio.
func peak(_ sx: Int, _ sy: Int, _ dx: Int, _ dy: Int, _ n: Int) -> Int {
    var best = -1.0, bi = 1
    for i in 1..<n {
        let ax = sx + dx * (i + 1), ay = sy + dy * (i + 1), bx = sx + dx * (i - 1), by = sy + dy * (i - 1)
        guard (0..<w).contains(ax), (0..<h).contains(ay), (0..<w).contains(bx), (0..<h).contains(by) else { break }
        let g = abs(lum(ax, ay) - lum(bx, by))
        if g > best { best = g; bi = i }
    }
    return bi
}
let margin = 30, span = 140
let offsets = [-200, -100, 0, 100, 200]
func median(_ a: [Int]) -> Double { let s = a.sorted(); return Double(s[s.count / 2]) }
let cx0 = w / 2, cy0 = h / 2
let left = explicitSide > 0 ? explicitLeft : median(offsets.map { margin + peak(margin, cy0 + $0, 1, 0, span) })
let right = explicitSide > 0 ? explicitLeft + explicitSide - 1 : median(offsets.map { (w - 1 - margin) - peak(w - 1 - margin, cy0 + $0, -1, 0, span) })
let top = explicitSide > 0 ? explicitTop : median(offsets.map { margin + peak(cx0 + $0, margin, 0, 1, span) })
let bottom = median(offsets.map { (h - 1 - margin) - peak(cx0 + $0, h - 1 - margin, 0, -1, span) })
// O ícone é quadrado. A borda inferior é pouco confiável (a variante clara tem sombra projetada ali), então
// usamos largura = altura e ancoramos a posição vertical na borda superior.
let cx = (left + right) / 2 + 0.5
let a = (right - left + 1) / 2, b = a
let cy = top + b - 0.5 + 0.5
print(String(format: "bordas medidas: esq=%.0f dir=%.0f topo=%.0f base=%.0f (a base não é usada)", left, right, top, bottom))

// Forma: retângulo de lados retos com cantos superelípticos (continuous corner). Raio e expoente foram
// ajustados por mínimos quadrados ao perfil de borda medido no ícone escuro (r = 24,8 % do lado, m = 2,1).
print(String(format: "bbox x[%.0f,%.0f] y[%.0f,%.0f] centro(%.1f,%.1f) a=%.1f b=%.1f raio=%.3f m=%.2f",
             left, right, top, bottom, cx, cy, a, b, cornerFrac, cornerExp))

let scale = iconSide / (2 * a)
let ra = (a - inset) * scale, rb = (b - inset) * scale
let ocx = Double(canvas) / 2, ocy = Double(canvas) / 2
let rr = cornerFrac * 2 * min(ra, rb)
let path = CGMutablePath()
let perQuadrant = 256
for q in 0..<4 {
    // quadrante q cobre o ângulo [q*90°, (q+1)*90°]; sinais do canto correspondente
    let sx: Double = (q == 0 || q == 3) ? 1 : -1
    let sy: Double = (q == 0 || q == 1) ? 1 : -1
    let ccx = ocx + sx * (ra - rr), ccy = ocy + sy * (rb - rr)
    for k in 0...perQuadrant {
        let t = Double(k) / Double(perQuadrant) * (.pi / 2)
        let theta = Double(q) * (.pi / 2) + t
        let x = ccx + sx * rr * pow(abs(cos(theta)), 2 / cornerExp)
        let y = ccy + sy * rr * pow(abs(sin(theta)), 2 / cornerExp)
        if q == 0 && k == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
    }
}
path.closeSubpath()

guard let out = CGContext(data: nil, width: canvas, height: canvas, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { fail("contexto de saída") }
out.clear(CGRect(x: 0, y: 0, width: canvas, height: canvas))
out.setShouldAntialias(true)
out.interpolationQuality = .high
out.addPath(path)
out.clip()
// posição/tamanho da imagem original no canvas (CG tem origem embaixo; o bbox foi medido de cima)
let imgW = Double(w) * scale, imgH = Double(h) * scale
let imgX = ocx - cx * scale
let imgY = ocy - (Double(h) - cy) * scale
out.draw(img, in: CGRect(x: imgX, y: imgY, width: imgW, height: imgH))
guard let result = out.makeImage(),
      let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, UTType.png.identifier as CFString, 1, nil)
else { fail("não consegui criar \(args[1])") }
CGImageDestinationAddImage(dest, result, nil)
guard CGImageDestinationFinalize(dest) else { fail("falha ao gravar PNG") }
print("ok \(args[1]) (\(canvas)x\(canvas), squircle \(Int(iconSide)) px)")
