// [INPUT]: Current preset, confirmed bands and global gain, and an explicit apply callback.
// [OUTPUT]: Mature parametric EQ graph: composite response curve plus editable per-band control points.
// [POS]: Holds per-band drafts. The controller receives edits only when Apply is chosen.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import SwiftUI
import MageKit

/// Geometry shared by the graph and hardware-free drag regression tests.
struct EqualizerLayout {
    static let gainRange = -24.0...12.0
    static let gainSpan = gainRange.upperBound - gainRange.lowerBound

    static func plot(in size: CGSize) -> CGRect {
        CGRect(
            x: 36,
            y: 23,
            width: max(1, size.width - 104),
            height: max(1, size.height - 42)
        )
    }

    static func y(for gain: Double, in plot: CGRect) -> CGFloat {
        let value = min(gainRange.upperBound, max(gainRange.lowerBound, gain))
        return plot.minY + (gainRange.upperBound - value) / gainSpan * plot.height
    }

    static func columnX(for frequency: Int, in plot: CGRect) -> CGFloat {
        plot.minX + plot.width * SoundResponse.fraction(at: Double(frequency))
    }

    static func bandButtonWidth(in plot: CGRect) -> CGFloat {
        min(108, max(32, plot.width * 0.09))
    }

    static func contours(_ bands: [SoundBand], globalGain: Double, layers: Int = 26) -> [[Double]]? {
        guard !bands.isEmpty else { return nil }
        return SoundResponse.contours(bands: bands, globalGain: globalGain, layers: layers)
    }

    static func contourY(response: Double, layer: Double, xFraction: Double, layers: Double, plot: CGRect) -> CGFloat {
        let floor = gainRange.lowerBound
        let t = layer / (layers + 1)
        let fade = max(0, response - floor)
        let ripple = 0.12 * sin(xFraction * 9 + t * 3) * sin(.pi * t)
        return y(for: response - fade * (t + ripple), in: plot)
    }

    static func responseLabel(_ gain: Double) -> String {
        let rounded = (gain * 10).rounded() / 10
        return String(format: "%.1f dB", rounded == 0 ? 0 : rounded)
    }

    static func usesGain(_ band: SoundBand) -> Bool {
        band.filter == 0 || band.filter == 1
    }

    /// EQ center frequencies are fixed by the device. A graph drag changes only
    /// gain through its vertical translation.
    static func band(
        from origin: SoundBand,
        translation: CGSize,
        in plot: CGRect,
        usesGain: Bool
    ) -> SoundBand {
        var changed = origin
        if usesGain {
            let next = origin.gain - Double(translation.height / plot.height) * gainSpan
            changed.gain = (
                min(gainRange.upperBound, max(gainRange.lowerBound, next)) * 10
            ).rounded() / 10
        }
        return changed
    }
}

struct EqualizerView: View {
    let bands: [SoundBand]
    let globalGain: Double?
    let preset: SoundPreset?
    let enabled: Bool
    let apply: (SoundBand) -> Void
    let selectPreset: (UInt16) -> Void
    let refresh: () -> Void
    let refreshEnabled: Bool
    let busy: Bool
    let graphHeight: CGFloat
    @Binding var focused: Bool

    @Environment(\.colorScheme) private var scheme
    @State private var selected = 0
    @State private var drafts: [Int: SoundBand] = [:]
    @State private var dragOrigin: SoundBand?
    @State private var comparing = false
    @State private var past: [[Int: SoundBand]] = []
    @State private var future: [[Int: SoundBand]] = []
    @State private var dragRecorded = false

    // Reuse the same warm neutral accent as device-key hover and preset controls.
    private var accent: Color { KeyHoverStyle.tint(for: scheme) }
    private var editable: Bool { enabled && complete && preset?.custom == true && !comparing }
    private var shown: [SoundBand] { bands.map { drafts[$0.index] ?? $0 } }
    private var active: SoundBand? { shown.first { $0.index == selected } ?? shown.first }
    private var complete: Bool { bands.count == 10 && globalGain != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                Text("参数均衡器").font(.system(size: 23, weight: .semibold))
                if let preset {
                    Text("\(preset.game ? "游戏" : "音乐") / \(preset.name)")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(accent)
                        .lineLimit(1)
                }
                Spacer()
                if let preset, !preset.custom {
                    Label(preset.id == 240 ? "已关闭" : "内置预设 · 只读",
                          systemImage: preset.id == 240 ? "power" : "lock")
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
                } else if preset?.custom == true {
                    Button { stepHistory(undo: true) } label: { Image(systemName: "arrow.uturn.backward") }
                        .help("撤销上一步参数修改").disabled(!editable || past.isEmpty)
                    Button { stepHistory(undo: false) } label: { Image(systemName: "arrow.uturn.forward") }
                        .help("重做参数修改").disabled(!editable || future.isEmpty)
                    Button { resetGains() } label: { Image(systemName: "arrow.down.to.line.compact") }
                        .help("将十个频段增益归零，保留 Q 与滤波器类型；仅修改草稿")
                        .disabled(!editable || !shown.contains { EqualizerLayout.usesGain($0) && $0.gain != 0 })
                    Button {
                        comparing.toggle()
                    } label: {
                        Label("对比", systemImage: "rectangle.split.2x1")
                            .foregroundStyle(comparing ? accent : Color.secondary)
                    }
                    .help("用虚线显示设备已读回的总频响，对比当前草稿")
                    .disabled(drafts.isEmpty && !comparing)
                }
                Button { focused.toggle() } label: { Image(systemName: focused ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") }
                    .help(focused ? "退出专注调音" : "专注调音：放大均衡器，隐藏两侧参数")
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                if busy { ProgressView().controlSize(.small) }
                Button(action: refresh) { Image(systemName: "arrow.clockwise") }
                    .help("重新读取设备参数")
                    .disabled(!refreshEnabled)
            }
            .controlSize(.small)

            graph.frame(height: graphHeight)

            if let active { bandPicker(active: active) }

            if !bands.isEmpty {
                HStack(spacing: 13) {
                    Label("总频响", systemImage: "chart.xyaxis.line")
                        .foregroundStyle(accent)
                        .help("所有频段与全局增益合成后的频率响应")
                    Label("圆点 · 总响应", systemImage: "circle")
                        .foregroundStyle(.secondary)
                        .help("圆点高度表示总响应，包含全局增益及其他频段。单段增益为 0 dB 时，总响应不一定为 0 dB。")
                    Spacer(minLength: 6)
                    if comparing {
                        Text("虚线 · 设备读回总频响").foregroundStyle(accent)
                    } else if editable {
                        Text(drafts.isEmpty ? "上下拖动 · 频点固定" : "草稿未应用").foregroundStyle(.secondary)
                    }
                    if let globalGain {
                        Text("全局 \(globalGain, specifier: "%.1f") dB")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .help("合成曲线和圆点高度都包含全局增益")
                    }
                }
                .font(.caption)
            }

            if let active {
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
            comparing = false
            past = []
            future = []
            dragRecorded = false
        }
        .onChange(of: bands) { old, new in
            let unchanged = Set(new.filter { old.contains($0) }.map(\.index))
            drafts = drafts.filter { unchanged.contains($0.key) }
            // Confirmed device values are a new baseline. History from the old
            // baseline must not reintroduce an already committed band as a draft.
            if old != new {
                comparing = false
                past = []
                future = []
                dragOrigin = nil
                dragRecorded = false
            }
        }
    }

    private var graph: some View {
        GeometryReader { proxy in
            let plot = EqualizerLayout.plot(in: proxy.size)
            ZStack(alignment: .topLeading) {
                grid(plot)
                    .accessibilityHidden(true)

                if complete, let gain = globalGain {
                    let values = SoundResponse.plotPoints(bands: shown, globalGain: gain)
                    Canvas { context, _ in
                        var curve = Path()
                        for (index, value) in values.enumerated() {
                            let x = plot.minX + plot.width * SoundResponse.fraction(at: value.frequency)
                            let point = CGPoint(x: x, y: EqualizerLayout.y(for: value.gain, in: plot))
                            if index == 0 { curve.move(to: point) } else { curve.addLine(to: point) }
                        }
                        var fill = curve
                        fill.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
                        fill.addLine(to: CGPoint(x: plot.minX, y: plot.maxY))
                        fill.closeSubpath()
                        context.fill(fill, with: .linearGradient(
                            Gradient(colors: [accent.opacity(0.24), accent.opacity(0.015)]),
                            startPoint: CGPoint(x: plot.midX, y: plot.minY),
                            endPoint: CGPoint(x: plot.midX, y: plot.maxY)))
                        context.stroke(
                            curve,
                            with: .color(accent),
                            style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                        )
                    }
                    .accessibilityLabel("计算的均衡器频率响应")
                    .allowsHitTesting(false)
                    if comparing {
                        let baseline = SoundResponse.plotPoints(bands: bands, globalGain: gain)
                        Canvas { context, _ in
                            var path = Path()
                            for (index, value) in baseline.enumerated() {
                                let x = plot.minX + plot.width * SoundResponse.fraction(at: value.frequency)
                                let point = CGPoint(x: x, y: EqualizerLayout.y(for: value.gain, in: plot))
                                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                            }
                            context.stroke(path, with: .color(accent.opacity(0.67)),
                                           style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [5, 4]))
                        }
                        .allowsHitTesting(false)
                        .accessibilityLabel("设备读回的参考总频响")
                    }
                } else {
                    Text(preset?.id == 240 ? "EQ 已关闭" : "读取完整频段后显示频响")
                        .font(.callout).foregroundStyle(.secondary)
                        .position(x: plot.midX, y: plot.midY)
                        .allowsHitTesting(false)
                }

                if complete {
                    if let active { controlGuide(active, plot: plot) }
                    ForEach(shown) { band in handle(band, plot: plot) }
                    /// Analytic horizontal ripples below the response, matching the studio concept.
                    if let curves = EqualizerLayout.contours(shown, globalGain: globalGain ?? 0) {
                        contourLines(curves, plot: plot, accent: accent, scheme: scheme)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    if let active, let total = totalResponse(at: active) {
                        let center = position(of: active, in: plot)
                        Text(EqualizerLayout.responseLabel(total))
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color(nsColor: .controlBackgroundColor), in: Capsule())
                            // The response readout uses the exact same vertical
                            // coordinate as its node and grid line. Keep it in
                            // a dedicated margin so it cannot cover other bands.
                            .position(x: plot.maxX + 34, y: center.y)
                            .allowsHitTesting(false)
                            .accessibilityLabel("所选频点总响应 \(total, specifier: "%.1f") dB")
                    }
                }
            }
            .coordinateSpace(name: "equalizer")
        }
        .background(
            (scheme == .dark ? Color(hex: 0x15171A) : Color.white.opacity(0.55)),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12))
                .allowsHitTesting(false)
        }
        .help("按 48 kHz 参考采样率计算。实线是总频响；圆点固定在各设备频点并贴合总曲线，自定义预设在应用前可上下拖动调整该段增益。")
    }

    private func contourLines(_ curves: [[Double]], plot: CGRect, accent: Color, scheme: ColorScheme) -> some View {
        Canvas { context, _ in
            for (offset, layer) in curves.enumerated() {
                let index = Double(offset + 1)
                let count = Double(curves.count)
                let opacity = (scheme == .dark ? 0.20 : 0.23) * pow(1 - index / (count + 1), 1.45)
                var line = Path()
                for (i, response) in layer.enumerated() {
                    let fraction = Double(i) / Double(max(1, layer.count - 1))
                    let x = plot.minX + plot.width * CGFloat(fraction)
                    let y = EqualizerLayout.contourY(response: response, layer: index, xFraction: fraction, layers: count, plot: plot)
                    if i == 0 { line.move(to: CGPoint(x: x, y: y)) }
                    else { line.addLine(to: CGPoint(x: x, y: y)) }
                }
                context.stroke(line, with: .color(accent.opacity(opacity)), lineWidth: 0.85)
            }
        }
    }

    private func grid(_ plot: CGRect) -> some View {
        Canvas { context, _ in
            context.draw(
                Text("dB").font(.system(size: 9)).foregroundStyle(.secondary),
                at: CGPoint(x: 10, y: 5),
                anchor: .topLeading
            )
            for hz in shown.map(\.frequency) {
                let x = EqualizerLayout.columnX(for: hz, in: plot)
                var marker = Path()
                marker.move(to: CGPoint(x: x, y: plot.minY))
                marker.addLine(to: CGPoint(x: x, y: plot.maxY))
                context.stroke(marker, with: .color(.primary.opacity(0.085)), lineWidth: 1)
            }
            for db in [-24.0, -18, -12, -6, 0, 6, 12] {
                let y = EqualizerLayout.y(for: db, in: plot)
                var marker = Path()
                marker.move(to: CGPoint(x: plot.minX, y: y))
                marker.addLine(to: CGPoint(x: plot.maxX, y: y))
                context.stroke(marker, with: .color(.primary.opacity(db == 0 ? 0.28 : 0.085)),
                               style: StrokeStyle(lineWidth: 1, dash: db == 0 ? [] : [2, 4]))
                context.draw(
                    Text(db == 0 ? "0" : db.formatted(.number.sign(strategy: .always(includingZero: false))))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary),
                    at: CGPoint(x: plot.minX - 7, y: y),
                    anchor: .trailing
                )
            }
        }
        .allowsHitTesting(false)
    }

    private func controlGuide(_ band: SoundBand, plot: CGRect) -> some View {
        let point = position(of: band, in: plot)
        return Path { path in
            path.move(to: point)
            path.addLine(to: CGPoint(x: point.x, y: plot.maxY))
            path.move(to: CGPoint(x: plot.minX, y: point.y))
            path.addLine(to: CGPoint(x: plot.maxX + 6, y: point.y))
        }
        .stroke(
            accent.opacity(0.32),
            style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [3, 3])
        )
        .allowsHitTesting(false)
    }

    private func handle(_ band: SoundBand, plot: CGRect) -> some View {
        let center = position(of: band, in: plot)
        let isSelected = band.index == active?.index
        let diameter: CGFloat = isSelected ? 22 : 18
        return ZStack {
            if isSelected {
                Circle()
                    .fill(accent.opacity(0.16))
                    .frame(width: 31, height: 31)
            }
            Text("\(band.index + 1)")
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(
                    isSelected
                        ? Color(hex: scheme == .dark ? 0x251E17 : 0xFFFFFF)
                        : Color.primary
                )
                .frame(width: diameter, height: diameter)
                .background(
                    isSelected ? accent : Color(nsColor: .controlBackgroundColor),
                    in: Circle()
                )
                .overlay {
                    Circle().strokeBorder(accent.opacity(isSelected ? 1 : 0.58),
                                          lineWidth: isSelected ? 1.5 : 1)
                }
                .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
        }
        .frame(width: 32, height: 32)
        .contentShape(Circle())
        .onTapGesture { selected = band.index }
        .onTapGesture(count: 2) {
            selected = band.index
            guard editable, EqualizerLayout.usesGain(band) else { return }
            let current = drafts[band.index] ?? band
            guard current.gain != 0 else { return }
            recordEdit()
            var flat = current
            flat.gain = 0
            applyDraft(flat)
        }
        .accessibilityLabel("频段 \(band.index + 1)，\(band.frequency) Hz")
        .accessibilityValue(accessibilityValue(for: band))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(helpText(for: band))
        .gesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .named("equalizer"))
                .onChanged { gesture in
                    guard editable else { return }
                    if dragOrigin?.index != band.index {
                        dragOrigin = band
                        dragRecorded = false
                        selected = band.index
                    }
                    if !dragRecorded {
                        past.append(drafts)
                        future = []
                        dragRecorded = true
                    }
                    guard let origin = dragOrigin, origin.index == band.index else { return }
                    let changed = EqualizerLayout.band(
                        from: origin,
                        translation: gesture.translation,
                        in: plot,
                        usesGain: EqualizerLayout.usesGain(origin)
                    )
                    if (try? changed.payload()) != nil {
                        applyDraft(changed)
                    }
                }
                .onEnded { _ in dragOrigin = nil; dragRecorded = false },
            including: editable ? .all : .none
        )
        .position(center)
        .zIndex(isSelected ? 2 : 1)
    }

    private func bandPicker(active: SoundBand) -> some View {
        GeometryReader { proxy in
            let plot = EqualizerLayout.plot(in: CGSize(width: proxy.size.width, height: 204))
            let width = EqualizerLayout.bandButtonWidth(in: plot)
            ZStack(alignment: .topLeading) {
                ForEach(shown) { band in
                    Button { selected = band.index } label: {
                        HStack(spacing: 3) {
                            Text(Self.hzLabel(band.frequency)).fontWeight(.medium)
                        }
                        .font(.system(size: 10, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.66)
                        .padding(.horizontal, 3)
                        .frame(width: width, height: 26)
                        .foregroundStyle(band.index == active.index ? accent : Color.primary)
                        .background {
                            if band.index == active.index {
                                Capsule(style: .continuous).fill(accent.opacity(0.10))
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("第 \(band.index + 1) 段，\(band.frequency) Hz")
                    .accessibilityAddTraits(band.index == active.index ? .isSelected : [])
                    .help("第 \(band.index + 1) 段 · \(Self.hzLabel(band.frequency))")
                    .position(
                        x: EqualizerLayout.columnX(for: band.frequency, in: plot),
                        y: proxy.size.height / 2
                    )
                }
            }
        }
        .frame(height: 30)
    }

    private func bandReadout(_ band: SoundBand) -> some View {
        HStack(spacing: 10) {
            Text("第 \(band.index + 1) 段").foregroundStyle(.secondary)
            Text("\(band.frequency.formatted(.number.grouping(.never))) Hz")
            if EqualizerLayout.usesGain(band) {
                Text("段增益 \(band.gain, specifier: "%.1f") dB")
            }
            if let total = totalResponse(at: band) {
                Text("总响应 \(EqualizerLayout.responseLabel(total))")
                    .foregroundStyle(.secondary)
            }
            Text("Q \(band.q, specifier: "%.2f")")
            Text(Self.filterName(band.filter))
            Spacer(minLength: 0)
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(minHeight: 28, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func controls(for band: SoundBand) -> some View {
        let modified = bands.first { $0.index == band.index } != band
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(String(format: "%02d", band.index + 1)).font(.system(size: 20, weight: .semibold, design: .monospaced)).foregroundStyle(accent)
                    Text(Self.hzLabel(band.frequency)).fontWeight(.semibold)
                }.frame(width: 62, alignment: .leading)
                editorField("段增益 dB") {
                    TextField("增益 dB", value: field(\.gain, band: band),
                              format: .number.precision(.fractionLength(1)))
                        .labelsHidden()
                        .disabled(!EqualizerLayout.usesGain(band))
                }.frame(width: 74)
                editorField("Q 值") {
                    TextField("Q 值", value: field(\.q, band: band),
                              format: .number.precision(.fractionLength(2)))
                        .labelsHidden()
                }.frame(width: 63)
                editorField("滤波类型") {
                    Picker("滤波类型", selection: field(\.filter, band: band)) {
                        ForEach(SoundBand.filters, id: \.0) { Text($0.1).tag($0.0) }
                    }.labelsHidden()
                }.frame(width: 100)
                Spacer(minLength: 4)
                Button("撤销") { drafts[band.index] = nil }.disabled(!modified)
                Button("应用本段") { apply(band) }
                    .buttonStyle(.bordered)
                    .tint(modified ? accent : nil)
                    .disabled(!modified || (try? band.payload()) == nil)
            }

        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Color.primary.opacity(scheme == .dark ? 0.035 : 0.025),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        }
        .font(.system(size: 12))
        .controlSize(.small)
        .textFieldStyle(.roundedBorder)
    }

    private func editorField<Content: View>(_ label: String,
                                            @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            content()
        }
    }

    private func field<Value>(_ key: WritableKeyPath<SoundBand, Value>,
                              band: SoundBand) -> Binding<Value> {
        Binding(get: { (drafts[band.index] ?? band)[keyPath: key] }, set: { value in
            var draft = drafts[band.index] ?? band
            draft[keyPath: key] = value
            if (try? draft.payload()) != nil {
                recordEdit()
                applyDraft(draft)
            }
        })
    }

    private func recordEdit() {
        guard past.last != drafts else { return }
        past.append(drafts)
        if past.count > 80 { past.removeFirst(past.count - 80) }
        future = []
    }

    private func applyDraft(_ band: SoundBand) {
        if bands.first(where: { $0.index == band.index }) == band {
            drafts[band.index] = nil
        } else {
            drafts[band.index] = band
        }
    }

    private func stepHistory(undo: Bool) {
        guard editable else { return }
        comparing = false
        if undo {
            guard let previous = past.popLast() else { return }
            future.append(drafts)
            drafts = previous
        } else {
            guard let next = future.popLast() else { return }
            past.append(drafts)
            drafts = next
        }
        dragOrigin = nil
    }

    private func resetGains() {
        guard editable else { return }
        var updated = drafts
        for band in bands where EqualizerLayout.usesGain(band) {
            var flat = updated[band.index] ?? band
            flat.gain = 0
            if flat == band { updated[band.index] = nil } else { updated[band.index] = flat }
        }
        guard updated != drafts else { return }
        recordEdit()
        drafts = updated
        comparing = false
    }

    private func position(of band: SoundBand, in plot: CGRect) -> CGPoint {
        let total = SoundResponse.response(
            bands: shown,
            globalGain: globalGain ?? 0,
            at: Double(band.frequency)
        )
        return CGPoint(
            x: EqualizerLayout.columnX(for: band.frequency, in: plot),
            y: EqualizerLayout.y(for: total, in: plot)
        )
    }

    private func totalResponse(at band: SoundBand) -> Double? {
        guard complete, let globalGain else { return nil }
        return SoundResponse.response(
            bands: shown,
            globalGain: globalGain,
            at: Double(band.frequency)
        )
    }

    private func accessibilityValue(for band: SoundBand) -> String {
        var parts = ["\(band.frequency) Hz"]
        if EqualizerLayout.usesGain(band) {
            parts.append("段增益 \(EqualizerLayout.responseLabel(band.gain))")
        }
        if let total = totalResponse(at: band) { parts.append("总响应 \(EqualizerLayout.responseLabel(total))") }
        parts.append("Q \(String(format: "%.2f", band.q))")
        parts.append(Self.filterName(band.filter))
        return parts.joined(separator: "，")
    }

    private func helpText(for band: SoundBand) -> String {
        var parts = ["第 \(band.index + 1) 段", "\(band.frequency) Hz，频点固定"]
        if EqualizerLayout.usesGain(band) {
            parts.append("段增益 \(EqualizerLayout.responseLabel(band.gain))")
        }
        if let total = totalResponse(at: band) { parts.append("总响应 \(EqualizerLayout.responseLabel(total))") }
        parts.append(Self.filterName(band.filter))
        return parts.joined(separator: " · ")
    }

    private static func filterName(_ value: Int) -> String {
        SoundBand.filters.first { $0.0 == value }?.1 ?? "—"
    }

    private static func hzLabel(_ hz: Int) -> String {
        if hz < 1000 { return "\(hz) Hz" }
        let value = (Double(hz) / 1000).formatted(.number.precision(.fractionLength(0...2)))
        return "\(value) kHz"
    }
}
