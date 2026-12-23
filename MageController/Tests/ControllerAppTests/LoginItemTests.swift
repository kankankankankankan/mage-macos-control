// [INPUT]: Injected login item registration and system status.
// [OUTPUT]: Regression coverage without changing the user's login items.
// [POS]: Host preference tests for LoginItemModel.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import XCTest
import ServiceManagement
@testable import MageControllerApp

@MainActor
final class LoginItemTests: XCTestCase {
    func testApprovalAndExternalDisableFollowSystemStatus() async {
        var status = SMAppService.Status.notRegistered
        var writes = 0
        let model = LoginItemModel(readStatus: { status }, register: {
            writes += 1
            status = .requiresApproval
        }, unregister: { status = .notRegistered })
        model.refresh()
        XCTAssertEqual(writes, 0)
        XCTAssertFalse(model.requested)
        await model.setEnabled(true)
        XCTAssertEqual(model.status, .requiresApproval)
        XCTAssertTrue(model.requested)
        status = .enabled
        model.refresh()
        XCTAssertEqual(model.status, .enabled)
        status = .notRegistered
        model.refresh()
        XCTAssertFalse(model.requested)
        XCTAssertEqual(writes, 1)
    }

    func testFailedUnregisterKeepsActualStateAndCanRetry() async {
        var status = SMAppService.Status.enabled
        var fail = true
        let model = LoginItemModel(readStatus: { status }, register: {}, unregister: {
            if fail { throw NSError(domain: "Test", code: 1) }
            status = .notRegistered
        })
        model.refresh()
        await model.setEnabled(false)
        XCTAssertTrue(model.requested)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertFalse(model.changing)
        fail = false
        await model.setEnabled(false)
        XCTAssertFalse(model.requested)
        XCTAssertNil(model.errorMessage)
    }

    func testFailedRegisterDoesNotShowEnabled() async {
        let model = LoginItemModel(readStatus: { .notRegistered }, register: {
            throw NSError(domain: "Test", code: 1)
        }, unregister: {})
        await model.setEnabled(true)
        XCTAssertFalse(model.requested)
        XCTAssertNotNil(model.errorMessage)
    }
}
