// Theme.swift — SnowLeopard (雪豹) v1.2 ultra-refined cyber-alpine obsidian & 405nm Blu-ray cyan-violet aesthetic
import AppKit
import SwiftUI

extension Color {
    init(_ hex: Int) {
        self.init(
            red: Double((hex >> 16) & 255) / 255,
            green: Double((hex >> 8) & 255) / 255,
            blue: Double(hex & 255) / 255
        )
    }

    // Elevated cyber-obsidian + 405nm Blu-ray laser palette
    static let voidInk = Color(0x050912)
    static let deepPanel = Color(0x09101C)
    static let cardTop = Color(0x132036)
    static let cardFill = Color(0x0E182A)
    static let cardSubtle = Color(0x0A1221)
    static let glacier = Color(0x3BEBFF)
    static let electricBlue = Color(0x4EA3FF)
    static let laser = Color(0x7E6BFF)
    static let mintOk = Color(0x2AE8A2)
    static let amberWarn = Color(0xFFB94E)
    static let coralErr = Color(0xFF5D75)
    static let frost = Color(0xF0F6FC)
    static let steel = Color(0x88A0BA)
    static let hairline = Color.white.opacity(0.085)
    static let rimLight = Color(0x7DEFFF).opacity(0.16)
}

let appLogoImage: NSImage = {
    if let u = Bundle.main.url(forResource: "LeopardIcon", withExtension: "png"), let img = NSImage(contentsOf: u) {
        return img
    }
    return NSImage(systemSymbolName: "opticaldisc", accessibilityDescription: nil) ?? NSImage()
}()

let discHubImage: NSImage = {
    if let u = Bundle.main.url(forResource: "LeopardMark", withExtension: "png"), let img = NSImage(contentsOf: u) {
        return img
    }
    return appLogoImage
}()

struct CyberIconButton: View {
    let icon: String
    let hint: String
    var size: CGFloat = 14
    var tint: Color = .steel
    var action: () -> Void
    @State private var over = false
    @Environment(\.isEnabled) var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(over && enabled ? Color.glacier : tint)
                .frame(width: 32, height: 32)
                .background(
                    LinearGradient(
                        colors: [Color.white.opacity(over && enabled ? 0.11 : 0.055), Color.white.opacity(0.02)],
                        startPoint: .top, endPoint: .bottom
                    ),
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(over && enabled ? Color.glacier.opacity(0.45) : Color.hairline, lineWidth: 0.75)
                )
        }
        .buttonStyle(.plain)
        .help(hint)
        .onHover { over = $0 }
    }
}

struct AlpineBackdrop: View {
    var body: some View {
        Canvas { ctx, sz in
            let w = sz.width, h = sz.height
            // Subtle architectural precision grid dots
            for gx in stride(from: 24.0, to: w, by: 36.0) {
                for gy in stride(from: 24.0, to: h, by: 36.0) {
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: gx, y: gy, width: 1.1, height: 1.1)),
                        with: .color(Color.glacier.opacity(0.055))
                    )
                }
            }
            // Sculpted alpine contour ridges in glacier cyan & 405nm violet
            for k in 0 ... 2 {
                let y0 = h * 0.43 + CGFloat(k) * 26
                for j in 0 ... 22 {
                    var path = Path()
                    for x in stride(from: 0.0, through: w + 4, by: 3.5) {
                        let u = x / w
                        let off = Double(k) * 1.9 + Double(j) * 0.024
                        let ridge = sin(u * 7.2 + off) * 21 + cos(u * 18 + off) * 6.5 + sin(u * 39 + off) * 2.2
                        let y = y0 + ridge + Double(j) * 2.4 - sqrt(abs(u - 0.5)) * 74
                        if x == 0 { path.move(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    let c = k == 0 ? Color.glacier : Color.laser
                    ctx.stroke(path, with: .color(c.opacity(max(0.008, 0.105 - Double(j) * 0.0042))), lineWidth: 0.65)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

struct BluRayDiscStage: View {
    let active: Bool
    let phase: String
    let progress: Double
    let usedFraction: Double
    let pendingFraction: Double
    let hasMedia: Bool

    @Environment(\.accessibilityReduceMotion) var reduce
    @State private var phaseDeg = 0.0
    @State private var epoch = Date()

    // Deep sapphire / glacier-cyan / 405nm Blu-ray iridescent metallic foil
    private let bdFoil: [Color] = [
        0x162947, 0x3375AD, 0x80F1FF, 0x6270FF, 0x223866,
        0x162440, 0x3D6BA6, 0xB4F7FF, 0x917DFF, 0x254878,
        0x162440, 0x2F6B9E, 0x5CE7FF, 0x5262ED, 0x162947,
    ].map(Color.init)

    private var ringColor: Color {
        switch phase {
        case "write": return .glacier
        case "verify", "readback": return .mintOk
        case "close", "sync", "package": return .laser
        case "erase": return .amberWarn
        case "rip": return .electricBlue
        case "error": return .coralErr
        default: return .glacier
        }
    }

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            let s = d * 0.82
            ZStack {
                // Soft volumetric 405nm ambient halo behind disc
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                (active ? ringColor : Color.laser).opacity(hasMedia ? 0.24 : 0.08),
                                Color.glacier.opacity(hasMedia ? 0.08 : 0.02),
                                .clear,
                            ],
                            center: .center,
                            startRadius: s * 0.25,
                            endRadius: d * 0.56
                        )
                    )
                    .frame(width: d * 1.08, height: d * 1.08)

                // Outer precision telemetry ticks
                Canvas { c, _ in
                    c.translateBy(x: d / 2, y: d / 2)
                    for i in 0 ..< 120 {
                        var p = Path()
                        p.move(to: CGPoint(x: 0, y: -d * 0.455))
                        p.addLine(to: CGPoint(x: 0, y: -d * (i % 10 == 0 ? 0.488 : 0.468)))
                        let tickColor = i == 0 ? Color.glacier : Color.steel.opacity(i % 10 == 0 ? 0.85 : 0.26)
                        c.stroke(p, with: .color(tickColor), lineWidth: i % 10 == 0 ? 1.5 : 0.7)
                        c.rotate(by: .degrees(3))
                    }
                }

                // Capacity / Progress halo track
                Circle()
                    .stroke(Color.white.opacity(0.075), lineWidth: 5.5)
                    .frame(width: s + 18, height: s + 18)

                if hasMedia {
                    Circle()
                        .trim(from: 0, to: min(1, max(0, usedFraction)))
                        .stroke(
                            LinearGradient(colors: [Color.laser, Color.electricBlue], startPoint: .top, endPoint: .bottom),
                            style: StrokeStyle(lineWidth: 5.5, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .frame(width: s + 18, height: s + 18)

                    if active {
                        Circle()
                            .trim(from: 0, to: min(1, max(0.015, progress)))
                            .stroke(
                                LinearGradient(colors: [ringColor, .electricBlue, .laser], startPoint: .topLeading, endPoint: .bottomTrailing),
                                style: StrokeStyle(lineWidth: 6, lineCap: .round)
                            )
                            .shadow(color: ringColor.opacity(0.75), radius: 10)
                            .rotationEffect(.degrees(-90))
                            .frame(width: s + 18, height: s + 18)
                    } else if pendingFraction > 0 {
                        Circle()
                            .trim(from: min(0.99, usedFraction), to: min(1, usedFraction + pendingFraction))
                            .stroke(Color.glacier, style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
                            .shadow(color: Color.glacier.opacity(0.55), radius: 6)
                            .rotationEffect(.degrees(-90))
                            .frame(width: s + 18, height: s + 18)
                    }
                }

                // Main metallic Blu-ray disc surface
                Circle()
                    .fill(AngularGradient(colors: bdFoil, center: .center, startAngle: .degrees(-26), endAngle: .degrees(334)))
                    .opacity(hasMedia ? 1.0 : 0.22)
                    .overlay(Circle().stroke(Color.glacier.opacity(hasMedia ? 0.5 : 0.14), lineWidth: 1.2))
                    .shadow(color: Color.black.opacity(0.65), radius: 18, y: 10)
                    .frame(width: s, height: s)

                // Optical data grooves
                Canvas { c, sz in
                    let b = CGRect(origin: .zero, size: sz)
                    for j in 0 ... 88 {
                        let inset = Double(j) / 88.0 * s * 0.275 + 2.5
                        let path = Path(ellipseIn: b.insetBy(dx: inset, dy: inset))
                        c.stroke(path, with: .color(j % 3 == 0 ? Color.voidInk.opacity(0.26) : Color.glacier.opacity(0.11)), lineWidth: 0.48)
                    }
                }
                .frame(width: s, height: s)
                .opacity(hasMedia ? 1.0 : 0.18)

                // Inner precision mirror clamp ring
                Circle().stroke(Color.frost.opacity(0.5), lineWidth: 1.5).frame(width: s * 0.445, height: s * 0.445)

                // Spinning center hub with SnowLeopard pixel emblem
                TimelineView(.animation(minimumInterval: 1 / 30, paused: !active || reduce)) { ctx in
                    let spin = active && !reduce ? ctx.date.timeIntervalSince(epoch) * 34.0 : 0.0
                    ZStack {
                        Circle().fill(
                            RadialGradient(colors: [Color(0x0A1830), Color(0x040A16)], center: .center, startRadius: 4, endRadius: 60)
                        )
                        Image(nsImage: discHubImage)
                            .resizable()
                            .interpolation(.none)
                            .scaledToFit()
                            .padding(9)
                        Circle().stroke(Color.glacier.opacity(0.42), lineWidth: 1).padding(2)
                    }
                    .clipShape(Circle())
                    .rotationEffect(.degrees(phaseDeg + spin))
                }
                .frame(width: s * 0.405, height: s * 0.405)
                .onChange(of: active) { _, now in
                    if now { epoch = Date() }
                    else if !reduce { phaseDeg += Date().timeIntervalSince(epoch) * 34.0 }
                }
            }
            .frame(width: d, height: d)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

struct SpeedSparkline: View {
    let samples: [Double]
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let maxVal = max(12.0, (samples.max() ?? 10.0) * 1.15)
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.voidInk.opacity(0.7))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.hairline, lineWidth: 0.7))
                if samples.count >= 2 {
                    let step = w / CGFloat(max(1, samples.count - 1))
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: h))
                        for (i, v) in samples.enumerated() {
                            let x = CGFloat(i) * step
                            let y = h - CGFloat(min(1, v / maxVal)) * (h - 8) - 4
                            p.addLine(to: CGPoint(x: x, y: y))
                        }
                        p.addLine(to: CGPoint(x: w, y: h))
                        p.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [tint.opacity(0.30), tint.opacity(0.01)], startPoint: .top, endPoint: .bottom))

                    Path { p in
                        for (i, v) in samples.enumerated() {
                            let x = CGFloat(i) * step
                            let y = h - CGFloat(min(1, v / maxVal)) * (h - 8) - 4
                            if i == 0 { p.move(to: CGPoint(x: x, y: y)) }
                            else { p.addLine(to: CGPoint(x: x, y: y)) }
                        }
                    }
                    .stroke(tint, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    .shadow(color: tint.opacity(0.55), radius: 4)
                } else {
                    Text("速度曲线实时监测")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.steel.opacity(0.6))
                }
            }
        }
        .frame(height: 44)
    }
}

/// Machined dark-obsidian glass surface with subtle top cyan rim light
struct GlassCard<Content: View>: View {
    var padding: CGFloat = 14
    let content: Content
    init(padding: CGFloat = 14, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }
    var body: some View {
        content
            .padding(padding)
            .background(
                LinearGradient(
                    colors: [Color.cardTop.opacity(0.86), Color.cardFill.opacity(0.94)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                in: RoundedRectangle(cornerRadius: 13)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13)
                    .stroke(
                        LinearGradient(
                            colors: [Color.rimLight, Color.hairline, Color.white.opacity(0.03)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.9
                    )
            )
            .shadow(color: Color.black.opacity(0.28), radius: 10, y: 4)
    }
}

struct PillBadge: View {
    let text: String
    let color: Color
    var icon: String? = nil
    var body: some View {
        HStack(spacing: 5) {
            if let ic = icon {
                Image(systemName: ic).font(.system(size: 10, weight: .semibold))
            }
            Text(text).font(.system(size: 11, weight: .medium)).monospacedDigit()
        }
        .foregroundStyle(color)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(color.opacity(0.13), in: Capsule())
        .overlay(Capsule().stroke(color.opacity(0.32), lineWidth: 0.7))
    }
}
