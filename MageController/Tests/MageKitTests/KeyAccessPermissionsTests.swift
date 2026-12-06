// [INPUT]: Independent permission states, including stale or partial preflight results
// [OUTPUT]: Regression coverage for previously granted access and honest failure messages
// [POS]: Permission policy tests; they never query or modify real TCC permissions.
import XCTest
import IOKit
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
        let diagnosis = state.diagnose(.eventTap)
        XCTAssertEqual(diagnosis.settingsPane, .accessibility)
        XCTAssertTrue(diagnosis.message.contains("重新授权当前安装的 App"))
    }

    func testTapFailureWithMissingListenPermissionOpensInputMonitoring() {
        let state = KeyAccessPermissions(accessibility: true, listenEvents: false, postEvents: true)
        XCTAssertEqual(state.diagnose(.eventTap).settingsPane, .inputMonitoring)
    }

    func testTapFailureWithReportedPermissionsDoesNotOfferPermissionSettings() {
        let state = KeyAccessPermissions(accessibility: true, listenEvents: true, postEvents: true)
        let diagnosis = state.diagnose(.eventTap)
        XCTAssertNil(diagnosis.settingsPane)
        XCTAssertTrue(diagnosis.message.contains("无法创建系统媒体事件监听"))
    }

    func testHIDFailureOnlyOffersPermissionSettingsForAccessDenial() {
        let state = KeyAccessPermissions(accessibility: false, listenEvents: false, postEvents: false)
        let busy = state.diagnose(.hidOpen(kIOReturnExclusiveAccess))
        XCTAssertNil(busy.settingsPane)
        XCTAssertTrue(busy.message.contains("MAGE 按键接口"))
        XCTAssertEqual(state.diagnose(.hidOpen(kIOReturnNotPermitted)).settingsPane, .inputMonitoring)
    }
}
