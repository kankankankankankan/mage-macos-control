// [INPUT]: MageKit HID responses, USB audio snapshots, and local key configuration.
// [OUTPUT]: Device state, recovery-only reconnect, and key interception with failure-specific guidance.
// [POS]: App coordinator; preview initialization bypasses hardware and configuration access.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import SwiftUI
import Combine
import Darwin
import MageKit

// MARK: - 视图模型

private let restartRecoveryTimeout: TimeInterval = 20
private let restartRetryDelay: TimeInterval = 0.35

func fileLog(_ message: String) {
    let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(message)\n"
    let url = URL(fileURLWithPath: NSHomeDirectory() + "/.mage-controller.log")
    if let h = try? FileHandle(forWritingTo: url) {
        h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
    } else {
        try? Data(line.utf8).write(to: url)
    }
}

@MainActor
final class ControllerVM: ObservableObject {
    static let shared = ControllerVM()

    @Published private(set) var awaitingReconnect = false
    private var pending71Target: Bool?

    @Published private(set) var soundBusy = false
    @Published private(set) var soundSnapshot = SoundSnapshot()
    @Published private(set) var soundBackup: SoundBackup?
    @Published private(set) var soundBackupError: String?
    @Published private(set) var soundMessage = "尚未读取设备参数"

    @Published var connected = false {
        // 只在模式/7.1 切换过渡期全抑制（设备重枚举时设备键洪水是唯一来源）。
        // 设备离线时绝不抑制——设备已拔出，没有设备键可拦，全抑制只会误吞
        // MacBook 自带音量键（用户 2026-11-15 反馈的 bug）。
        didSet {
            keyTap.suppressAllMediaKeys = deviceTransitioning
            if !connected { clearDeviceReadbackState() }
        }
    }
    @Published private(set) var audioReady = false
    @Published var pid: Int = 0
    @Published var ledOn = false
    @Published var micOn = false
    @Published var surround71 = false
    /// 音效模式：true=游戏（PEQ 预设 ≥256），false=HiFi/BYPASS。与 7.1 相互独立
    @Published var gameMode = false
    @Published private(set) var gameModeKnown = false
    @Published var sampleRate: Double = 0
    @Published var availableRates: [Double] = []
    @Published var helperRunning = false
    @Published var helperEnabled = false
    @Published var helperTransitioning = false
    @Published var helperStatusMessage: String?
    @Published private(set) var helperPermissionPane: KeyAccessPermissions.SettingsPane?
    @Published var bindingStatusMessage: String?
    @Published var statusMessage = "未连接"
    @Published private(set) var settings = DeviceSettingState()
    @Published private(set) var settingMessage: String?
    @Published private(set) var deviceTransitioning = false {
        didSet { keyTap.suppressAllMediaKeys = deviceTransitioning }
    }

    private let channel = VendorChannel()
    /// 免拦截 v2：App 内按键识别 + 系统事件抑制（替代旧 seize + helper 方案）
    private let keyTap = KeyTapV2()
    private var pollWork: DispatchWorkItem?
    private let pollLock = NSLock()
    let diagnosticReadOnly = CommandLine.arguments.contains("--read-only")
    let panelPreview: Bool
    private var helperProcess: Process?
    private var helperLogHandle: FileHandle?
    private var helperStopRequested = false
    private var configReadFailed = false
    private var lastHelperStatusDate: Date?
    private var transitionErrorMessage: String?
    private var deviceTransitionID: UUID?
    private let transitionInterlock = DeviceTransitionInterlock()
    /// Keep key listeners suspended until HID and audio have both recovered.
    private var resumeKeyTapAfterTransition = false
    private var helperRecoveryGeneration = 0
    private var shortcutRelayObserver: NSObjectProtocol?
    /// 轮询连续失败次数：设备 HID 偶发抖动（按键爆发时忙）单次失败不打掉已连接态，
    /// 连续 3 次（约 6 秒）才判定离线——修菜单栏面板「闪断置灰」
    private var pollFailures = 0

    // 界面能力只取决于设备真实可用态。settings.pending 和短暂的 helper
    // 生命周期转换只限制写入，不用于 disabled 外观，避免整页同时发灰闪一下。
    var deviceControlsReady: Bool {
        connected && audioReady && !deviceTransitioning && !diagnosticReadOnly && !soundBusy
    }

    // 写操作统一门禁：一次只允许一个设备设置请求。
    var deviceControlsEnabled: Bool {
        deviceControlsReady && !helperTransitioning && settings.pending == nil
    }

    /// HID can reappear before CoreAudio. Device values are only displayable after both are ready.
    var deviceStateAvailable: Bool { connected && audioReady && !deviceTransitioning }

    var modeStateAvailable: Bool { deviceStateAvailable && gameModeKnown }
    var modeTitle: String { modeStateAvailable ? (gameMode ? "游戏模式" : "HiFi 模式") : "模式未确认" }
    var connectionNeedsAttention: Bool {
        deviceTransitioning || (connected && !audioReady) || transitionErrorMessage != nil
    }

    var displayedLED: Bool {
        guard deviceStateAvailable else { return false }
        return settings.target(for: .indicator) ?? ledOn
    }

    var displayedMic: Bool {
        guard deviceStateAvailable else { return false }
        return settings.target(for: .microphone) ?? micOn
    }

    var displayedGameMode: Bool {
        guard deviceStateAvailable else { return false }
        return settings.target(for: .gameMode) ?? gameMode
    }

    var helperControlEnabled: Bool {
        !deviceTransitioning && !helperTransitioning && !awaitingReconnect && !soundBusy
    }

    var reconnectEnabled: Bool {
        !deviceTransitioning && !helperTransitioning && settings.pending == nil && !soundBusy
    }

    private static let homeURL = FileManager.default.homeDirectoryForCurrentUser
    private static let configURL = homeURL
        .appendingPathComponent(".config/mage-controller/config.json")
    private static let runtimeDirectoryURL = homeURL
        .appendingPathComponent("Library/Application Support/MAGE Controller", isDirectory: true)
    private static let helperPIDURL = runtimeDirectoryURL.appendingPathComponent("mage-helper.pid")
    private static let helperStatusURL = runtimeDirectoryURL
        .appendingPathComponent("mage-helper-status.json")
    private static let helperLogURL = homeURL
        .appendingPathComponent("Library/Logs/MAGE Controller/mage-helper.log")
    private var configStore: KeyConfigStore {
        KeyConfigStore(url: Self.configURL)
    }

    private func clearDeviceReadbackState() {
        soundSnapshot = SoundSnapshot()
        soundBackup = nil
        soundBackupError = nil
        soundMessage = "设备未连接，请连接后读取参数"
        audioReady = false
        pid = 0
        ledOn = false
        micOn = false
        surround71 = false
        gameMode = false
        gameModeKnown = false
        sampleRate = 0
        availableRates = []
    }

    init(panelPreview: Bool = CommandLine.arguments.contains("--panel-preview")) {
        self.panelPreview = panelPreview
        guard UpdateLaunchPolicy.permitsCurrentProcess() else {
            statusMessage = "请从正式安装目录打开 MAGE Controller"
            return
        }
        if panelPreview {
            connected = true
            audioReady = true
            pid = 0x4022
            ledOn = true
            micOn = true
            gameModeKnown = true
            sampleRate = 96_000
            availableRates = [44_100, 48_000, 96_000, 192_000]
            statusMessage = "本机预览"
            if CommandLine.arguments.contains("--open-window") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    NotificationCenter.default.post(name: .openKeysWindow, object: nil)
                }
            }
            return
        }
        helperEnabled = loadConfig().helperEnabled
        shortcutRelayObserver = DistributedNotificationCenter.default().addObserver(
            forName: ShortcutRelay.notificationName,
            object: nil,
            queue: OperationQueue.main
        ) { [weak self] notification in
            guard let request = ShortcutRelay.Request(notification: notification) else {
                fileLog("快捷键请求格式无效，已忽略")
                return
            }
            Task { @MainActor [weak self] in
                self?.handleShortcutRequest(request)
            }
        }
        channel.onPush = { [weak self] cmd, payload in
            guard let self else { return }
            Task { @MainActor in self.handlePush(cmd: cmd, payload: payload) }
        }
        // 零流量断线检测：IOHIDDevice 移除通知直接到达，无需轮询心跳，
        // 指示灯关闭期间可以完全静默（任何 HID 流量都会点亮物理灯数秒）。
        channel.onDeviceRemoved = { [weak self] in
            Task { @MainActor in
                guard let self, !self.deviceTransitioning else { return }
                self.disconnectDevice(message: self.transitionErrorMessage ?? "未连接（等待设备）")
                fileLog("设备移除（系统通知）")
                self.poll()
            }
        }
        fileLog("App 启动，开始轮询设备")
        if CommandLine.arguments.contains("--open-window") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                NotificationCenter.default.post(name: .openKeysWindow, object: nil)
            }
        }
        if CommandLine.arguments.contains("--record-mic") {
            // 先打开按键映射窗口，等窗口创建并激活后再开始录制（本地监听需要 key window）
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                NotificationCenter.default.post(name: .openKeysWindow, object: nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                fileLog("CLI: 开始录制麦克风键绑定")
                KeyRecorder.shared.start(timeout: 600) { name, mods in
                    var cfg = self?.loadConfig() ?? KeyConfig()
                    cfg.micKey = .keystroke(key: name, modifiers: mods)
                    if self?.saveConfig(cfg) == true {
                        fileLog("CLI: 已保存 micKey = \(name) + \(mods.joined(separator: "+"))")
                    }
                }
            }
        }
        DispatchQueue.main.async { [weak self] in self?.restoreHelperIfNeeded() }
        poll()
    }

    deinit {
        if let shortcutRelayObserver {
            DistributedNotificationCenter.default().removeObserver(shortcutRelayObserver)
        }
    }

    private func handleShortcutRequest(_ request: ShortcutRelay.Request) {
        let action = KeyAction.keystroke(key: request.key, modifiers: request.modifiers)
        fileLog("helper 转交快捷键 → \(action.summary)")
        switch KeystrokeSimulator.post(key: request.key, modifiers: request.modifiers) {
        case .success:
            helperStatusMessage = nil
            fileLog("快捷键回放成功 → \(action.summary)")
            writeHelperStatus(.info, "快捷键回放成功：\(action.summary)")
        case .failure(let error):
            let message: String
            if case .eventAccessDenied = error {
                let executable = Bundle.main.executableURL?.path ?? "MAGE Controller.app"
                message = "macOS 未授予主 App 发送键盘事件的辅助功能权限：\(executable)"
            } else {
                message = "快捷键回放失败：\(error.localizedDescription)"
            }
            helperStatusMessage = message
            fileLog(message)
            writeHelperStatus(.actionError, message)
        }
    }

    private func writeHelperStatus(_ kind: HelperStatusRecord.Kind, _ message: String) {
        do {
            try FileManager.default.createDirectory(
                at: Self.runtimeDirectoryURL,
                withIntermediateDirectories: true
            )
            let record = HelperStatusRecord(kind: kind, message: message)
            let data = try JSONEncoder().encode(record)
            try data.write(to: Self.helperStatusURL, options: .atomic)
        } catch {
            fileLog("无法写入快捷键状态：\(error.localizedDescription)")
        }
    }

    @discardableResult
    func saveConfig(_ cfg: KeyConfig) -> Bool {
        if panelPreview { return true }
        guard !configReadFailed else {
            bindingStatusMessage = "配置读取失败，已停止写入；请修复 config.json 后重启应用"
            return false
        }
        do {
            try validateConfig(cfg)
            try configStore.save(cfg)
            keyTap.updateConfig(cfg)   // v2：绑定改动即时生效（替代旧 helper 的文件监听热重载）
            bindingStatusMessage = nil
            return true
        } catch {
            bindingStatusMessage = "配置未保存：\(error.localizedDescription)"
            fileLog(bindingStatusMessage ?? "配置未保存")
            return false
        }
    }

    private func validateConfig(_ cfg: KeyConfig) throws {
        for action in Array(cfg.keys.values) + [cfg.micKey] {
            if case .keystroke(let key, let modifiers) = action {
                try KeystrokeSimulator.validate(key: key, modifiers: modifiers)
            }
        }
    }

    func handlePush(cmd: UInt8, payload: [UInt8]) {
        guard deviceStateAvailable, payload.count == 1, payload[0] <= 1 else { return }
        switch MageProtocol.Cmd(rawValue: cmd) {
        case .micSwitch:
            let state = payload.first == 1
            // 自己 set 的响应走 pending 匹配，不会到这里；能到的都是物理按键推送
            guard settings.pending?.setting != .microphone else { return }
            guard state != micOn else { return }
            micOn = state
            micKeyPressed()
        case .ledLight:
            guard settings.pending?.setting != .indicator else { return }
            ledOn = payload.first == 1
        default: break
        }
    }

    /// 麦克风键被按下：执行配置的动作，并按需自动恢复设备麦克风
    private func micKeyPressed() {
        guard !panelPreview, !diagnosticReadOnly, deviceStateAvailable else { return }
        let cfg = loadConfig()
        fileLog("麦克风键 → \(cfg.micKey.summary)")
        switch cfg.micKey {
        case .block: break
        case .shell(let cmd): runShell(cmd)
        case .keystroke(let k, let mods):
            if case .failure(let error) = KeystrokeSimulator.post(key: k, modifiers: mods) {
                bindingStatusMessage = "快捷键执行失败：\(error.localizedDescription)"
                fileLog(bindingStatusMessage ?? "快捷键执行失败")
            }
        }
        if cfg.micAutoUnmute {
            let channel = channel
            let revision = settings.revision
            DispatchQueue.global().async { [weak self] in
                guard let self else { return }
                if let r = try? channel.send(cmd: .micSwitch, payload: [1], set: true) {
                    Task { @MainActor in
                        guard self.deviceStateAvailable, self.settings.revision == revision,
                              r.count == 1, r[0] <= 1 else { return }
                        self.micOn = r[0] == 1
                    }
                }
            }
        }
    }

    func loadConfig() -> KeyConfig {
        if panelPreview { return KeyConfig() }
        guard FileManager.default.fileExists(atPath: Self.configURL.path) else {
            configReadFailed = false
            return KeyConfig()
        }
        do {
            let cfg = try configStore.load()
            configReadFailed = false
            return cfg
        } catch {
            configReadFailed = true
            bindingStatusMessage = "配置读取失败，已停止写入：\(error.localizedDescription)"
            fileLog(bindingStatusMessage ?? "配置读取失败")
            return KeyConfig()
        }
    }

    private func runShell(_ cmd: String) {
        let t = Process(); t.executableURL = URL(fileURLWithPath: "/bin/zsh")
        t.arguments = ["-c", cmd]
        t.standardOutput = FileHandle.nullDevice; t.standardError = FileHandle.nullDevice
        try? t.run()
    }

    func poll(force: Bool = false) {
        guard !panelPreview else { return }
        pollWork?.cancel()
        refreshHelperState()
        guard !deviceTransitioning, settings.pending == nil, !soundBusy else { return }
        // 固件实测行为：任何 HID 流量（读/写任意命令）都会让物理指示灯点亮约 5 秒，
        // 与 cmd6 寄存器无关。官方面板的做法是只有连接/切页时发一帧，之后静默。
        // 因此指示灯关（寄存器=0）期间完全静默、不排任何轮询；拔线/重插检测
        // 靠 VendorChannel 的 IOHIDDevice 移除通知（零流量）。用户主动打开界面
        // （force）时才允许一次查询爆发（与官方面板切页行为一致，代价一次闪灯）。
        if !ledOn && connected && audioReady && !force { return }
        let revision = settings.revision
        let work = DispatchWorkItem { [weak self] in self?.pollOnce(revision: revision) }
        pollWork = work
        DispatchQueue.global().asyncAfter(deadline: .now() + 2.0, execute: work)
    }

    private func pollOnce(revision: UInt64) {
        guard pollLock.try() else {
            Task { @MainActor in self.poll() }
            return
        }
        defer { pollLock.unlock() }
        do {
            if !channel.isConnected {
                _ = try channel.open()
            }
            let led = try Self.validatedSwitchResponse(channel.send(cmd: .ledLight))
            let mic = try Self.validatedSwitchResponse(channel.send(cmd: .micSwitch))
            let s71 = try Self.validatedSwitchResponse(channel.send(cmd: .channel71Switch))
            // 音效模式：读 EQ 预设（240=HiFi/BYPASS；≥256=游戏），回包解析失败不阻断轮询
            let peq = (try? channel.send(cmd: .peqPre)) ?? []
            let presetID = MageProtocol.peqPresetValue(peq)
            let game = presetID.flatMap { id in
                SoundPreset.all.first(where: { $0.id == id })?.game
            }
            let audio = AudioControl.recoverySnapshot(from: AudioControl.mageDevices())
            Task { @MainActor in
                guard self.applyDevicePoll(led: led, mic: mic, surround: s71, game: game,
                                          audio: audio, pid: self.channel.connectedPID,
                                          revision: revision, presetID: presetID) else {
                    self.poll()
                    return
                }
                fileLog("\(self.statusMessage) LED=\(led) MIC=\(mic) 7.1=\(s71)")
                self.poll()
            }
        } catch {
            Task { @MainActor in
                guard !self.deviceTransitioning, self.settings.revision == revision else { return }
                self.pollFailures += 1
                // 首次/偶发失败：保留已连接态，只记日志，2s 后自动重试
                guard self.pollFailures >= 3 else {
                    fileLog("轮询抖动(\(self.pollFailures)/3): \(error.localizedDescription)")
                    self.poll()
                    return
                }
                self.disconnectDevice(message: self.transitionErrorMessage ?? error.localizedDescription)
                fileLog("设备离线: \(error.localizedDescription)")
                self.channel.close()
                self.poll()
            }
        }
    }

    nonisolated static func validatedSwitchResponse(_ payload: [UInt8]) throws -> UInt8 {
        guard payload.count == 1, payload[0] <= 1 else {
            throw DeviceSettingOperation.Error.unconfirmed
        }
        return payload[0]
    }

    // Retiring the revision also rejects queued poll and setting completions.
    func disconnectDevice(message: String) {
        settingMessage = settings.pending == nil ? nil : "设备已断开，设置未确认"
        settings.invalidate()
        connected = false
        statusMessage = message
    }

    @discardableResult
    func applyDevicePoll(led: UInt8, mic: UInt8, surround: UInt8, game: Bool?,
                         audio: MageAudioRecoverySnapshot?, pid: Int, revision: UInt64, presetID: UInt16? = nil) -> Bool {
        guard !deviceTransitioning, settings.revision == revision,
              led <= 1, mic <= 1, surround <= 1, pid != 0 else { return false }
        connected = true
        audioReady = audio != nil
        pollFailures = 0
        self.pid = pid
        ledOn = audio != nil && led == 1
        micOn = audio != nil && mic == 1
        surround71 = audio != nil && surround == 1
        gameModeKnown = audio != nil && game != nil
        gameMode = gameModeKnown && game == true
        if let presetID, let edited = soundSnapshot.preset, presetID != edited {
            soundSnapshot = SoundSnapshot()
            soundBackup = nil
            soundBackupError = nil
            soundMessage = "设备预设已切换，请重新读取参数"
        }
        sampleRate = audio?.sampleRate ?? 0
        availableRates = audio?.availableRates ?? []
        if audio != nil {
            transitionErrorMessage = nil
            settingMessage = pending71Target.map {
                $0 == (surround == 1) ? "7.1 状态已确认" : "已重新连接，7.1 状态与请求不一致，请确认后再操作"
            }
            pending71Target = nil
            awaitingReconnect = false
            resumeKeyTapAfter71Transition()
        }
        statusMessage = audio != nil
            ? String(format: "已连接 PID=0x%04X", pid)
            : "HID 已连接，等待 USB 音频输入和输出就绪"
        return true
    }

    func toggleLED() {
        guard deviceControlsEnabled else { return }
        submitSetting(.indicator, target: !ledOn)
    }

    func toggleMic() {
        guard deviceControlsEnabled else { return }
        submitSetting(.microphone, target: !micOn)
    }

    func toggle71() {
        if panelPreview { surround71.toggle(); return }
        let targetState = !surround71
        let startedAt = ProcessInfo.processInfo.systemUptime
        guard let transitionID = begin71Transition(targetState: targetState) else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + restartRecoveryTimeout) { [weak self] in
            guard let self,
                  self.deviceTransitioning,
                  self.deviceTransitionID == transitionID else { return }
            self.statusMessage = "暂未确认设备恢复，正在结束当前连接尝试；随后可点击重新连接。"
            fileLog("7.1 成功判定窗口已结束，等待不可取消的 HID/CoreAudio 调用安全收尾")
        }

        perform71Transition(targetState: targetState, startedAt: startedAt, transitionID: transitionID)
    }

    func begin71Transition(targetState: Bool) -> UUID? {
        guard deviceControlsEnabled,
              transitionInterlock.begin(.deviceRestart) else { return nil }
        let transitionID = UUID()

        pending71Target = targetState
        settings.invalidate()
        settingMessage = nil
        deviceTransitioning = true
        deviceTransitionID = transitionID
        transitionErrorMessage = nil
        connected = false
        pid = 0
        pollWork?.cancel()
        suspendKeysForReconnect()
        statusMessage = targetState
            ? "正在开启 7.1，等待设备重新连接…"
            : "正在关闭 7.1，等待设备重新连接…"
        if !panelPreview { fileLog("7.1 切换开始 target=\(targetState ? 1 : 0)") }
        return transitionID
    }

    private func suspendKeysForReconnect() {
        resumeKeyTapAfterTransition = resumeKeyTapAfterTransition || helperEnabled
        helperRecoveryGeneration += 1
        keyTap.stop()
        helperRunning = false
        if helperEnabled { helperStatusMessage = "等待设备恢复后自动启用" }
    }

    func beginReconnect() -> UUID? {
        guard reconnectEnabled, transitionInterlock.begin(.deviceRestart) else { return nil }
        let id = UUID()
        settings.invalidate()
        settingMessage = nil
        deviceTransitioning = true
        deviceTransitionID = id
        transitionErrorMessage = nil
        connected = false
        pollWork?.cancel()
        suspendKeysForReconnect()
        statusMessage = "正在重新发现设备并读取状态…"
        return id
    }

    func reconnectDevice() {
        guard let id = beginReconnect() else { return }
        guard !panelPreview else {
            finish71TransitionFailure("本机预览：未连接真实设备", transitionID: id)
            return
        }
        perform71Transition(targetState: nil, startedAt: ProcessInfo.processInfo.systemUptime,
                            transitionID: id)
    }

    private func perform71Transition(targetState: Bool?, startedAt: TimeInterval, transitionID: UUID) {
        let channel = channel
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let coordinator = DeviceRestartCoordinator()
            // Drain any in-flight poll before retiring its connection.
            guard let self else { return }
            self.pollLock.lock()
            defer { self.pollLock.unlock() }
            let io = DeviceRestartIO(
                    sendRestart: { target in
                        try channel.sendRestartCommand(
                            cmd: .channel71Switch,
                            payload: [target ? 1 : 0],
                            set: true
                        )
                        fileLog("7.1 命令已写入 target=\(target ? 1 : 0)，旧通道已原子关闭")
                    },
                    open: {
                        if channel.isConnected { return true }
                        return try channel.open()
                    },
                    read: { command, timeout in
                        try Self.validatedSwitchResponse(channel.send(cmd: command, timeout: timeout))
                    },
                    connectedPID: { channel.connectedPID },
                    audioSnapshot: {
                        AudioControl.recoverySnapshot(from: AudioControl.mageDevices())
                    },
                    close: { channel.close() }
                )
            let observe: (String) -> Void = { fileLog("重连观察：\($0)") }
            let result: DeviceRestartResult
            if let targetState {
                result = coordinator.run(targetState: targetState, startedAt: startedAt,
                                         timeout: restartRecoveryTimeout, retryDelay: restartRetryDelay,
                                         io: io, observe: observe)
            } else {
                channel.close()
                result = coordinator.recover(startedAt: startedAt, timeout: restartRecoveryTimeout,
                                             retryDelay: restartRetryDelay, io: io, observe: observe)
            }
            Task { @MainActor in
                switch result {
                case .success(let snapshot, let elapsed):
                    self.finish71TransitionSuccess(
                        snapshot, elapsed: elapsed, transitionID: transitionID
                    )
                case .commandFailure(let detail):
                    self.finish71TransitionFailure(
                        "7.1 命令发送失败，未自动重试：\(detail)",
                        transitionID: transitionID
                    )
                case .recoveryFailure(let detail):
                    fileLog("连接确认暂未完成：\(detail)")
                    self.finish71TransitionFailure(
                        "暂未确认设备恢复，仍在自动查找。可点击“重新连接”重新打开设备。",
                        transitionID: transitionID
                    )
                }
            }
        }
    }

    func finish71TransitionSuccess(
        _ snapshot: DeviceRestartSnapshot,
        elapsed: TimeInterval,
        transitionID: UUID
    ) {
        guard deviceTransitioning, deviceTransitionID == transitionID else { return }
        deviceTransitioning = false
        deviceTransitionID = nil
        transitionInterlock.finish(.deviceRestart)
        transitionErrorMessage = nil
        awaitingReconnect = false
        settingMessage = pending71Target.map {
            $0 == snapshot.surround71 ? "7.1 状态已确认" : "已重新连接，7.1 状态与请求不一致，请确认后再操作"
        }
        pending71Target = nil
        connected = true
        pid = snapshot.pid
        ledOn = snapshot.ledOn
        micOn = snapshot.micOn
        surround71 = snapshot.surround71
        gameMode = false
        gameModeKnown = false
        audioReady = true
        sampleRate = snapshot.sampleRate
        availableRates = snapshot.availableRates
        statusMessage = String(format: "已连接 PID=0x%04X", snapshot.pid)
        if !panelPreview { fileLog(String(
            format: "设备重连确认 actual71=%d PID=0x%04X elapsed=%.2fs LED=%d MIC=%d",
            snapshot.surround71 ? 1 : 0,
            snapshot.pid,
            elapsed,
            snapshot.ledOn ? 1 : 0,
            snapshot.micOn ? 1 : 0
        )) }
        poll(force: true)
        resumeKeyTapAfter71Transition()
    }

    /// 7.1 切换结束后恢复按键拦截（切换前为防固件卡死而暂停）
    private func resumeKeyTapAfter71Transition() {
        guard resumeKeyTapAfterTransition, deviceStateAvailable else { return }
        resumeKeyTapAfterTransition = false
        guard helperEnabled, !panelPreview else { return }
        helperRunning = false
        startHelper(persistPreference: false)
        if helperRunning { fileLog("7.1 切换结束，按键拦截已恢复") }
    }

    func finish71TransitionFailure(_ message: String, transitionID: UUID) {
        guard deviceTransitioning, deviceTransitionID == transitionID else { return }
        deviceTransitioning = false
        deviceTransitionID = nil
        transitionInterlock.finish(.deviceRestart)
        transitionErrorMessage = message
        awaitingReconnect = true
        disconnectDevice(message: message)
        if !panelPreview { fileLog(message) }
        poll()
    }

    // MARK: - 音效模式切换（HiFi ↔ 游戏，经 EQ 预设 cmd 22）

    /// 切换音效模式。实测（2026-11-14）写 EQ 预设后设备**不重启、不掉线**，
    /// 写完直接读回验证即可；比 7.1 的 20 秒重连流程轻得多。
    /// 若固件后续版本出现切换后失联，poll() 的自动重连 + peqPre 读回会自愈状态。
    func toggleGameMode() {
        guard gameModeKnown else { return }
        setGameMode(!gameMode)
    }

    func setGameMode(_ target: Bool) {
        guard deviceControlsEnabled else { return }
        guard !gameModeKnown || target != gameMode else { return }
        soundSnapshot = SoundSnapshot()
        soundMessage = "模式参数需要重新读取"
        submitSetting(.gameMode, target: target)
    }

    // The official reboot opcode found in another protocol is unverified for MAGE.
    func rebootDevice() {
        settingMessage = "MAGE 重启命令尚未验证，请重新连接 USB"
    }

    func setRate(_ rate: Double) {
        guard deviceControlsEnabled, availableRates.contains(rate) else { return }
        if panelPreview { sampleRate = rate; return }
        let revision = settings.revision
        DispatchQueue.global(qos: .userInitiated).async {
            let output = AudioControl.outputDevice()
            let accepted = output.map { AudioControl.setSampleRate(rate, device: $0) } ?? false
            let actual = output.flatMap { AudioControl.currentSampleRate(device: $0) }
            Task { @MainActor in
                guard self.deviceStateAvailable, self.settings.revision == revision else { return }
                if let actual { self.sampleRate = actual }
                self.settingMessage = accepted
                    ? "已请求采样率切换，显示设备当前读回值；播放器也可能更改此值"
                    : "系统未接受采样率设置，请检查设备是否被播放器占用"
                self.poll(force: true)
            }
        }
    }

    func editSound(_ edit: SoundEdit) {
        guard deviceControlsEnabled else { return }
        switch edit {
        case .backup, .restore:
            guard !panelPreview else { return }
        default: break
        }
        soundBusy = true
        settings.invalidate()
        let revision = settings.revision
        pollWork?.cancel()
        soundMessage = "正在读取与确认设备参数…"
        let previous = soundSnapshot
        let preview = panelPreview
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            self.pollLock.lock()
            let result = Result<SoundSnapshot, Swift.Error> {
                if preview {
                    var value = previous.preset == nil ? SoundSnapshot.preview : previous
                    switch edit {
                    case .refresh, .backup, .restore: break
                    case .preset(let id): value.preset = id
                    case .scalar(let field, let newValue): value.scalars[field] = newValue
                    case .band(let band):
                        if let i = value.bands.firstIndex(where: { $0.index == band.index }) { value.bands[i] = band }
                    }
                    return value
                }
                return try edit.perform(previous: previous) {
                    try self.channel.sendSound(cmd: $0, payload: $1, set: $2)
                }
            }
            self.pollLock.unlock()
            Task { @MainActor in
                self.soundBusy = false
                guard self.deviceStateAvailable, self.settings.revision == revision else {
                    self.poll(force: true)
                    return
                }
                self.settings.invalidate()
                switch result {
                case .success(let value):
                    self.soundSnapshot = value
                    if let preset = SoundPreset.all.first(where: { $0.id == value.preset }) {
                        self.gameMode = preset.game
                        self.gameModeKnown = true
                    }
                    self.soundMessage = preview ? "本机预览，未发送设备命令" : "已读取设备当前参数"
                    if !preview { self.updateSoundBackup(for: value, edit: edit) }
                case .failure(let error):
                    self.soundSnapshot = SoundSnapshot()
                    self.soundBackup = nil
                    if case .restore = edit {
                        self.soundMessage = "恢复未完成。\(error.localizedDescription)。请重新读取设备当前值。"
                    } else {
                        self.soundMessage = "未确认。\(error.localizedDescription)。请重新读取。"
                    }
                }
                self.poll(force: true)
            }
        }
    }

    private func updateSoundBackup(for snapshot: SoundSnapshot, edit: SoundEdit) {
        soundBackupError = nil
        guard let id = snapshot.preset, SoundPreset.all.contains(where: { $0.id == id && $0.custom }) else {
            soundBackup = nil
            return
        }
        let store = SoundBackupStore(directory: Self.runtimeDirectoryURL.appendingPathComponent("Sound Backups"))
        do {
            if case .backup = edit {
                let backup = try SoundBackup(snapshot: snapshot)
                try store.save(backup)
                soundBackup = backup
                soundMessage = "已备份当前参数到这台 Mac"
            } else {
                soundBackup = try store.load(preset: id)
                if case .restore = edit { soundMessage = "已恢复差异并读回确认" }
            }
        } catch {
            soundBackup = nil
            soundBackupError = "无法访问此预设的本机备份。\(error.localizedDescription)"
        }
    }

    private func submitSetting(_ setting: DeviceSetting, target: Bool) {
        guard let operation = settings.begin(setting, target: target) else { return }
        pollWork?.cancel()
        settingMessage = "正在\(target ? "开启" : "关闭")\(setting.title)…"
        let startedAt = ProcessInfo.processInfo.systemUptime
        let channel = channel
        let preview = panelPreview
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result<Void, Swift.Error> {
                if preview {
                    Thread.sleep(forTimeInterval: 0.7)
                    if CommandLine.arguments.contains("--preview-failure") {
                        throw DeviceSettingOperation.Error.unconfirmed
                    }
                } else {
                    try operation.perform {
                        try channel.send(cmd: $0, payload: $1, set: $2)
                    }
                }
            }
            Task { @MainActor [weak self] in
                guard let self, self.settings.pending?.id == operation.id else { return }
                if case .success = result {
                    // Commit the canonical value before retiring the optimistic
                    // pending target so derived labels never fall back for a frame.
                    switch setting {
                    case .indicator: self.ledOn = target
                    case .microphone: self.micOn = target
                    case .gameMode:
                        self.gameMode = target
                        self.gameModeKnown = true
                    }
                }
                guard self.settings.finish(operation) else { return }
                switch result {
                case .success:
                    self.settingMessage = nil
                case .failure(let error):
                    self.settingMessage = "\(setting.title)未确认：\(error.localizedDescription)"
                }
                let elapsed = ProcessInfo.processInfo.systemUptime - startedAt
                fileLog("\(preview ? "[本机预览] " : "")\(setting.title) target=\(target) elapsed=\(String(format: "%.3f", elapsed))s result=\(result)")
                if self.settingMessage != nil {
                    self.poll(force: true)
                }
            }
        }
    }

    // MARK: 按键拦截 helper（当前用户进程）

    var helperPath: String {
        helperURL?.path ?? ""
    }

    private var helperURL: URL? {
        Bundle.main.executableURL?.deletingLastPathComponent()
            .appendingPathComponent("mage-helper")
            .standardizedFileURL
    }

    private var helperOptions: HelperLaunchOptions? {
        guard let options = try? HelperLaunchOptions(
            configURL: Self.configURL,
            pidFileURL: Self.helperPIDURL,
            statusFileURL: Self.helperStatusURL
        ) else { return nil }
        return options
    }

    private func controlledHelperPID() -> pid_t? {
        guard let executableURL = helperURL else { return nil }
        if let process = helperProcess,
           process.isRunning,
           HelperProcessInspector.matches(
               pid: process.processIdentifier,
               executableURL: executableURL
           ) {
            return process.processIdentifier
        }
        guard let text = try? String(contentsOf: Self.helperPIDURL, encoding: .utf8),
              let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              HelperProcessInspector.matches(pid: pid, executableURL: executableURL) else {
            return nil
        }
        return pid
    }

    /// 找到与本 App 同路径、正在运行、但不由当前实例管理的 mage-helper。
    /// 用于在开启拦截时安全接管已在运行的 helper，而不是另起一个去抢占设备。
    private func adoptableHelperPID() -> pid_t? {
        guard let executableURL = helperURL else { return nil }
        if let pid = controlledHelperPID() { return pid }
        guard let text = try? String(contentsOf: Self.helperPIDURL, encoding: .utf8),
              let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              HelperProcessInspector.matches(pid: pid, executableURL: executableURL)
        else { return nil }
        return pid
    }

    private func refreshHelperState() {
        // 免拦截 v2：运行状态由 App 内 keyTap 决定；旧 helper 进程不再代表拦截状态
        if case .running = keyTap.state { helperRunning = true } else { helperRunning = false }
        refreshHelperStatus()
        if helperEnabled && !helperRunning && !helperTransitioning && helperStatusMessage == nil {
            helperStatusMessage = "按键拦截未运行，请重试"
        }
    }

    private var lastHelperStatusRecord: HelperStatusRecord? {
        guard let data = try? Data(contentsOf: Self.helperStatusURL),
              let record = try? JSONDecoder().decode(HelperStatusRecord.self, from: data)
        else { return nil }
        return record
    }

    private func refreshHelperStatus() {
        guard let data = try? Data(contentsOf: Self.helperStatusURL),
              let record = try? JSONDecoder().decode(HelperStatusRecord.self, from: data),
              lastHelperStatusDate == nil || record.timestamp > lastHelperStatusDate! else { return }
        lastHelperStatusDate = record.timestamp
        if record.kind == .actionError {
            bindingStatusMessage = record.message
        }
    }

    private func setHelperEnabled(_ on: Bool) -> Bool {
        var cfg = loadConfig()
        cfg.helperEnabled = on
        guard saveConfig(cfg) else { return false }
        helperEnabled = on
        return true
    }

    private func restoreHelperIfNeeded() {
        guard !deviceTransitioning, !awaitingReconnect else { return }
        refreshHelperState()
        if !helperRunning, let message = unmanagedHelperMessage() {
            helperStatusMessage = message
            return
        }
        guard helperEnabled && !helperRunning else { return }
        // 开关偏好仍开着但 helper 已不在：轮询兜底会自动拉起。
        if helperStatusMessage == nil {
            helperStatusMessage = "按键拦截未运行，正在自动恢复…"
        }
        guard beginHelperTransition() else { return }
        startHelper(persistPreference: false)
    }

    private func scheduleHelperRecoveryRetry() {
        let generation = helperRecoveryGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            guard let self else { return }
            // 仅当这是一次仍未成功的恢复尝试时继续重试，避免与手动开关竞争。
            guard self.helperRecoveryGeneration == generation,
                  self.helperEnabled,
                  HelperKeepAlivePolicy.shouldRetryRecovery(
                      enabled: self.helperEnabled,
                      running: self.helperRunning,
                      transitioning: self.helperTransitioning,
                      status: self.lastHelperStatusRecord
                  ) else { return }
            self.restoreHelperIfNeeded()
        }
    }

    func toggleHelper() {
        if panelPreview { helperRunning.toggle(); return }
        guard helperControlEnabled else { return }
        refreshHelperState()
        guard beginHelperTransition() else { return }
        if helperRunning {
            stopHelper(persistPreference: true)
        } else {
            startHelper(persistPreference: true)
        }
    }

    private func beginHelperTransition() -> Bool {
        guard !deviceTransitioning, !helperTransitioning, !soundBusy,
              transitionInterlock.begin(.helperLifecycle) else { return false }
        helperTransitioning = true
        return true
    }

    private func finishHelperTransition() {
        helperTransitioning = false
        transitionInterlock.finish(.helperLifecycle)
    }

    private func startHelper(persistPreference: Bool) {
        defer { finishHelperTransition() }
        // 免拦截 v2：按键识别 + 系统事件抑制全部在 App 内完成，不再启动 mage-helper。
        // 先清理可能在跑的旧 helper（seize 会独占设备，与共享监听冲突）。
        stopLegacyHelpers()
        helperPermissionPane = nil
        keyTap.updateConfig(loadConfig())
        keyTap.onLog = { fileLog("[按键] " + $0) }
        keyTap.onActionError = { [weak self] message in
            Task { @MainActor in
                self?.helperStatusMessage = message
                fileLog("[按键] " + message)
            }
        }
        guard keyTap.start() else {
            helperRunning = false
            guard case .failed(let failure) = keyTap.state else {
                helperStatusMessage = "按键拦截启动失败"
                return
            }
            let permissions = KeyAccessPermissions(
                accessibility: AXIsProcessTrusted(),
                listenEvents: CGPreflightListenEventAccess(),
                postEvents: CGPreflightPostEventAccess()
            )
            let diagnosis = permissions.diagnose(failure)
            helperStatusMessage = diagnosis.message
            helperPermissionPane = diagnosis.settingsPane
            fileLog(
                "按键拦截启动失败: \(failure), accessibility=\(permissions.accessibility), "
                    + "listenEvents=\(permissions.listenEvents), postEvents=\(permissions.postEvents), "
                    + "bundle=\(Bundle.main.bundleURL.path)"
            )
            return
        }
        if persistPreference && !setHelperEnabled(true) {
            helperStatusMessage = bindingStatusMessage ?? "配置未保存，按键拦截状态未更新"
        } else {
            helperStatusMessage = nil
        }
        helperRunning = true
        fileLog("按键拦截已启动（免拦截 v2，App 内）")
    }

    func openHelperPermissionSettings(_ pane: KeyAccessPermissions.SettingsPane) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 停掉旧版 seize helper（若还在跑），避免独占设备
    private func stopLegacyHelpers() {
        guard let executableURL = helperURL else { return }
        guard let pids = try? HelperProcessInspector.identities(named: "mage-helper") else { return }
        for identity in pids where HelperProcessInspector.matches(pid: identity.pid, executableURL: executableURL) {
            kill(identity.pid, SIGTERM)
            fileLog("已停止旧版 helper PID=\(identity.pid)")
        }
    }

    private func startHelperLegacy(persistPreference: Bool) {
        guard let executableURL = helperURL, let options = helperOptions else {
            helperStatusMessage = "按键拦截启动失败：无法解析 helper 路径"
            finishHelperTransition()
            return
        }
        // 已有同路径 helper 在跑（可能是本 App 之前拉起、或上次会话遗留）：
        // 直接接管，不再另起一个去抢占设备，避免 seize 失败导致的反复离线。
        if adoptableHelperPID() != nil {
            if persistPreference && !setHelperEnabled(true) {
                helperStatusMessage = bindingStatusMessage ?? "配置未保存，按键拦截状态未更新"
            } else {
                helperStatusMessage = nil
            }
            helperRunning = true
            finishHelperTransition()
            return
        }
        guard FileManager.default.fileExists(atPath: executableURL.path),
              FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            helperStatusMessage = "按键拦截启动失败：缺少可执行文件 Contents/MacOS/mage-helper"
            finishHelperTransition()
            return
        }

        if let message = unmanagedHelperMessage() {
            helperStatusMessage = message
            finishHelperTransition()
            return
        }

        helperStatusMessage = "正在启动按键拦截…"
        bindingStatusMessage = nil
        do {
            try FileManager.default.createDirectory(
                at: Self.runtimeDirectoryURL,
                withIntermediateDirectories: true
            )
            try FileManager.default.createDirectory(
                at: Self.helperLogURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if !FileManager.default.fileExists(atPath: Self.helperLogURL.path) {
                FileManager.default.createFile(atPath: Self.helperLogURL.path, contents: nil)
            }
            let logHandle = try FileHandle(forWritingTo: Self.helperLogURL)
            try logHandle.seekToEnd()

            let process = Process()
            process.executableURL = executableURL
            process.arguments = options.processArguments
            process.standardOutput = logHandle
            process.standardError = logHandle
            process.terminationHandler = { [weak self, weak process] terminated in
                guard let process else { return }
                Task { @MainActor in
                    guard let self, self.helperProcess === process else { return }
                    let requested = self.helperStopRequested
                    self.helperProcess = nil
                    try? self.helperLogHandle?.close()
                    self.helperLogHandle = nil
                    self.helperRunning = false
                    self.refreshHelperStatus()
                    // stopHelper owns requested transitions until PID/path verification confirms exit.
                    if !requested {
                        self.finishHelperTransition()
                        self.helperStopRequested = false
                        self.helperStatusMessage = "按键拦截异常退出（状态 \(terminated.terminationStatus)）"
                    }
                }
            }
            helperProcess = process
            helperLogHandle = logHandle
            helperStopRequested = false
            try process.run()
        helperRecoveryGeneration += 1

            Task { @MainActor [weak self, weak process] in
                try? await Task.sleep(for: .milliseconds(350))
                guard let self, let process, self.helperProcess === process else { return }
                guard process.isRunning,
                      HelperProcessInspector.matches(
                          pid: process.processIdentifier,
                          executableURL: executableURL
                      ) else {
                    self.refreshHelperStatus()
                    if self.helperStatusMessage?.hasPrefix("按键拦截异常退出") != true {
                        self.helperStatusMessage = "按键拦截启动失败：进程未保持运行"
                    }
                    self.finishHelperTransition()
                    // 开关偏好仍是开时，短暂延迟后自动重试，避免一次失败就永久失联。
                    if self.helperEnabled {
                        self.scheduleHelperRecoveryRetry()
                    }
                    return
                }
                if persistPreference && !self.setHelperEnabled(true) {
                    self.helperStatusMessage = self.bindingStatusMessage ?? "配置未保存，按键拦截已停止"
                    self.stopHelper(persistPreference: false)
                    return
                }
                self.helperRunning = true
                self.finishHelperTransition()
                self.helperStatusMessage = nil
                fileLog("按键拦截已启动 PID=\(process.processIdentifier)，用户 UID=\(getuid())")
            }
        } catch {
            helperProcess = nil
            try? helperLogHandle?.close()
            helperLogHandle = nil
            finishHelperTransition()
            helperStatusMessage = "按键拦截启动失败：\(error.localizedDescription)"
        }
    }

    private func unmanagedHelperMessage() -> String? {
        let controlledPID = controlledHelperPID()
        let conflicts: [HelperProcessIdentity]
        do {
            conflicts = try HelperProcessInspector.identities(named: "mage-helper")
                .filter { $0.pid != controlledPID }
        } catch {
            return "无法完整检查现有 helper 进程，已取消启动：\(error.localizedDescription)"
        }
        if let conflict = conflicts.first(where: { $0.uid == 0 }) {
            return "检测到旧版管理员 helper（PID \(conflict.pid)）；请运行 sudo kill \(conflict.pid) 后重试"
        }
        if let conflict = conflicts.first {
            return "检测到未受控 helper（PID \(conflict.pid)）；请先退出旧版应用后重试"
        }
        return nil
    }

    private func stopHelper(persistPreference: Bool) {
        // 免拦截 v2：停 App 内事件监听，同时清理旧 helper
        keyTap.stop()
        stopLegacyHelpers()
        helperRunning = false
        helperPermissionPane = nil
        if persistPreference {
            applyStopPreference()
        } else {
            helperStatusMessage = nil
        }
        finishHelperTransition()
        fileLog("按键拦截已停止（免拦截 v2）")
    }

    func stopHelperForAppTermination() {
        keyTap.stop()
        guard let executableURL = helperURL, let pid = controlledHelperPID(),
              HelperProcessInspector.matches(pid: pid, executableURL: executableURL) else { return }
        helperStopRequested = true
        _ = kill(pid, SIGTERM)
        for _ in 0..<20 {
            if !HelperProcessInspector.matches(pid: pid, executableURL: executableURL) { break }
            usleep(50_000)
        }
    }

    private func applyStopPreference() {
        let outcome = HelperStopPreferenceOutcome(
            persistenceSucceeded: setHelperEnabled(false)
        )
        helperEnabled = outcome.helperEnabled
        helperStatusMessage = outcome.message ?? bindingStatusMessage
    }
}

// MARK: - App

@main
struct MageControllerApp: App {
    @StateObject private var vm = ControllerVM.shared
    @NSApplicationDelegateAdaptor(StatusBarController.self) private var statusBar

    var body: some Scene {
        // 调试：--menu-preview 在新窗口中预览菜单栏面板布局
        Window("Menu Preview", id: "menu-preview") {
            MenuContent(vm: ControllerVM.shared, loginItem: statusBar.loginItem)
                .menuPanelSurface()
                .padding(8)
        }
        .defaultLaunchBehavior(CommandLine.arguments.contains("--menu-preview") ? .presented : .suppressed)
    }
}

extension Notification.Name {
    static let openKeysWindow = Notification.Name("OpenKeysWindow")
    static let openUpdateWindow = Notification.Name("OpenUpdateWindow")
}

// MARK: - 按键录制器

/// 录制器外壳：本地事件监听（App 窗口聚焦时按键，无需任何系统权限）
/// 录制期间吞掉按键事件，捕获键名与修饰键（经 @Published 抛给视图）
final class KeyRecorder: ObservableObject {
    static let shared = KeyRecorder()

    @Published var recording = false
    @Published var capturedName: String?
    @Published var capturedMods: [String] = []

    private var monitor: Any?
    private var timeout: Timer?
    private var onCapture: ((String, [String]) -> Void)?

    private static let names: [UInt16: String] = [
        0: "a", 11: "b", 8: "c", 2: "d", 14: "e", 3: "f", 5: "g", 4: "h",
        34: "i", 38: "j", 40: "k", 37: "l", 46: "m", 45: "n", 31: "o", 35: "p",
        12: "q", 15: "r", 1: "s", 17: "t", 32: "u", 9: "v", 13: "w", 7: "x",
        16: "y", 6: "z",
        18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6",
        26: "7", 28: "8", 25: "9", 29: "0",
        36: "return", 49: "space", 48: "tab", 53: "escape", 51: "backspace",
        27: "-", 24: "=", 33: "[", 30: "]", 42: "\\", 41: ";", 39: "'",
        50: "`", 43: ",", 47: ".", 44: "/", 117: "forwarddelete",
        123: "left", 124: "right", 126: "up", 125: "down",
        122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6",
        98: "f7", 100: "f8", 101: "f9", 109: "f10", 103: "f11", 111: "f12",
        105: "f13", 107: "f14", 113: "f15",
    ]

    /// 开始录制。录制期间 App 窗口必须保持焦点（点击「录制」后不要切换窗口）
    func start(timeout seconds: TimeInterval = 30, onCapture: ((String, [String]) -> Void)? = nil) {
        stop()
        self.onCapture = onCapture
        // 激活 App 并取消文本框焦点，确保按键到达窗口层被监听器捕获
        NSApplication.shared.activate(ignoringOtherApps: true)
        NSApplication.shared.keyWindow?.makeFirstResponder(nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] ev in
            self?.handle(ev)
            return nil   // 录制期间吞掉按键
        }
        recording = true
        fileLog("录制器: 开始监听 (本地, 窗口需聚焦)")
        timeout = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            self?.stop()
            fileLog("录制器: 超时未按键，已停止")
        }
    }

    func stop() {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        timeout?.invalidate(); timeout = nil
        recording = false
    }

    /// 修饰键 keyCode → (侧别名称, 对应 flag)。NSEvent.ModifierFlags 不分左右，
    /// 录制右侧 Command 等必须读 keyCode，否则回放时按左侧发导致目标应用不识别。
    private static let modsByKeyCode: [UInt16: (name: String, flag: NSEvent.ModifierFlags)] = [
        55: ("command", .command), 54: ("right_command", .command),
        58: ("option", .option), 61: ("right_option", .option),
        56: ("shift", .shift), 60: ("right_shift", .shift),
        59: ("control", .control), 62: ("right_control", .control),
        63: ("fn", .function),
    ]

    private func handle(_ ev: NSEvent) {
        // 修饰键：flagsChanged 事件（带 keyCode 可区分左右侧）
        if ev.type == .flagsChanged {
            guard let info = KeyRecorder.modsByKeyCode[ev.keyCode] else { return }
            let f = ev.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if f.contains(info.flag) {
                if !chord.contains(info.name) { chord.append(info.name); lastMods.append(info.name) }
                sawMod = true
            } else {
                chord.removeAll { $0 == info.name }
                // 松开全部修饰键 → 作为纯修饰键组合捕获（lastMods = 按下过的完整组合）
                if chord.isEmpty && sawMod {
                    finish("", lastMods)
                }
            }
            return
        }
        guard ev.type == .keyDown else { return }
        var name = KeyRecorder.names[ev.keyCode] ?? ""
        if name.isEmpty { name = (ev.charactersIgnoringModifiers ?? "").lowercased() }
        guard !name.isEmpty else { return }
        // 修饰键必须用 chord 里记录的侧别名（right_command 等）——
        // modifierFlags 不分左右，直接读会把「右⌘+,」录成通用 command，
        // 回放按左侧发出导致依赖右⌘的应用不识别。
        var mods: [String] = []
        for side in ["command", "right_command",
                     "option", "right_option",
                     "control", "right_control",
                     "shift", "right_shift",
                     "fn"] where chord.contains(side) {
            mods.append(side)
        }
        finish(name, mods)
    }

    private var sawMod = false
    private var lastMods: [String] = []
    /// 当前仍按住的修饰键（松开即移除）
    private var chord: [String] = []

    private func finish(_ name: String, _ mods: [String]) {
        stop()
        sawMod = false
        lastMods = []
        chord = []
        capturedMods = mods
        capturedName = name
        fileLog("录制: 捕获 \(name.isEmpty ? "(纯修饰键)" : name) + \(mods.joined(separator: "+"))")
        onCapture?(name, mods)
    }
}


// MARK: - 菜单栏状态项 + 弹出面板 + 主窗口（AppKit 实现，完全掌控尺寸与行为）
//
// 弃用 SwiftUI MenuBarExtra(.window)：其面板由系统托管，内容固定尺寸会塌缩成 66×20。
// 改用 NSStatusItem + NSPanel 手动管理后，面板尺寸、定位、点击外部关闭全部可控。

@MainActor
final class StatusBarController: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var panel: NSPanel?
    let loginItem = LoginItemModel()
    private var mainWC: NSWindowController?
    private var updateWC: NSWindowController?
    private var clickMonitor: Any?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard UpdateLaunchPolicy.permitsCurrentProcess() else {
            fileLog("拒绝从更新暂存、回滚副本或非预期路径启动")
            NSApp.terminate(nil)
            return
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Self.icon(connected: false)
        item.button?.action = #selector(togglePanel)
        item.button?.target = self
        statusItem = item

        ControllerVM.shared.$connected
            .receive(on: DispatchQueue.main)
            .sink { [weak self] on in self?.statusItem?.button?.image = Self.icon(connected: on) }
            .store(in: &cancellables)

        buildPanel()

        if let index = CommandLine.arguments.firstIndex(of: "--update-confirmation"),
           CommandLine.arguments.indices.contains(index + 1) {
            let marker = URL(fileURLWithPath: CommandLine.arguments[index + 1]).standardizedFileURL
            let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/"
            if marker.lastPathComponent == "launch-confirmed",
               marker.deletingLastPathComponent().lastPathComponent.hasPrefix("mage-update-"),
               marker.resolvingSymlinksInPath().path.hasPrefix(temp) {
                try? Data("launched".utf8).write(to: marker, options: .atomic)
            }
        }

        Task {
            while !Task.isCancelled {
                await AppUpdateModel.shared.check(automatic: true)
                try? await Task.sleep(for: .seconds(21_600))
            }
        }

        NotificationCenter.default.addObserver(
            self, selector: #selector(openMainWindow),
            name: .openKeysWindow, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(openUpdateWindow),
            name: .openUpdateWindow, object: nil)

        clickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.closePanelIfOutside() }
        }

        if CommandLine.arguments.contains("--open-window") { openMainWindow() }
        if CommandLine.arguments.contains("--open-panel") {
            // 状态项窗口刚创建，稍等再展开面板
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.togglePanel()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        ControllerVM.shared.stopHelperForAppTermination()
    }

    /// 菜单栏常驻 App：SwiftUI App 生命周期默认「最后一个窗口关闭即退出」，
    /// 面板收起/主窗口关闭都会把整个 App 杀掉（用户报「再点一次图标就退出」）。
    /// 显式返回 false，退出只走菜单栏「退出 MAGE Controller」。
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private static func icon(connected: Bool) -> NSImage? {
        NSImage(systemSymbolName: connected ? "gamecontroller.fill" : "gamecontroller",
                accessibilityDescription: "MAGE Controller")
    }

    // MARK: 弹出面板

    private func buildPanel() {
        let content = MenuContent(vm: ControllerVM.shared, loginItem: loginItem)
            .menuPanelSurface()
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { [weak self] height in
                self?.resizePanel(to: height)
            }
        let host = NSHostingView(rootView: content)
        host.frame = NSRect(x: 0, y: 0, width: MenuContent.width, height: 600)
        let fit = host.fittingSize
        host.frame = NSRect(origin: .zero, size: fit)
        host.wantsLayer = true
        host.layer?.cornerRadius = MenuContent.cornerRadius
        host.layer?.masksToBounds = true

        let p = NSPanel(contentRect: NSRect(origin: .zero, size: fit),
                        styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.contentView = host
        panel = p
        fileLog("菜单面板尺寸 \(fit.width)×\(fit.height)")
    }

    private func resizePanel(to height: CGFloat) {
        guard let panel, height > 0, abs(panel.frame.height - height) >= 1 else { return }
        var frame = panel.frame
        frame.origin.y = frame.maxY - height
        frame.size.height = height
        panel.setFrame(frame, display: panel.isVisible)
    }

    @objc private func togglePanel() {
        guard let panel, let button = statusItem?.button, let buttonWindow = button.window else {
            fileLog("togglePanel 提前返回: panel=\(panel != nil) button=\(statusItem?.button != nil) window=\(statusItem?.button?.window != nil)")
            return
        }
        if panel.isVisible { panel.orderOut(nil); return }
        if !ControllerVM.shared.panelPreview { loginItem.refresh() }
        let buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let size = panel.frame.size
        let centeredX = buttonRect.midX - size.width / 2
        let screen = buttonWindow.screen?.visibleFrame
        let x = screen.map { min(max(centeredX, $0.minX + 6), $0.maxX - size.width - 6) } ?? centeredX
        panel.setFrameOrigin(NSPoint(x: x, y: buttonRect.minY - size.height - 6))
        panel.makeKeyAndOrderFront(nil)
        fileLog("面板已展开 \(size.width)×\(size.height) @ \(panel.frame.origin)")
    }

    private func closePanelIfOutside() {
        guard let panel, panel.isVisible else { return }
        let loc = NSEvent.mouseLocation
        if panel.frame.insetBy(dx: -6, dy: -6).contains(loc) { return }
        if let button = statusItem?.button, let bw = button.window {
            let r = bw.convertToScreen(button.convert(button.bounds, to: nil))
            if r.insetBy(dx: 6, dy: 6).contains(loc) { return }
        }
        panel.orderOut(nil)
    }

    @objc private func openUpdateWindow() {
        panel?.orderOut(nil)
        if updateWC == nil {
            let content = StandaloneUpdateView {
                [weak self] in self?.updateWC?.close()
            }
            let host = NSHostingController(rootView: content.environmentObject(ControllerVM.shared))
            let window = NSWindow(contentViewController: host)
            window.title = "软件更新"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.animationBehavior = .none
            window.isReleasedWhenClosed = false
            window.preventsApplicationTerminationWhenModal = false
            window.center()
            updateWC = NSWindowController(window: window)
        }
        updateWC?.showWindow(nil)
        updateWC?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Task { await AppUpdateModel.shared.check() }
    }

    // MARK: 主窗口

    @objc private func openMainWindow() {
        // 面板是浮动面板，不随主窗口层级；打开主界面前必须确定性收起，
        // 否则面板会一直压在主界面上方（用户报「选完不消失/时有关时无关」）
        panel?.orderOut(nil)
        if mainWC == nil {
            let preferred = MainWindowView.preferredSize
            let available = NSScreen.main?.visibleFrame.size ?? preferred
            let windowSize = NSSize(width: min(preferred.width, available.width), height: min(preferred.height, available.height))
            let host = NSHostingView(rootView: MainWindowView().environmentObject(ControllerVM.shared))
            host.sizingOptions = []
            host.safeAreaRegions = []
            host.frame = NSRect(origin: .zero, size: windowSize)

            let win = NSWindow(
                contentRect: NSRect(origin: .zero, size: windowSize),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            win.contentView = host
            win.title = "MAGE Controller"
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.animationBehavior = .none
            win.isOpaque = false
            win.backgroundColor = .clear
            win.isMovableByWindowBackground = true
            win.minSize = MainWindowView.minimumSize
            win.setFrame(NSRect(origin: win.frame.origin, size: windowSize), display: false)
            win.center()

            mainWC = NSWindowController(window: win)
        }
        mainWC?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
