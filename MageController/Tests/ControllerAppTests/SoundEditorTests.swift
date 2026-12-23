// [INPUT]: Preview ControllerVM and asynchronous parameter operations.
// [OUTPUT]: Editor interlocks and stale-completion regression tests.
// [POS]: Tests the UI coordinator without hardware or user configuration.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import XCTest
import MageKit
@testable import MageControllerApp

@MainActor
final class SoundEditorTests: XCTestCase {
    func testLoadingBlocksReconnectSwitchesAndHelperUntilFinished() async throws {
        let vm = ControllerVM(panelPreview: true)
        vm.editSound(.refresh)
        XCTAssertTrue(vm.soundBusy)
        XCTAssertFalse(vm.deviceControlsEnabled)
        XCTAssertFalse(vm.reconnectEnabled)
        XCTAssertFalse(vm.helperControlEnabled)
        XCTAssertNil(vm.begin71Transition(targetState: true))
        while vm.soundBusy { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(vm.soundSnapshot.bands.count, 10)
        XCTAssertTrue(vm.deviceControlsEnabled)
        XCTAssertTrue(vm.soundMessage.contains("本机预览"))
    }
    func testDisconnectRejectsQueuedParameterCompletion() async throws {
        let vm = ControllerVM(panelPreview: true)
        vm.editSound(.refresh)
        vm.disconnectDevice(message: "已断开")
        while vm.soundBusy { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(vm.soundSnapshot.preset)
        XCTAssertTrue(vm.soundSnapshot.scalars.isEmpty)
        XCTAssertFalse(vm.connected)
    }

    func testPollingRejectsOldBandsAfterSwitchWithinTheSamePresetCategory() async throws {
        let vm = ControllerVM(panelPreview: true)
        vm.editSound(.refresh)
        while vm.soundBusy { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(vm.soundSnapshot.preset, 160)
        let audio = MageAudioRecoverySnapshot(sampleRate: 48000, availableRates: [48000])
        XCTAssertTrue(vm.applyDevicePoll(led: 1, mic: 1, surround: 0, game: false, audio: audio,
                                         pid: 0x4022, revision: vm.settings.revision, presetID: 161))
        XCTAssertTrue(vm.soundSnapshot.bands.isEmpty)
        XCTAssertNil(vm.soundSnapshot.preset)
    }

    func testBackupsSurviveNewStoreInstancesAndKeepSeparateSlots() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SoundBackupStore(directory: directory)
        XCTAssertNil(try store.load(preset: 160))
        let music = try SoundBackup(snapshot: .preview)
        var snapshot = SoundSnapshot.preview
        snapshot.preset = 416
        snapshot.scalars[.microphone] = 42
        let game = try SoundBackup(snapshot: snapshot)
        try store.save(music)
        try store.save(game)
        let reopened = SoundBackupStore(directory: directory)
        XCTAssertEqual(try reopened.load(preset: 160), music)
        XCTAssertEqual(try reopened.load(preset: 416), game)
    }
}
