// [INPUT]: Current preset, confirmed bands and global gain, and an explicit apply callback.
// [OUTPUT]: Interactive log-frequency graph and precise controls for the selected filter.
// [POS]: Holds per-band drafts. The controller receives edits only when Apply is chosen.
import SwiftUI
import MageKit

struct EqualizerView: View {
    let bands: [SoundBand]
    let globalGain: Double?
    let preset: SoundPreset?
    let enabled: Bool
    let apply: (SoundBand) -> Void
    let selectPreset: (UInt16) -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var selected = 0
    @State private var drafts: [Int: SoundBand] = [:]
    @State private var dragOrigin: SoundBand?

    private var accent: Color { Color(hex: scheme == .dark ? 0xE6C18E : 0x87521E) }
    private var editable: Bool { enabled && preset?.custom == true }
    private var shown: [SoundBand] { bands.map { drafts[$0.index] ?? $0 } }
    private var active: SoundBand? { shown.first { $0.index == selected } ?? shown.first }
    private var complete: Bool { bands.count == 10 && globalGain != nil }
    private static let gains = -24.0...12.0
    private static let ticks = [20, 50, 100, 200, 500, 1_000, 2_000, 5_000, 10_000, 20_000]

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                Text("10 段参数均衡器").font(.system(size: 15, weight: .semibold))
                Spacer()
                if let preset, !preset.custom {
                    Label(preset.id == 240 ? "已关闭" : "内置预设 · 只读", systemImage: preset.id == 240 ? "power" : "lock")
                        .font(.caption).foregroundStyle(.secondary)
                    Menu("切换到 USER…") {
                        ForEach(SoundPreset.all.filter { $0.custom && $0.game == preset.game }) { user in
                            Button(user.name) { selectPreset(user.id) }
                        }
                    }
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(!enabled)
                    .help("切换到已有的自定义预设")
                } else if editable && !bands.isEmpty {
                    Text("拖动频点调节 · 应用后写入")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            graph.frame(height: 204)
            if !bands.isEmpty {
                HStack(spacing: 13) {
                    Label("合成频响", systemImage: "line.diagonal").foregroundStyle(accent)
                    Label("频段设定", systemImage: "circle").foregroundStyle(.secondary)
                }
                .font(.caption)
            }
            if let active {
                bandPicker(active: active)
                if preset?.custom == true {
                    controls(for: active).disabled(!editable)
                } else {
                    bandReadout(active)
                }
            }
        }
        .onChange(of: preset?.id) { _, _ in
            drafts = [:]
            selected = 0
            dragOrigin = nil
        }
        .onChange(of: bands) { old, new in
            let unchanged = Set(new.filter { old.contains($0) }.map(\.index))
            drafts = drafts.filter { unchanged.contains($0.key) }
        }
    }

    private var graph: some View {
        GeometryReader { proxy in
            let plot = CGRect(x: 32, y: 23, width: max(1, proxy.size.width - 60), height: max(1, proxy.size.height - 49))
            ZStack(alignment: .topLeading) {
                grid(plot)
                    .accessibilityHidden(true)
                if complete, let gain = globalGain {
                    let values = SoundResponse.curve(bands: shown, globalGain: gain)
                    Canvas { context, _ in
                        let baseline = y(for: 0, in: plot)
                        var curve = Path()
                        for (index, value) in values.enumerated() {
                            let x = plot.minX + plot.width * Double(index) / Double(values.count - 1)
                            let point = CGPoint(x: x, y: y(for: value, in: plot))
                            if index == 0 { curve.move(to: point) } else { curve.addLine(to: point) }
                        }
                        var fill = curve
                        fill.addLine(to: CGPoint(x: plot.maxX, y: baseline))
                        fill.addLine(to: CGPoint(x: plot.minX, y: baseline))
                        fill.closeSubpath()
                        context.fill(fill, with: .color(accent.opacity(0.13)))
                        context.stroke(curve, with: .color(accent), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    }
                    .accessibilityLabel("计算的均衡器频率响应")
                    .allowsHitTesting(false)
                } else {
                    Text(preset?.id == 240 ? "EQ 已关闭" : "读取完整频段后显示频响")
                        .font(.callout).foregroundStyle(.secondary)
                        .position(x: plot.midX, y: plot.midY)
                        .allowsHitTesting(false)
                }
                ForEach(shown) { band in handle(band, plot: plot) }
            }
            .coordinateSpace(name: "equalizer")
        }
        .background(Color.primary.opacity(scheme == .dark ? 0.035 : 0.025), in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.12)).allowsHitTesting(false) }
        .help("按官方图表的 48 kHz 参考采样率计算。圆点显示单个频段设置，实线显示合成效果。")
    }

    private func grid(_ plot: CGRect) -> some View {
        Canvas { context, _ in
            context.draw(Text("dB").font(.system(size: 9)).foregroundStyle(.secondary),
                         at: CGPoint(x: 10, y: 5), anchor: .topLeading)
            for hz in Self.ticks {
                let x = plot.minX + plot.width * SoundResponse.fraction(at: Double(hz))
                var marker = Path()
                marker.move(to: CGPoint(x: x, y: plot.minY))
                marker.addLine(to: CGPoint(x: x, y: plot.maxY))
                context.stroke(marker, with: .color(.primary.opacity(0.09)), lineWidth: 1)
                context.draw(Text(hz == 20_000 ? "20k Hz" : Self.hzLabel(hz)).font(.system(size: 10)).foregroundStyle(.secondary),
                             at: CGPoint(x: x, y: plot.maxY + 15))
            }
            for db in [-24.0, -18, -12, -6, 0, 6, 12] {
                let y = y(for: db, in: plot)
                var marker = Path()
                marker.move(to: CGPoint(x: plot.minX, y: y))
                marker.addLine(to: CGPoint(x: plot.maxX, y: y))
                context.stroke(marker, with: .color(.primary.opacity(db == 0 ? 0.3 : 0.09)), lineWidth: 1)
                context.draw(Text(db.formatted(.number.sign(strategy: .always(includingZero: false))))
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary),
                             at: CGPoint(x: plot.minX - 7, y: y), anchor: .trailing)
            }
        }
        .allowsHitTesting(false)
    }

    private func handle(_ band: SoundBand, plot: CGRect) -> some View {
        let center = position(of: band, in: plot)
        let isSelected = band.index == active?.index
        return Button { selected = band.index } label: {
            Text("\(band.index + 1)")
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(isSelected ? Color(hex: scheme == .dark ? 0x251E17 : 0xFFFFFF) : Color.primary)
                .frame(width: isSelected ? 22 : 18, height: isSelected ? 22 : 18)
                .background(isSelected ? accent : Color(nsColor: .controlBackgroundColor), in: Circle())
                .overlay { Circle().strokeBorder(accent.opacity(isSelected ? 1 : 0.64)) }
                .frame(width: 26, height: 26)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("频段 \(band.index + 1)，\(band.frequency) Hz")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help("第 \(band.index + 1) 段 · \(band.frequency) Hz")
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("equalizer"))
            .onChanged { gesture in
                guard editable else { return }
                if dragOrigin == nil { dragOrigin = band; selected = band.index }
                guard var changed = dragOrigin, changed.index == band.index else { return }
                let start = position(of: changed, in: plot)
                let x = min(1, max(0, (start.x + gesture.translation.width - plot.minX) / plot.width))
                changed.frequency = Int(SoundResponse.frequency(at: x).rounded())
                if usesGain(changed) {
                    let fraction = min(1, max(0, (start.y + gesture.translation.height - plot.minY) / plot.height))
                    changed.gain = ((Self.gains.upperBound - fraction * 36) * 10).rounded() / 10
                }
                drafts[band.index] = changed
            }
            .onEnded { _ in dragOrigin = nil }, including: editable ? .all : .none)
        .position(center)
        .zIndex(isSelected ? 1 : 0)
    }

    private func bandPicker(active: SoundBand) -> some View {
        HStack(spacing: 4) {
            ForEach(shown) { band in
                Button { selected = band.index } label: {
                    HStack(spacing: 4) {
                        Text("\(band.index + 1)").foregroundStyle(.secondary)
                        Text(Self.hzLabel(band.frequency)).fontWeight(.medium)
                    }
                    .font(.system(size: 10, design: .monospaced))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 24)
                    .background((band.index == active.index ? accent : Color.primary).opacity(band.index == active.index ? 0.16 : 0.04),
                                in: RoundedRectangle(cornerRadius: 5))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("第 \(band.index + 1) 段，\(band.frequency) Hz")
                .accessibilityAddTraits(band.index == active.index ? .isSelected : [])
            }
        }
    }

    private func bandReadout(_ band: SoundBand) -> some View {
        let filter = SoundBand.filters.first { $0.0 == band.filter }?.1 ?? "—"
        return HStack(spacing: 12) {
            Text("第 \(band.index + 1) 段").foregroundStyle(.secondary)
            Text("\(band.frequency.formatted(.number.grouping(.never))) Hz")
            if usesGain(band) { Text("\(band.gain, specifier: "%.1f") dB") }
            Text("Q \(band.q, specifier: "%.2f")")
            Text(filter)
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .frame(minHeight: 28, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func controls(for band: SoundBand) -> some View {
        let modified = bands.first { $0.index == band.index } != band
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 10) {
                editorField("频率 Hz") {
                    TextField("频率 Hz", value: field(\.frequency, band: band), format: .number.grouping(.never)).labelsHidden()
                }.frame(width: 79)
                editorField("增益 dB") {
                    TextField("增益 dB", value: field(\.gain, band: band), format: .number.precision(.fractionLength(1)))
                        .labelsHidden().disabled(!usesGain(band))
                }.frame(width: 74)
                editorField("Q 值") {
                    TextField("Q 值", value: field(\.q, band: band), format: .number.precision(.fractionLength(2))).labelsHidden()
                }.frame(width: 63)
                editorField("滤波类型") {
                    Picker("滤波类型", selection: field(\.filter, band: band)) {
                        ForEach(SoundBand.filters, id: \.0) { Text($0.1).tag($0.0) }
                    }.labelsHidden()
                }.frame(width: 100)
                Spacer(minLength: 4)
                Button("撤销") { drafts[band.index] = nil }.disabled(!modified)
                Button("应用第 \(band.index + 1) 段") { apply(band) }
                    .buttonStyle(.bordered)
                    .tint(modified ? accent : nil)
                    .disabled(!modified || (try? band.payload()) == nil)
            }
            .id(band.index)
            if usesGain(band) {
                HStack(spacing: 8) {
                    Text("增益").foregroundStyle(.secondary)
                    Slider(value: Binding(get: { band.gain }, set: { field(\.gain, band: band).wrappedValue = ($0 * 10).rounded() / 10 }),
                           in: Self.gains) { Text("频段增益") }
                        .labelsHidden().tint(accent)
                    Text("\(band.gain, specifier: "%.1f") dB").monospacedDigit().frame(width: 59, alignment: .trailing)
                }
                .frame(maxWidth: 340)
            }
        }
        .font(.system(size: 12))
        .controlSize(.small)
        .textFieldStyle(.roundedBorder)
    }

    private func editorField<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            content()
        }
    }

    private func field<Value>(_ key: WritableKeyPath<SoundBand, Value>, band: SoundBand) -> Binding<Value> {
        Binding(get: { (drafts[band.index] ?? band)[keyPath: key] }, set: { value in
            var draft = drafts[band.index] ?? band
            draft[keyPath: key] = value
            if (try? draft.payload()) != nil { drafts[band.index] = draft }
        })
    }

    private func position(of band: SoundBand, in plot: CGRect) -> CGPoint {
        CGPoint(x: plot.minX + plot.width * SoundResponse.fraction(at: Double(band.frequency)),
                y: y(for: usesGain(band) ? band.gain : 0, in: plot))
    }

    private func y(for gain: Double, in plot: CGRect) -> CGFloat {
        let value = min(Self.gains.upperBound, max(Self.gains.lowerBound, gain))
        return plot.minY + (Self.gains.upperBound - value) / 36 * plot.height
    }

    private func usesGain(_ band: SoundBand) -> Bool { band.filter == 0 || band.filter == 1 }

    private static func hzLabel(_ hz: Int) -> String {
        hz < 1000 ? "\(hz)" : "\((Double(hz) / 1000).formatted(.number.precision(.fractionLength(0...2))))k"
    }
}
