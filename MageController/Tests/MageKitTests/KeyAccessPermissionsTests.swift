// [INPUT]: Independent permission states, including stale or partial preflight results
// [OUTPUT]: Regression coverage for previously granted access and honest failure messages
// [POS]: Permission policy tests; they never query or modify real TCC permissions.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import XCTest
@testable import MageKit

final class KeyAccessPermissionsTests: XCTestCase {
    func testAccessibilityGrantDoesNotRequireIndependentListenGrant() {
        let state = KeyAccessPermissions(accessibility: true, listenEvents: false, postEvents: true)
        XCTAssertTrue(state.reportsEventControlAccess)
        XCTAssertTrue(KeyAccessPermissions(accessibility: true, listenEvents: false,
                                           postEvents: false).reportsEventControlAccess)
    }

    func testPostAccessIsReportedDespiteAXPreflight() {
        XCTAssertTrue(KeyAccessPermissions(accessibility: false, listenEvents: true,
                                           postEvents: true).reportsEventControlAccess)
    }

    func testListenOnlyGrantDoesNotClaimEventControlAccess() {
        let state = KeyAccessPermissions(accessibility: false, listenEvents: true, postEvents: false)
        XCTAssertFalse(state.reportsEventControlAccess)
        XCTAssertTrue(state.unavailableMessage.contains("当前 App"))
        XCTAssertTrue(state.unavailableMessage.contains("若已勾选"))
    }

    func testStartFailureDistinguishesListenPermissionAndRuntimeFailure() {
        XCTAssertTrue(KeyAccessPermissions(accessibility: true, listenEvents: false,
                                           postEvents: true).startFailureMessage("open failed").contains("输入监控"))
        let state = KeyAccessPermissions(accessibility: true, listenEvents: true, postEvents: true)
        XCTAssertEqual(state.startFailureMessage("tap failed"), "权限检查已通过，但监听启动失败：tap failed")
    }
}
