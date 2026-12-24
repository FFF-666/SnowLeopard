// make_icon.swift — Generates a sharp, cool, modern pixel-art SnowLeopard (雪豹) macOS app icon
// Harmonizes with SnowLotus.png (~80x80 crisp pixel clusters on a deep obsidian-navy squircle).
import AppKit
import CoreGraphics
import Foundation

func color(_ hex: Int, _ alpha: CGFloat = 1.0) -> NSColor {
    NSColor(
        red: CGFloat((hex >> 16) & 255) / 255.0,
        green: CGFloat((hex >> 8) & 255) / 255.0,
        blue: CGFloat(hex & 255) / 255.0,
        alpha: alpha
    )
}

func renderLeopardGrid(gridSize: Int) -> CGImage {
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil, width: gridSize, height: gridSize,
        bitsPerComponent: 8, bytesPerRow: gridSize * 4,
        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.setAllowsAntialiasing(false)
    ctx.setShouldAntialias(false)
    ctx.clear(CGRect(x: 0, y: 0, width: gridSize, height: gridSize))

    let g = CGFloat(gridSize)
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * g, y: y * g) }
    func poly(_ pts: [(CGFloat, CGFloat)], _ hex: Int, _ a: CGFloat = 1.0) {
        let p = CGMutablePath()
        p.move(to: pt(pts[0].0, pts[0].1))
        for q in pts.dropFirst() { p.addLine(to: pt(q.0, q.1)) }
        p.closeSubpath()
        ctx.setFillColor(color(hex, a).cgColor)
        ctx.addPath(p)
        ctx.fillPath()
    }
    func dot(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ hex: Int) {
        ctx.setFillColor(color(hex).cgColor)
        ctx.fillEllipse(in: CGRect(x: (cx - rx) * g, y: (cy - ry) * g, width: rx * 2 * g, height: ry * 2 * g))
    }

    // 1. Sleek prowling Snow Leopard bust silhouette — sharp, aerodynamic, angled up-right
    // Sweeping back-neck fur tufts, swept-back ears, strong noble brow, sculpted feline muzzle & chin
    poly([
        (0.11, 0.17), (0.20, 0.25), (0.16, 0.29), (0.25, 0.39),
        (0.19, 0.45), (0.27, 0.56), (0.23, 0.65), (0.27, 0.77),
        (0.35, 0.80), (0.41, 0.73), (0.47, 0.75), (0.50, 0.84),
        (0.58, 0.82), (0.63, 0.72), (0.74, 0.65), (0.83, 0.57),
        (0.90, 0.52), (0.91, 0.46), (0.86, 0.41), (0.87, 0.37),
        (0.81, 0.33), (0.71, 0.32), (0.63, 0.27), (0.66, 0.16),
        (0.55, 0.18), (0.47, 0.12), (0.37, 0.17), (0.26, 0.13),
    ], 0x4E6A85)

    // 2. Cool alpine slate mid-tone body & cheek volume
    poly([
        (0.18, 0.22), (0.28, 0.38), (0.24, 0.46), (0.32, 0.59),
        (0.34, 0.72), (0.54, 0.74), (0.71, 0.65), (0.86, 0.52),
        (0.84, 0.39), (0.69, 0.34), (0.59, 0.26), (0.61, 0.18),
        (0.47, 0.15), (0.34, 0.19),
    ], 0x8CA9C2)

    // 3. Bright glacier-ivory crown, temple, cheek & sweeping mane crest
    poly([
        (0.28, 0.24), (0.35, 0.42), (0.32, 0.57), (0.38, 0.71),
        (0.55, 0.72), (0.70, 0.65), (0.82, 0.56), (0.89, 0.51),
        (0.88, 0.43), (0.81, 0.38), (0.69, 0.39), (0.59, 0.34),
        (0.56, 0.20), (0.45, 0.18), (0.35, 0.21),
    ], 0xDCEAF4)

    // 4. Crisp snow-white highlight planes (brow, muzzle bridge, cheekbone, chest ruff)
    poly([
        (0.41, 0.69), (0.56, 0.71), (0.71, 0.64), (0.82, 0.55),
        (0.88, 0.51), (0.86, 0.45), (0.75, 0.45), (0.63, 0.55),
        (0.48, 0.60),
    ], 0xF5F9FC)

    // White cheek flare & front ruff tufts
    poly([
        (0.50, 0.48), (0.66, 0.48), (0.78, 0.43), (0.75, 0.38),
        (0.61, 0.38), (0.52, 0.24), (0.43, 0.22), (0.40, 0.36),
    ], 0xF2F7FB)

    // Chin highlight
    poly([
        (0.71, 0.37), (0.84, 0.38), (0.81, 0.33), (0.70, 0.33),
    ], 0xDCEAF4)

    // 5. Back ear (left) — sleek feline ear with dark notch
    poly([
        (0.26, 0.65), (0.24, 0.77), (0.34, 0.80), (0.41, 0.72), (0.34, 0.66),
    ], 0xA8C4DA)
    poly([
        (0.27, 0.68), (0.27, 0.75), (0.33, 0.76), (0.36, 0.70),
    ], 0x060E1F)

    // 6. Front ear (right) — sharp alert ear with electric cyan laser edge
    poly([
        (0.46, 0.71), (0.50, 0.84), (0.58, 0.82), (0.63, 0.71), (0.53, 0.68),
    ], 0xDCEAF4)
    poly([
        (0.50, 0.84), (0.58, 0.82), (0.61, 0.76), (0.52, 0.79),
    ], 0x32E6FF)
    poly([
        (0.50, 0.71), (0.52, 0.79), (0.57, 0.78), (0.57, 0.71),
    ], 0x060E1F)

    // 7. Signature 405nm Blu-ray cyan & violet-indigo rim lighting facets (cool technical edge!)
    // Razor-sharp electric cyan rim along forehead → nose bridge
    poly([
        (0.59, 0.72), (0.74, 0.65), (0.84, 0.56), (0.90, 0.52),
        (0.87, 0.50), (0.79, 0.56), (0.70, 0.63), (0.56, 0.69),
    ], 0x35E8FF)

    // Deep saturated teal accent along lower back fur tufts (echoing SnowLotus's teal shadow cuts)
    poly([
        (0.11, 0.17), (0.22, 0.25), (0.29, 0.20), (0.25, 0.13),
    ], 0x00A6BD)
    poly([
        (0.16, 0.29), (0.25, 0.39), (0.29, 0.34), (0.21, 0.26),
    ], 0x0E8FA8)

    // 405nm Blu-ray indigo-violet shadow facet tucked cleanly under jawline & front neck
    poly([
        (0.57, 0.36), (0.70, 0.35), (0.73, 0.31), (0.62, 0.25), (0.55, 0.29),
    ], 0x6A67FF)
    poly([
        (0.55, 0.21), (0.66, 0.16), (0.62, 0.24), (0.54, 0.25),
    ], 0x4E5AE6)

    // 8. Sculpted feline facial details (obsidian negative-space cuts)
    // Nose leather
    poly([
        (0.85, 0.51), (0.91, 0.51), (0.91, 0.45), (0.86, 0.45),
    ], 0x060E1F)
    // Nostril / philtrum & sleek mouth line
    poly([
        (0.71, 0.38), (0.86, 0.40), (0.87, 0.38), (0.72, 0.36),
    ], 0x060E1F)
    // Cheek contour slash
    poly([
        (0.56, 0.52), (0.63, 0.51), (0.61, 0.49), (0.54, 0.50),
    ], 0x526F8B)

    // Fierce angled eye socket
    poly([
        (0.61, 0.59), (0.73, 0.62), (0.75, 0.57), (0.65, 0.54),
    ], 0x050C1B)
    // Piercing glowing amber-gold iris + hot ivory glint (matches SnowLotus's vermilion spark!)
    poly([
        (0.66, 0.59), (0.72, 0.60), (0.72, 0.56), (0.66, 0.56),
    ], 0xFF9624)
    poly([
        (0.69, 0.59), (0.715, 0.595), (0.715, 0.575), (0.69, 0.575),
    ], 0xFFF5D4)
    // Subtle cyan lower eye rim glint
    poly([
        (0.63, 0.54), (0.71, 0.55), (0.70, 0.535), (0.63, 0.53),
    ], 0x35E8FF)

    // 9. Organic angled Snow Leopard rosettes (dark obsidian rings with cool slate cores)
    let rosettes: [(CGFloat, CGFloat, CGFloat, CGFloat, Bool)] = [
        (0.44, 0.66, 0.025, 0.018, false),
        (0.52, 0.64, 0.022, 0.016, false),
        (0.37, 0.59, 0.032, 0.024, true),
        (0.46, 0.56, 0.034, 0.025, true),
        (0.31, 0.49, 0.036, 0.028, true),
        (0.42, 0.45, 0.038, 0.028, true),
        (0.52, 0.44, 0.024, 0.020, false),
        (0.34, 0.35, 0.038, 0.029, true),
        (0.46, 0.33, 0.035, 0.026, true),
        (0.28, 0.25, 0.032, 0.024, true),
        (0.39, 0.24, 0.036, 0.025, true),
        (0.50, 0.24, 0.026, 0.020, false),
    ]
    for (cx, cy, rx, ry, ring) in rosettes {
        dot(cx, cy, rx, ry, 0x060E1F)
        if ring {
            dot(cx + 0.003, cy, rx * 0.42, ry * 0.42, 0x62829E)
        }
    }

    return ctx.makeImage()!
}

func savePNG(_ image: CGImage, to path: String) {
    let rep = NSBitmapImageRep(cgImage: image)
    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: URL(fileURLWithPath: path))
}

func buildAppIcon(grid: CGImage) -> CGImage {
    let size = 1024
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil, width: size, height: size,
        bitsPerComponent: 8, bytesPerRow: size * 4,
        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))

    let margin: CGFloat = 76
    let tileRect = CGRect(x: margin, y: margin, width: CGFloat(size) - margin * 2, height: CGFloat(size) - margin * 2)
    let radius: CGFloat = tileRect.width * 0.225
    let tilePath = CGPath(roundedRect: tileRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()

    let gradColors = [color(0x09162B).cgColor, color(0x040B18).cgColor] as CFArray
    let grad = CGGradient(colorsSpace: cs, colors: gradColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: CGFloat(size)), end: CGPoint(x: CGFloat(size), y: 0), options: [])

    ctx.interpolationQuality = .none
    let inset: CGFloat = tileRect.width * 0.09
    let motifRect = tileRect.insetBy(dx: inset, dy: inset)
    ctx.draw(grid, in: motifRect)
    ctx.restoreGState()

    return ctx.makeImage()!
}

func buildHubMark(grid: CGImage) -> CGImage {
    let size = 512
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil, width: size, height: size,
        bitsPerComponent: 8, bytesPerRow: size * 4,
        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))
    ctx.interpolationQuality = .none
    ctx.draw(grid, in: CGRect(x: 24, y: 24, width: size - 48, height: size - 48))
    return ctx.makeImage()!
}

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let grid = renderLeopardGrid(gridSize: 78)
savePNG(buildAppIcon(grid: grid), to: "\(outDir)/SnowLeopard.png")
savePNG(buildHubMark(grid: grid), to: "\(outDir)/LeopardMark.png")
print("Regenerated crisp 78x78 SnowLeopard.png and LeopardMark.png")
