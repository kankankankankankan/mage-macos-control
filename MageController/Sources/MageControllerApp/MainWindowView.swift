// [INPUT]: ControllerVM confirmed device state and local key configuration.
// [OUTPUT]: Main panel layout, shared key hover, and explicit device states.
// [POS]: UI projection; device operations remain gated by the model.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import SwiftUI
import MageKit

// MARK: - 窗口透明配置（配合 hiddenTitleBar 实现悬浮玻璃卡片）

struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ConfigView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    /// 窗口拖动层：不实现 mouseDown，点击直接交给 NSWindow 的
    /// isMovableByWindowBackground 原生背景拖动——由 WindowServer 合成器加速
    /// 移动窗口（官方写法，高刷屏不掉帧）。应用层 performDrag/手动跟环都会顿挫。
    /// 只铺在顶部标题栏区域（勿全窗口铺——点按留白会误拖窗口）。
    struct DragLayer: NSViewRepresentable {
        func makeNSView(context: Context) -> NSView { DragView() }
        func updateNSView(_ nsView: NSView, context: Context) {}

        final class DragView: NSView {
            // 窗口非激活时也能直接拖动
            override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        }
    }

    final class ConfigView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            configure()
        }
        override func layout() {
            super.layout()
            configure()
        }
        private func configure() {
            guard let w = window else { return }
            w.styleMask.insert(.fullSizeContentView)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = true
            w.titlebarAppearsTransparent = true
            // 无标题栏窗口：按住玻璃空白处即可拖动
            w.isMovableByWindowBackground = true
        }
    }
}

// MARK: - 窗口拖动（双轨：真实鼠标走 AppKit performDrag，合成事件走手动循环）

extension NSView {
    /// 按住拖动窗口。
    /// - 真实用户输入：交给 `window.performDrag(with:)` —— AppKit 原生跟踪循环，
    ///   无坐标系换算、无漂移，社区标准做法（Quill / Apple 文档 10.11+ 推荐）。
    /// - 合成或远程输入事件（事件源 PID≠0）：performDrag 不生效，
    ///   退回手动循环；手动循环内置看门狗：左键未按下即退出、单事件位移 >100px
    ///   视为注入风暴直接丢弃——根治「松手后窗口还在自己乱飘」。
    func beginManualDrag(with event: NSEvent) {
        guard let window else { return }

        // 高刷屏拖动掉帧优化：透明玻璃窗口拖动时每帧重算投影是大头，
        // 拖动期间临时关阴影、松手恢复（社区通用做法）
        window.hasShadow = false

        defer { window.hasShadow = true }

        var isSynthesized = false
        if let cgEvent = event.cgEvent {
            // 合成事件（CGEventPost 注入）的 source Unix PID ≠ 0；真实硬件输入为 0
            isSynthesized = cgEvent.getIntegerValueField(.eventSourceUnixProcessID) != 0
        }

        if !isSynthesized {
            window.performDrag(with: event)
            return
        }

        var last = event.locationInWindow
        while true {
            guard let e = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) else { break }
            if e.type == .leftMouseUp { break }
            // 看门狗：按钮已松开（事件流与真实状态失步）立即退出，不再跟
            guard NSEvent.pressedMouseButtons & 1 != 0 else { break }
            let p = e.locationInWindow
            let dx = p.x - last.x, dy = p.y - last.y
            last = p
            // 注入风暴 / 异常大位移：丢弃不跟，避免窗口被合成流拖飞
            guard abs(dx) < 100, abs(dy) < 100 else { continue }
            var origin = window.frame.origin
            origin.x += dx
            origin.y += dy
            window.setFrameOrigin(origin)
        }
    }
}

// MARK: - 主视图

struct MainWindowView: View {
    @EnvironmentObject var vm: ControllerVM
    @StateObject private var recorder = KeyRecorder.shared
    @State private var config = KeyConfig()
    @State private var recordingRow: RowID? = nil
    @State private var shellRow: RowID? = nil
    @State private var shellDraft = ""
    @State private var hoveredRow: RowID? = nil
    @State private var focusedEQ = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    typealias RowID = DeviceKey
    static let preferredSize = NSSize(width: 1180, height: 800)
    static let minimumSize = NSSize(width: 860, height: 600)

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(LinearGradient(
                    colors: colorScheme == .dark
                        ? [Color(hex: 0x202227), Color(hex: 0x15171A)]
                        : [Color(hex: 0xF7F7F8), Color(hex: 0xEBEDF0)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("M").font(.system(size: 23, weight: .black, design: .rounded).italic())
                        .foregroundStyle(KeyHoverStyle.tint(for: colorScheme))
                    Text("MAGE").font(.system(size: 17, weight: .bold).italic())
                    Text("Controller").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                    Spacer()
                    Text("调音台").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    Spacer()
                    Circle().fill(statusColor).frame(width: 6, height: 6)
                    Text(deviceConnectionLabel).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.leading, 82)
                .padding(.trailing, 20)
                .frame(height: 46)
                .allowsHitTesting(false)
                Divider()
                HStack(alignment: .top, spacing: focusedEQ ? 0 : 18) {
                    if !focusedEQ {
                        VStack(spacing: 0) {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 14) {
                                    leftPanel
                                    Divider()
                                    mappingPanel
                                }
                                .padding(.trailing, 5)
                                .padding(.bottom, 4)
                            }
                            HStack(spacing: 8) {
                                Link("GitHub 项目", destination: URL(string: "https://github.com/kankankankankankan/mage-macos-control")!)
                                    .help("打开 MAGE Controller GitHub 仓库")
                                    .font(.caption)
                                Spacer(minLength: 4)
                                AppUpdateFooter()
                            }
                            .padding(.top, 8)
                            .padding(.trailing, 5)
                        }
                        .frame(width: 234)
                        Divider()
                    }
                    GeometryReader { geometry in
                        SoundParametersView(vm: vm,
                                            graphHeight: focusedEQ
                                                ? max(260, geometry.size.height - 184)
                                                : min(310, max(160, geometry.size.height - 390)),
                                            focused: $focusedEQ)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
        }
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
        // 仅顶部标题栏区域可拖动窗口：全窗口拖动层会让点按留白/缝隙时误拖（用户报「乱飘」）；
        // 左侧留出红绿灯区域，避免遮挡关闭按钮
        .overlay(alignment: .top) {
            WindowConfigurator.DragLayer()
                .frame(height: 36)
                .padding(.leading, 84)
        }
        .ignoresSafeArea()
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .background(WindowConfigurator())
        .onAppear { config = vm.loadConfig() }
        .onDisappear { recorder.stop(); recordingRow = nil; hoveredRow = nil; focusedEQ = false }
        .onExitCommand { if focusedEQ { focusedEQ = false } }
        .onChange(of: recorder.capturedName) { _, name in
            guard let name, let row = recordingRow else { return }
            recordingRow = nil
            let mods = recorder.capturedMods
            let saved = apply(.keystroke(key: name, modifiers: mods), to: row)
            recorder.capturedName = nil
            if saved {
                fileLog("录制: 应用到 \(row.rawValue) -> \(name) + \(mods.joined(separator: "+"))")
            }
        }
        .onChange(of: recorder.recording) { _, on in
            if !on { recordingRow = nil }
        }
    }

    private var statusTitle: String {
        if vm.deviceTransitioning { return "MAGE 雪漫天 · 重新连接中" }
        if !vm.connected || !vm.audioReady { return vm.statusMessage }
        if vm.panelPreview { return "MAGE 雪漫天 · 本机预览" }
        return vm.diagnosticReadOnly ? "MAGE 雪漫天 · 已连接 · 只读诊断" : "MAGE 雪漫天 · 已连接"
    }

    private var statusColor: Color {
        if vm.connectionNeedsAttention { return .orange }
        if vm.connected && !vm.audioReady { return .orange }
        if vm.connected { return Color(hex: 0x34C759) }
        return Color.primary.opacity(0.25)
    }

    // MARK: 左栏：设备状态

    private var leftPanel: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("设备控制").font(.system(size: 15, weight: .semibold))
                Spacer()
                Circle().fill(statusColor).frame(width: 5, height: 5)
                Text(deviceConnectionLabel)
                    .font(.caption).foregroundStyle(.secondary)
            }
            .help(statusTitle)
            if !vm.deviceStateAvailable {
                Button("重新连接") { vm.reconnectDevice() }
                    .controlSize(.small).disabled(!vm.reconnectEnabled)
            }

            DeviceLineArt(
                musicOn: vm.modeStateAvailable && vm.ledOn && !vm.gameMode,
                gameOn: vm.modeStateAvailable && vm.ledOn && vm.gameMode,
                s71On: vm.deviceStateAvailable && vm.ledOn && vm.surround71,
                micOn: vm.deviceStateAvailable && vm.ledOn && vm.micOn,
                rate: vm.sampleRate,
                highlightedKey: hoveredRow
            )
            .frame(width: 216, height: 118)
            .frame(maxWidth: .infinity)
            .padding(.top, 4)

            // 灯位图例（颜色与线稿灯一致：跟随采样率）
            let lampTint = lampColor(rate: vm.sampleRate)
            HStack(spacing: 8) {
                legendDot(on: vm.modeStateAvailable && vm.ledOn && !vm.gameMode, "音乐", color: lampTint)
                legendDot(on: vm.modeStateAvailable && vm.ledOn && vm.gameMode, "游戏", color: lampTint)
                legendDot(on: vm.deviceStateAvailable && vm.ledOn && vm.surround71, "7.1", color: lampTint)
                legendDot(on: vm.deviceStateAvailable && vm.ledOn && vm.micOn, "麦克风", color: Color(hex: 0x4FC3F7))
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 4)

            HStack {
                Text("输出采样率").font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Menu(vm.deviceStateAvailable ? formatRate(vm.sampleRate) : "—") {
                    ForEach(vm.availableRates, id: \.self) { rate in
                        Button(formatRate(rate)) { vm.setRate(rate) }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(!vm.deviceControlsReady || vm.availableRates.isEmpty)
                .help("手动设置 macOS 输出设备格式")
            }
            DeviceSwitchRow(title: "指示灯", icon: "lightbulb.max.fill",
                            isOn: vm.displayedLED, enabled: vm.deviceControlsReady,
                            stateKnown: vm.deviceStateAvailable,
                            pending: vm.settings.pending?.setting == .indicator,
                            showsBackground: false, activeTint: KeyHoverStyle.tint(for: colorScheme)) { vm.toggleLED() }
            DeviceSwitchRow(title: "7.1 环绕", icon: "speaker.wave.3.fill",
                            isOn: vm.surround71, enabled: vm.deviceControlsReady,
                            stateKnown: vm.deviceStateAvailable, pending: vm.deviceTransitioning,
                            showsBackground: false, activeTint: KeyHoverStyle.tint(for: colorScheme)) { vm.toggle71() }

            DeviceSwitchRow(title: "自动恢复麦克风", icon: "mic.badge.plus",
                            isOn: config.micAutoUnmute, enabled: true,
                            showsBackground: false, activeTint: KeyHoverStyle.tint(for: colorScheme)) {
                var updated = config
                updated.micAutoUnmute.toggle()
                if vm.saveConfig(updated) { config = updated }
            }

            if !deviceControlMessage.isEmpty {
                Text(deviceControlMessage).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var deviceConnectionLabel: String {
        if vm.panelPreview { return "本机预览" }
        if vm.deviceTransitioning { return "重新连接中" }
        if !vm.connected { return "未连接" }
        return vm.deviceStateAvailable ? "已连接" : "音频恢复中"
    }

    private var deviceControlMessage: String {
        if let message = vm.settingMessage { return message }
        if vm.deviceTransitioning { return vm.statusMessage }
        return ""
    }

    private func legendDot(on: Bool, _ label: String, color: Color = Color(hex: 0x4FC3F7)) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(on ? color : Color.primary.opacity(0.25))
                .frame(width: 6, height: 6)
                .shadow(color: on ? color.opacity(0.4) : .clear, radius: 4)
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(on ? Color.primary : .secondary)
        }
    }

    /// 官方说明书灯色：音乐/游戏灯 PCM≤48kHz 浅蓝、PCM>48kHz 黄、DSD 绿
    /// （DSD 状态 CoreAudio 无法判别，暂按 PCM 档位着色）
    private func lampColor(rate: Double) -> Color {
        rate <= 48050 ? Color(hex: 0x4FC3F7) : .yellow
    }

    // MARK: 按键映射

    private var mappingPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("按键映射")
                .font(.system(size: 14, weight: .semibold))
                .frame(height: 16)
            Text("实体键需逐键实按确认；相同信号会合并显示")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)

            VStack(alignment: .leading, spacing: 7) {
                ForEach(RowID.allCases, id: \.self) { row in
                    bindingRow(row)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 32)
                        .background {
                            let tint = KeyHoverStyle.tint(for: colorScheme)
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(hoveredRow == row ? tint.opacity(0.15) : .clear)
                        }
                        .contentShape(Rectangle())
                        .onHover { inside in
                            if inside { hoveredRow = row }
                            else if hoveredRow == row { hoveredRow = nil }
                        }
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hoveredRow == row)
                }
                if let row = shellRow {
                    shellEditor(row)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)

            Divider()
                .padding(.top, 8)

            DeviceSwitchRow(title: "按键拦截", icon: "keyboard.badge.ellipsis",
                            isOn: vm.helperRunning, enabled: vm.helperControlEnabled,
                            showsBackground: false, activeTint: KeyHoverStyle.tint(for: colorScheme)) { vm.toggleHelper() }

            if !helperStatusText.isEmpty {
                Text(helperStatusText).font(.caption).foregroundStyle(helperStatusColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let pane = vm.helperPermissionPane {
                Button(pane.buttonTitle) { vm.openHelperPermissionSettings(pane) }
                    .buttonStyle(.link)
                    .font(.system(size: 10))
            }
        }
    }

    private func shellEditor(_ row: RowID) -> some View {
        HStack(spacing: 6) {
            TextField("输入要运行的命令", text: $shellDraft) {
                if apply(.shell(shellDraft), to: row) { shellRow = nil }
            }
            .textFieldStyle(.plain)
            .font(.system(size: 11))
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(strokeColor(strong: false), lineWidth: 1)
            }

            Button {
                if apply(.shell(shellDraft), to: row) { shellRow = nil }
            } label: {
                Image(systemName: "checkmark")
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help("保存命令")

            Button {
                shellRow = nil
            } label: {
                Image(systemName: "xmark")
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help("取消")
        }
    }

    private var helperStatusText: String {
        HelperStatusPresentation.text(
            bindingMessage: vm.bindingStatusMessage,
            helperMessage: vm.helperStatusMessage,
            transitioning: vm.helperTransitioning,
            running: vm.helperRunning,
            enabled: vm.helperEnabled
        )
    }

    private var helperStatusColor: Color {
        if vm.bindingStatusMessage != nil || vm.helperStatusMessage != nil
            || (vm.helperEnabled && !vm.helperRunning) { return .orange }
        return vm.helperRunning ? Color(hex: 0x34C759) : .secondary
    }

    private func bindingRow(_ row: RowID) -> some View {
        HStack(alignment: .center, spacing: 8) {
            keycap(row)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if !row.caption.isEmpty {
                    Text(row.caption)
                        .font(.system(size: 9))
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 3)
            pill(row)
        }
        .contentShape(Rectangle())
        .help("此实体键尚未通过实按校准；当前配置只保留旧信号分组")
    }

    private func keycap(_ row: RowID) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.1))
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(strokeColor(strong: false), lineWidth: 1)
            if let symbol = row.systemSymbol {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 24, height: 24, alignment: .center)
                    .foregroundStyle(.primary)
            } else {
                Text(row.symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
            }
        }
        .frame(width: 24, height: 24)
        .shadow(color: .black.opacity(0.15), radius: 2, y: 2)
    }

    private func pill(_ row: RowID) -> some View {
        let recording = recordingRow == row && recorder.recording
        let action = action(for: row)
        return Button {
            if recording {
                recorder.stop()
                recordingRow = nil
            } else {
                recordingRow = row
                shellRow = nil
                recorder.start(timeout: 30)
            }
        } label: {
            HStack(spacing: 6) {
                if recording { RecordingDot(color: Color(hex: 0xFFD60A), size: 6, pulsing: true) }
                Text(recording ? "请按下新快捷键…" : pillText(action))
                    .font(.system(size: 11))
                    .foregroundStyle(.primary.opacity(recording || action.isKeystroke ? 1 : 0.55))
                    .lineLimit(1)
                if !recording { Image(systemName: "chevron.right").font(.system(size: 8, weight: .medium)).foregroundStyle(.tertiary) }
            }
            .padding(.horizontal, 4)
            .frame(width: 90, height: 25, alignment: .trailing)
            .background {
                Capsule().fill(Color.primary.opacity(recording ? 0.06 : 0.025))
            }
            .overlay {
                Capsule().stroke(
                    recording ? Color(hex: 0xFFD60A)
                        : Color.clear,
                    lineWidth: recording ? 1.5 : 1)
            }
        }
        .buttonStyle(.plain)
        .disabled(recordingRow != nil && !recording)
        .contextMenu {
            Button("录制新快捷键") { recordingRow = row; recorder.start(timeout: 30) }
            Button("运行命令…") {
                shellRow = row
                if case .shell(let cmd) = action { shellDraft = cmd } else { shellDraft = "" }
            }
            Button("屏蔽") { apply(.block, to: row) }
            Divider()
            Button("恢复默认") { apply(row.defaultAction, to: row) }
        }
    }

    // MARK: 配置读写

    /// 行的物理键 → 配置键码。左/右独立；上/下/Menu 共用 playPause；麦克风走 micKey
    private func action(for row: RowID) -> KeyAction {
        switch row {
        case .left:  return config.keys[MageKey.volumeDown.rawValue] ?? .block
        case .right: return config.keys[MageKey.volumeUp.rawValue] ?? .block
        case .up, .down, .menu:
            return config.keys[MageKey.playPause.rawValue] ?? .block
        case .mic:   return config.micKey
        }
    }

    @discardableResult
    private func apply(_ action: KeyAction, to row: RowID) -> Bool {
        var updated = config
        switch row {
        case .left:  updated.keys[MageKey.volumeDown.rawValue] = action
        case .right: updated.keys[MageKey.volumeUp.rawValue] = action
        case .up, .down, .menu:
            updated.keys[MageKey.playPause.rawValue] = action   // 三键同码，同步生效
        case .mic:   updated.micKey = action
        }
        guard vm.saveConfig(updated) else { return false }
        config = updated
        return true
    }

    private func pillText(_ action: KeyAction) -> String {
        switch action {
        case .block:
            return "已屏蔽"
        case .shell(let cmd):
            let short = cmd.count > 14 ? String(cmd.prefix(13)) + "…" : cmd
            return short.isEmpty ? "命令（空）" : "命令: \(short)"
        case .keystroke(let key, let mods):
            let prefix = mods.compactMap { Self.modSymbols[$0] }.joined()
            let name = key.isEmpty ? "" : Self.keySymbols[key] ?? key.uppercased()
            return prefix + name
        }
    }

    private static let modSymbols: [String: String] = [
        "command": "⌘", "option": "⌥", "control": "⌃", "shift": "⇧",
        "right_command": "右⌘", "right_option": "右⌥",
        "right_control": "右⌃", "right_shift": "右⇧",
    ]
    private static let keySymbols: [String: String] = [
        "return": "⏎", "space": "空格", "tab": "制表",
        "escape": "退出", "backspace": "删除",
    ]

    /// 玻璃描边：深色模式亮一点，浅色模式暗一点
    private func strokeColor(strong: Bool) -> Color {
        Color.primary.opacity(strong ? 0.35 : 0.18)
    }
}

// MARK: - 行定义


private extension KeyAction {
    var isKeystroke: Bool {
        if case .keystroke = self { return true }
        return false
    }
}

// MARK: - 呼吸黄点（录制态 / 指示灯标识）

struct RecordingDot: View {
    let color: Color
    let size: CGFloat
    let pulsing: Bool
    @State private var lit = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .shadow(color: color.opacity(0.8), radius: size * 0.6)
            .opacity(pulsing ? (lit ? 0.25 : 1) : 1)
            .animation(pulsing ? .easeInOut(duration: 0.8).repeatForever(autoreverses: true) : nil,
                       value: lit)
            .onAppear { if pulsing { lit = true } }
    }
}


private func formatRate(_ r: Double) -> String {
    // 与 MenuContent.formatRate 同逻辑：吸附标准档，避免 48094 →「48.1 kHz」怪值
    let standards: [Double] = [44100, 48000, 88200, 96000, 176400, 192000, 352800, 384000]
    for s in standards where abs(r - s) / s < 0.01 {
        let k = s / 1000
        let num = String(format: "%.1f", k).replacingOccurrences(of: ".0", with: "")
        return "\(num) kHz"
    }
    return r >= 1000 ? String(format: "%.1f kHz", r / 1000) : String(format: "%.0f Hz", r)
}
