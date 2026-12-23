// [INPUT]: Simulated enumeration, HID queries, and monotonic time.
// [OUTPUT]: Reconnect regression tests proving that retry cannot resend SET.
// [POS]: Exercises the recovery-only path separately from mode switching.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import XCTest
@testable import MageKit

final class ReconnectTests: XCTestCase {
    func testReconnectAfterLongAbsenceDoesNotSendModeCommand() {
        for state: UInt8 in [0, 1] {
            var clock: TimeInterval = 62
            var commands: [MageProtocol.Cmd] = []
            let result = DeviceRestartCoordinator(now: { clock }, sleep: { clock += $0 }).recover(
                startedAt: clock, timeout: 20, retryDelay: 0.35,
                io: DeviceRestartIO(
                    sendRestart: { _ in XCTFail("Reconnect must never send SET") },
                    open: { clock >= 64 },
                    read: { cmd, _ in commands.append(cmd); return cmd == .channel71Switch ? state : 1 },
                    connectedPID: { state == 1 ? 0x4026 : 0x4022 },
                    audioSnapshot: { MageAudioRecoverySnapshot(sampleRate: 48_000, availableRates: [48_000]) },
                    close: {}
                ))
            guard case .success(let snapshot, _) = result else { return XCTFail("Expected recovery: \(result)") }
            XCTAssertEqual(snapshot.surround71, state == 1)
            XCTAssertEqual(commands, [.channel71Switch, .ledLight, .micSwitch])
        }
    }

    func testReconnectWithoutAudioRemainsUnconfirmedAndCloses() {
        var clock: TimeInterval = 0
        var closes = 0
        let result = DeviceRestartCoordinator(now: { clock }, sleep: { clock += $0 }).recover(
            startedAt: 0, timeout: 2, retryDelay: 0.35,
            io: DeviceRestartIO(
                sendRestart: { _ in XCTFail("Reconnect must never send SET") },
                open: { true }, read: { _, _ in 1 }, connectedPID: { 0x4026 },
                audioSnapshot: { nil }, close: { closes += 1 }
            ))
        guard case .recoveryFailure = result else { return XCTFail("HID alone cannot confirm recovery") }
        XCTAssertEqual(closes, 1)
    }
}
