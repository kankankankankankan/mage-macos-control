// [INPUT]: ControllerVM preview initializer and injected HID/audio poll snapshots.
// [OUTPUT]: Regression coverage for disconnect, recovery, and stale UI publications.
// [POS]: Tests the app coordinator without opening HID or loading user configuration.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import XCTest
import MageKit
@testable import MageControllerApp

@MainActor
final class ControllerStateTests: XCTestCase {
    private let audio = MageAudioRecoverySnapshot(sampleRate: 48_000, availableRates: [48_000])

    private func connect(_ vm: ControllerVM, game: Bool? = true) {
        XCTAssertTrue(vm.applyDevicePoll(led: 1, mic: 1, surround: 1, game: game,
                                        audio: audio, pid: 0x4026, revision: vm.settings.revision))
    }

    func testUnverifiedRebootDoesNotPublishRestartOrClearDeviceState() async {
        let vm = ControllerVM(panelPreview: true)
        connect(vm)
        let status = vm.statusMessage
        let revision = vm.settings.revision
        vm.rebootDevice()
        XCTAssertEqual(vm.settingMessage, "MAGE 重启命令尚未验证，请重新连接 USB")
        XCTAssertEqual(vm.statusMessage, status)
        XCTAssertEqual(vm.settings.revision, revision)
        XCTAssertTrue(vm.deviceControlsEnabled)
        XCTAssertEqual(vm.pid, 0x4026)
        XCTAssertFalse(vm.deviceTransitioning)
        XCTAssertNil(vm.settings.pending)
    }

    func testDisconnectClearsEveryDeviceValue() async {
        let vm = ControllerVM(panelPreview: true)
        connect(vm)
        vm.disconnectDevice(message: "设备失联")
        XCTAssertFalse(vm.connected)
        XCTAssertFalse(vm.audioReady)
        XCTAssertFalse(vm.deviceStateAvailable)
        XCTAssertFalse(vm.deviceControlsEnabled)
        XCTAssertEqual(vm.pid, 0)
        XCTAssertFalse(vm.ledOn)
        XCTAssertFalse(vm.micOn)
        XCTAssertFalse(vm.surround71)
        XCTAssertFalse(vm.gameMode)
        XCTAssertFalse(vm.gameModeKnown)
        XCTAssertEqual(vm.sampleRate, 0)
        XCTAssertTrue(vm.availableRates.isEmpty)
    }

    func testOldPollCannotRestoreDisconnectedDevice() async {
        let vm = ControllerVM(panelPreview: true)
        let oldRevision = vm.settings.revision
        vm.disconnectDevice(message: "设备失联")
        XCTAssertFalse(vm.applyDevicePoll(led: 1, mic: 1, surround: 1, game: true,
                                         audio: audio, pid: 0x4026, revision: oldRevision))
        XCTAssertFalse(vm.connected)
        XCTAssertEqual(vm.statusMessage, "设备失联")
    }

    func testHIDWithoutAudioDoesNotPublishOldLampsOrEnableControls() async {
        let vm = ControllerVM(panelPreview: true)
        connect(vm)
        XCTAssertTrue(vm.applyDevicePoll(led: 1, mic: 1, surround: 1, game: true,
                                        audio: nil, pid: 0x4026, revision: vm.settings.revision))
        XCTAssertTrue(vm.connected)
        XCTAssertTrue(vm.connectionNeedsAttention)
        XCTAssertFalse(vm.deviceStateAvailable)
        XCTAssertFalse(vm.deviceControlsEnabled)
        XCTAssertFalse(vm.displayedLED)
        XCTAssertFalse(vm.displayedMic)
        XCTAssertFalse(vm.displayedGameMode)
        XCTAssertFalse(vm.surround71)
        XCTAssertEqual(vm.sampleRate, 0)
        XCTAssertTrue(vm.availableRates.isEmpty)
        connect(vm)
        XCTAssertTrue(vm.deviceControlsEnabled)
        XCTAssertFalse(vm.connectionNeedsAttention)
        XCTAssertTrue(vm.displayedLED)
        XCTAssertTrue(vm.displayedMic)
        XCTAssertTrue(vm.gameMode)
        XCTAssertEqual(vm.sampleRate, 48_000)
    }

    func testMissingModeReadbackDoesNotPretendHiFiOrKeepOldGameMode() async {
        let vm = ControllerVM(panelPreview: true)
        connect(vm)
        connect(vm, game: nil)
        XCTAssertFalse(vm.gameModeKnown)
        XCTAssertFalse(vm.modeStateAvailable)
        XCTAssertFalse(vm.gameMode)
        XCTAssertEqual(vm.modeTitle, "模式未确认")
        vm.toggleGameMode()
        XCTAssertNil(vm.settings.pending)
        connect(vm, game: false)
        XCTAssertTrue(vm.modeStateAvailable)
        XCTAssertEqual(vm.modeTitle, "HiFi 模式")
    }

    func testSwitchReadbackRejectsEmptyInvalidAndExtraBytes() async throws {
        XCTAssertEqual(try ControllerVM.validatedSwitchResponse([0]), 0)
        XCTAssertEqual(try ControllerVM.validatedSwitchResponse([1]), 1)
        for payload: [UInt8] in [[], [2], [255], [1, 0]] {
            XCTAssertThrowsError(try ControllerVM.validatedSwitchResponse(payload))
        }
    }

    func testLatePushCannotRelightDisconnectedDevice() async {
        let vm = ControllerVM(panelPreview: true)
        vm.disconnectDevice(message: "设备失联")
        vm.handlePush(cmd: MageProtocol.Cmd.ledLight.rawValue, payload: [1])
        vm.handlePush(cmd: MageProtocol.Cmd.micSwitch.rawValue, payload: [1])
        XCTAssertFalse(vm.ledOn)
        XCTAssertFalse(vm.micOn)
        XCTAssertFalse(vm.deviceStateAvailable)
        connect(vm)
        vm.handlePush(cmd: MageProtocol.Cmd.ledLight.rawValue, payload: [])
        vm.handlePush(cmd: MageProtocol.Cmd.micSwitch.rawValue, payload: [2])
        XCTAssertTrue(vm.ledOn)
        XCTAssertTrue(vm.micOn)
    }

    func testSelectingActiveModeDoesNotToggleItOff() async {
        let vm = ControllerVM(panelPreview: true)
        connect(vm, game: true)
        vm.setGameMode(true)
        XCTAssertNil(vm.settings.pending)
        connect(vm, game: false)
        vm.setGameMode(false)
        XCTAssertNil(vm.settings.pending)
    }

    func test71FailureKeepsWarningUntilBothHIDAndAudioRecover() async throws {
        let vm = ControllerVM(panelPreview: true)
        connect(vm)
        let id = try XCTUnwrap(vm.begin71Transition(targetState: false))
        XCTAssertFalse(vm.deviceControlsEnabled)
        XCTAssertNil(vm.begin71Transition(targetState: false))
        vm.finish71TransitionFailure("7.1 未恢复", transitionID: id)
        XCTAssertFalse(vm.deviceTransitioning)
        XCTAssertFalse(vm.connected)
        XCTAssertFalse(vm.ledOn)
        XCTAssertTrue(vm.connectionNeedsAttention)
        XCTAssertTrue(vm.applyDevicePoll(led: 1, mic: 1, surround: 0, game: false,
                                        audio: nil, pid: 0x4022, revision: vm.settings.revision))
        vm.disconnectDevice(message: "仍未恢复")
        XCTAssertTrue(vm.connectionNeedsAttention)
        connect(vm, game: false)
        XCTAssertFalse(vm.connectionNeedsAttention)
        XCTAssertTrue(vm.deviceControlsEnabled)
        XCTAssertTrue(vm.settingMessage?.contains("不一致") == true)
    }

    func test71SuccessRejectsOldPollAndLeavesModeUnknownUntilReadback() async throws {
        let vm = ControllerVM(panelPreview: true)
        connect(vm)
        let oldRevision = vm.settings.revision
        let id = try XCTUnwrap(vm.begin71Transition(targetState: false))
        let snapshot = DeviceRestartSnapshot(pid: 0x4022, ledOn: false, micOn: false,
                                             surround71: false, sampleRate: 48_000,
                                             availableRates: [48_000])
        vm.finish71TransitionSuccess(snapshot, elapsed: 2, transitionID: id)
        XCTAssertTrue(vm.deviceStateAvailable)
        XCTAssertFalse(vm.gameModeKnown)
        XCTAssertEqual(vm.modeTitle, "模式未确认")
        XCTAssertFalse(vm.applyDevicePoll(led: 1, mic: 1, surround: 1, game: true,
                                         audio: audio, pid: 0x4026, revision: oldRevision))
        XCTAssertEqual(vm.pid, 0x4022)
        XCTAssertFalse(vm.surround71)
        XCTAssertFalse(vm.ledOn)
        vm.finish71TransitionFailure("迟到的旧失败", transitionID: id)
        XCTAssertTrue(vm.deviceStateAvailable)
    }

    func testSettingCompletionAfterDisconnectCannotOverrideRecovery() async throws {
        let vm = ControllerVM(panelPreview: true)
        connect(vm)
        vm.toggleLED()
        XCTAssertNotNil(vm.settings.pending)
        vm.disconnectDevice(message: "设备失联")
        XCTAssertNil(vm.settings.pending)
        XCTAssertEqual(vm.settingMessage, "设备已断开，设置未确认")
        connect(vm)
        XCTAssertNil(vm.settingMessage)
        try await Task.sleep(for: .milliseconds(850))
        XCTAssertTrue(vm.ledOn)
        XCTAssertTrue(vm.deviceControlsEnabled)
        XCTAssertNil(vm.settingMessage)
    }

    func testTransientSettingLockDoesNotDisableVisualControls() async throws {
        let vm = ControllerVM(panelPreview: true)
        connect(vm)
        vm.toggleLED()
        XCTAssertNotNil(vm.settings.pending)
        XCTAssertFalse(vm.deviceControlsEnabled)
        // UI appearance is driven by deviceControlsReady so one pending switch
        // cannot turn the whole parameter page grey and back again.
        XCTAssertTrue(vm.deviceControlsReady)
        let deadline = Date().addingTimeInterval(2)
        while vm.settings.pending != nil && Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNil(vm.settings.pending)
        XCTAssertTrue(vm.deviceControlsReady)
        XCTAssertTrue(vm.deviceControlsEnabled)
    }

    func testHelperLifecycleDoesNotGreyDeviceControls() async {
        let vm = ControllerVM(panelPreview: true)
        connect(vm)
        vm.helperTransitioning = true
        XCTAssertTrue(vm.deviceControlsReady)
        XCTAssertFalse(vm.deviceControlsEnabled)
        vm.helperTransitioning = false
        XCTAssertTrue(vm.deviceControlsReady)
        XCTAssertTrue(vm.deviceControlsEnabled)
    }

    func testTimeoutKeepsKeysSuspendedAndAllowsReconnectWithoutAnotherSwitch() async throws {
        let vm = ControllerVM(panelPreview: true)
        vm.helperEnabled = true
        let id = try XCTUnwrap(vm.begin71Transition(targetState: true))
        vm.finish71TransitionFailure("等待重新连接", transitionID: id)
        XCTAssertTrue(vm.awaitingReconnect)
        XCTAssertFalse(vm.helperRunning)
        XCTAssertFalse(vm.helperControlEnabled)
        XCTAssertTrue(vm.reconnectEnabled)
        let oldRevision = vm.settings.revision
        let retry = try XCTUnwrap(vm.beginReconnect())
        XCTAssertNil(vm.beginReconnect())
        XCTAssertFalse(vm.applyDevicePoll(led: 1, mic: 1, surround: 1, game: true,
                                         audio: audio, pid: 0x4026, revision: oldRevision))
        vm.finish71TransitionFailure("仍在查找", transitionID: retry)
        XCTAssertTrue(vm.applyDevicePoll(led: 1, mic: 1, surround: 1, game: false,
                                        audio: nil, pid: 0x4026, revision: vm.settings.revision))
        XCTAssertTrue(vm.awaitingReconnect)
        XCTAssertFalse(vm.helperControlEnabled)
        connect(vm)
        XCTAssertFalse(vm.awaitingReconnect)
        XCTAssertTrue(vm.helperControlEnabled)
        XCTAssertEqual(vm.settingMessage, "7.1 状态已确认")
    }

    func testReconnectReportsActualStateWhenTargetDidNotApply() async throws {
        let vm = ControllerVM(panelPreview: true)
        let id = try XCTUnwrap(vm.begin71Transition(targetState: true))
        vm.finish71TransitionFailure("等待重新连接", transitionID: id)
        let retry = try XCTUnwrap(vm.beginReconnect())
        vm.finish71TransitionSuccess(
            DeviceRestartSnapshot(pid: 0x4022, ledOn: true, micOn: true,
                                  surround71: false, sampleRate: 48_000, availableRates: [48_000]),
            elapsed: 1, transitionID: retry)
        XCTAssertFalse(vm.surround71)
        XCTAssertTrue(vm.deviceControlsEnabled)
        XCTAssertTrue(vm.settingMessage?.contains("不一致") == true)
        XCTAssertFalse(vm.awaitingReconnect)
    }

}
