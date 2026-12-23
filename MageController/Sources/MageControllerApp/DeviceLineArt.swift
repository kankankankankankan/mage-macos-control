// [INPUT]: Confirmed lamp flags, sample rate, and the mapping row's visual key identity.
// [OUTPUT]: Device lamps with neutral unlit dots and a separate hover overlay.
// [POS]: Pure device illustration; never changes or infers device state.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import SwiftUI

// MARK: - 设备线稿（严格按设计稿 550×300 坐标系，55×30mm 实机比例）

struct DeviceLineArt: View {
    var musicOn: Bool
    var gameOn: Bool
    var s71On: Bool
    var micOn: Bool
    var rate: Double
    var highlightedKey: DeviceKey? = nil
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // 7.1 灯官方定义为「8 声道闪烁 / 2 声道常亮」，开启时用 TimelineView 驱动闪烁
        TimelineView(.periodic(from: .now, by: s71On ? 0.5 : 3600)) { timeline in
            Canvas { ctx, size in
            let s = min(size.width / 550, size.height / 300)
            ctx.scaleBy(x: s, y: s)
            let line = Color.primary

            // 机身
            let bodyRect = CGRect(x: 0, y: 0, width: 550, height: 300)
            let shellColors = colorScheme == .dark
                ? [Color(hex: 0x40454C), Color(hex: 0x202328), Color(hex: 0x30343B)]
                : [Color(hex: 0xE4E6E9), Color(hex: 0xBFC4CB), Color(hex: 0xD9DCE0)]
            ctx.fill(Path(roundedRect: bodyRect, cornerRadius: 35),
                     with: .linearGradient(Gradient(colors: shellColors), startPoint: .zero,
                                           endPoint: CGPoint(x: 550, y: 300)))
            ctx.stroke(Path(roundedRect: bodyRect, cornerRadius: 35),
                       with: .color(line.opacity(0.5)), lineWidth: 3.57)
            // 内圈 bezel
            ctx.stroke(Path(roundedRect: CGRect(x: 15, y: 15, width: 520, height: 270),
                            cornerRadius: 22),
                       with: .color(line.opacity(0.3)), lineWidth: 2.38)
            // Subtle faceplate texture and fasteners. The illustration is still
            // purely visual; neither texture nor key shading encodes HID state.
            for x in stride(from: 35, through: 515, by: 12) {
                for y in stride(from: 35, through: 265, by: 12) {
                    ctx.fill(Path(ellipseIn: CGRect(x: CGFloat(x), y: CGFloat(y), width: 1.8, height: 1.8)),
                             with: .color(line.opacity(0.10)))
                }
            }
            for corner in [CGPoint(x: 27, y: 27), CGPoint(x: 523, y: 27), CGPoint(x: 27, y: 273), CGPoint(x: 523, y: 273)] {
                let screw = Path(ellipseIn: CGRect(x: corner.x - 6, y: corner.y - 6, width: 12, height: 12))
                ctx.fill(screw, with: .color(.black.opacity(0.22)))
                ctx.stroke(screw, with: .color(line.opacity(0.27)), lineWidth: 1)
            }

            // 十字键（任天堂比例：臂宽 1/3；160 单位路径严格等比缩放到 150）
            var dpad = Path()
            dpad.move(to: CGPoint(x: 122, y: 69))
            dpad.addLine(to: CGPoint(x: 170.8, y: 69))
            dpad.addLine(to: CGPoint(x: 170.8, y: 119.6))
            dpad.addLine(to: CGPoint(x: 221.4, y: 119.6))
            dpad.addLine(to: CGPoint(x: 221.4, y: 168.4))
            dpad.addLine(to: CGPoint(x: 170.8, y: 168.4))
            dpad.addLine(to: CGPoint(x: 170.8, y: 219))
            dpad.addLine(to: CGPoint(x: 122, y: 219))
            dpad.addLine(to: CGPoint(x: 122, y: 168.4))
            dpad.addLine(to: CGPoint(x: 71.4, y: 168.4))
            dpad.addLine(to: CGPoint(x: 71.4, y: 119.6))
            dpad.addLine(to: CGPoint(x: 122, y: 119.6))
            dpad.closeSubpath()
            let keyColors = colorScheme == .dark ? [Color(hex: 0x666C74), Color(hex: 0x25282D)] : [Color.white, Color(hex: 0xA6ADB6)]
            ctx.fill(dpad, with: .linearGradient(Gradient(colors: keyColors), startPoint: CGPoint(x: 100, y: 69), endPoint: CGPoint(x: 210, y: 219)))
            ctx.stroke(dpad, with: .color(line.opacity(0.8)), lineWidth: 3.57)

            // M 圆键
            ctx.fill(Path(ellipseIn: CGRect(x: 300, y: 88, width: 66.7, height: 66.7)),
                     with: .linearGradient(Gradient(colors: keyColors), startPoint: CGPoint(x: 300, y: 88), endPoint: CGPoint(x: 367, y: 155)))
            ctx.stroke(Path(ellipseIn: CGRect(x: 300, y: 88, width: 66.7, height: 66.7)),
                       with: .color(line.opacity(0.8)), lineWidth: 3.57)

            // 麦克风圆键
            ctx.fill(Path(ellipseIn: CGRect(x: 409.5, y: 142.9, width: 66.7, height: 66.7)),
                     with: .linearGradient(Gradient(colors: keyColors), startPoint: CGPoint(x: 410, y: 143), endPoint: CGPoint(x: 477, y: 210)))
            ctx.stroke(Path(ellipseIn: CGRect(x: 409.5, y: 142.9, width: 66.7, height: 66.7)),
                       with: .color(line.opacity(0.8)), lineWidth: 3.57)
            // 麦克风图标用系统 SF Symbol 叠加绘制（见 overlay），不在 Canvas 内手绘

            // 灯窗
            ctx.fill(Path(roundedRect: CGRect(x: 195.2, y: 214.3, width: 150, height: 47.6),
                            cornerRadius: 14),
                     with: .color(line.opacity(0.04)))
            ctx.stroke(Path(roundedRect: CGRect(x: 195.2, y: 214.3, width: 150, height: 47.6),
                            cornerRadius: 14),
                       with: .color(line.opacity(0.3)), lineWidth: 2.38)

        }
        .overlay {
            GeometryReader { geometry in
                let scale = min(geometry.size.width / 550, geometry.size.height / 300)
                let tint = KeyHoverStyle.tint(for: colorScheme)
                ForEach(DeviceKey.allCases, id: \.self) { key in
                    let bounds = key.diagramBounds
                    let localBounds = CGRect(x: 0, y: 0, width: bounds.width * scale, height: bounds.height * scale)
                    let shape = key.isRound
                        ? Path(ellipseIn: localBounds)
                        : Path(roundedRect: localBounds, cornerRadius: 7 * scale)
                    shape
                        .fill(tint.opacity(0.3))
                        .overlay { shape.stroke(tint.opacity(0.85), lineWidth: 1) }
                        .frame(width: bounds.width * scale, height: bounds.height * scale)
                        .position(x: bounds.midX * scale, y: bounds.midY * scale)
                        .opacity(highlightedKey == key ? 1 : 0)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: highlightedKey == key)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .overlay {
            GeometryReader { geometry in
                let scale = min(geometry.size.width / 550, geometry.size.height / 300)
                let modeTint = rate <= 48050 ? Color(hex: 0x4FC3F7) : Color.yellow
                let s71Lit = s71On && Int(timeline.date.timeIntervalSince1970 * 2) % 2 == 0
                IndicatorLamp(on: musicOn, tint: modeTint, diameter: 21.4 * scale)
                    .position(x: 213.1 * scale, y: 238.1 * scale)
                IndicatorLamp(on: gameOn, tint: modeTint, diameter: 16.7 * scale)
                    .position(x: 251.2 * scale, y: 238.1 * scale)
                IndicatorLamp(on: s71Lit, tint: Color(hex: 0x4FC3F7), diameter: 16.7 * scale)
                    .position(x: 289.3 * scale, y: 238.1 * scale)
                IndicatorLamp(on: micOn, tint: Color(hex: 0x4FC3F7), diameter: 21.4 * scale)
                    .position(x: 327.4 * scale, y: 238.1 * scale)
            }
            .allowsHitTesting(false)
        }
        .overlay {
            GeometryReader { geometry in
                let scale = min(geometry.size.width / 550, geometry.size.height / 300)
                ForEach(DeviceKey.allCases, id: \.self) { key in
                    let bounds = key.diagramBounds
                    Group {
                        if key == .mic {
                            Image(systemName: "mic.fill").font(.system(size: 26 * scale))
                        } else if key == .menu {
                            Text("M").font(.system(size: 24 * scale))
                        } else if key == .left || key == .right {
                            Image(systemName: key == .left ? "arrow.left" : "arrow.right").font(.system(size: 21 * scale, weight: .semibold))
                        } else {
                            Image(systemName: key == .up ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                                .font(.system(size: 15 * scale))
                        }
                    }
                    .foregroundStyle(.primary.opacity(0.85))
                    .frame(width: bounds.width * scale, height: bounds.height * scale)
                    .position(x: bounds.midX * scale, y: bounds.midY * scale)
                }
            }
            .allowsHitTesting(false)
        }
        } // TimelineView
    }

}

private struct IndicatorLamp: View {
    let on: Bool
    let tint: Color
    let diameter: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [tint.opacity(0.4), .clear],
                                     center: .center, startRadius: 0, endRadius: diameter * 1.5))
                .opacity(on ? 1 : 0)
            Circle()
                .fill(on ? tint : Color.primary.opacity(0.15))
                .frame(width: diameter, height: diameter)
        }
        .frame(width: diameter * 3, height: diameter * 3)
        // The device state is a confirmed snapshot. Animate neither the lamp nor
        // the surrounding illustration when a switch request is committed.
        .transaction { transaction in transaction.animation = nil }
    }
}

// MARK: - 颜色 / 格式化工具

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: 1)
    }
}
