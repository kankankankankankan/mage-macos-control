// DeviceSettingState 与注入的协议响应。
// 开关并发、旧轮询与响应失配回归。
// 验证点击后的请求语义，不打开设备。
import XCTest
@testable import MageKit

final class DeviceSettingTests: XCTestCase {
    func testPendingTargetAppearsImmediatelyAndRejectsDuplicateClicks() throws {
        var state = DeviceSettingState()
        let revision = state.revision
        let request = try XCTUnwrap(state.begin(.indicator, target: false))
        XCTAssertEqual(state.target(for: .indicator), false)
        XCTAssertNotEqual(state.revision, revision)
        XCTAssertNil(state.begin(.indicator, target: true))
        XCTAssertNil(state.begin(.microphone, target: true))
        XCTAssertTrue(state.finish(request))
        XCTAssertNil(state.target(for: .indicator))
    }

    func testOldPollCannotOverrideCompletedSetting() throws {
        var state = DeviceSettingState()
        let oldPollRevision = state.revision
        let request = try XCTUnwrap(state.begin(.indicator, target: false))
        let pendingRevision = state.revision
        state.finish(request)
        XCTAssertNotEqual(state.revision, oldPollRevision)
        XCTAssertNotEqual(state.revision, pendingRevision)
    }

    func testOldCompletionCannotClearNewRequestAfterDisconnect() throws {
        var state = DeviceSettingState()
        let old = try XCTUnwrap(state.begin(.indicator, target: false))
        state.invalidate()
        let current = try XCTUnwrap(state.begin(.indicator, target: true))
        XCTAssertFalse(state.finish(old))
        XCTAssertEqual(state.pending, current)
    }

    func testIndicatorRequiresMatchingResponse() throws {
        var state = DeviceSettingState()
        let request = try XCTUnwrap(state.begin(.indicator, target: false))
        try request.perform { command, payload, set in
            XCTAssertEqual(command, .ledLight)
            XCTAssertEqual(payload, [0])
            XCTAssertTrue(set)
            return [0]
        }
        let invalidReplies: [[UInt8]] = [[], [1], [0, 1]]
        for invalid in invalidReplies {
            XCTAssertThrowsError(try request.perform { _, _, _ in invalid })
        }
    }

    func testGameModeConfirmsReadbackAndPropagatesFailures() throws {
        var state = DeviceSettingState()
        let request = try XCTUnwrap(state.begin(.gameMode, target: true))
        var writes = 0
        var reads = 0
        try request.perform { command, payload, set in
            XCTAssertEqual(command, .peqPre)
            if set {
                writes += 1
                XCTAssertEqual(payload, MageProtocol.peqPresetBytes(MageProtocol.peqPresetGame))
                return []
            }
            reads += 1
            XCTAssertEqual(payload, [])
            return MageProtocol.peqPresetBytes(MageProtocol.peqPresetGame)
        }
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(reads, 1)
        XCTAssertThrowsError(try request.perform { _, _, _ in throw VendorChannel.Error.timeout })
    }
}
