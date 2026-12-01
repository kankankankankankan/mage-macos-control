// [INPUT]: Injected transport callbacks and vendor response routing.
// [OUTPUT]: Regression coverage for cancellation, device matching, and command gates.
// [POS]: Hardware-free transport tests; forbidden commands must not write or close.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import XCTest
import IOKit.hid
@testable import MageKit

final class VendorResponseRouterTests: XCTestCase {
    func testUnverifiedRebootCannotWriteOrCloseAnActiveChannel() {
        for readOnly in [false, true] {
            var writes = 0
            var closes = 0
            let channel = VendorChannel(testWrite: { _ in writes += 1 },
                                        testClose: { closes += 1 }, readOnly: readOnly)
            for set in [false, true] {
                XCTAssertThrowsError(try channel.send(cmd: .rebootDevice, set: set)) {
                    guard case VendorChannel.Error.unverifiedRebootCommand = $0 else {
                        return XCTFail("Expected the unverified command guard")
                    }
                }
                XCTAssertThrowsError(try channel.sendRestartCommand(cmd: .rebootDevice, set: set)) {
                    guard case VendorChannel.Error.unverifiedRebootCommand = $0 else {
                        return XCTFail("Expected the unverified command guard")
                    }
                }
            }
            XCTAssertEqual(writes, 0)
            XCTAssertEqual(closes, 0)
        }
    }

    func testNumericDeviceMatchingExcludesWarmer() {
        let matchings = VendorChannel.deviceMatchings
        XCTAssertEqual(matchings.count, 3)
        XCTAssertEqual(Set(matchings.compactMap { $0[kIOHIDProductIDKey] as? Int }), [0x4022, 0x4023, 0x4026])
        XCTAssertTrue(matchings.allSatisfy { $0[kIOHIDVendorIDKey] as? Int == VendorChannel.vendorID })
        XCTAssertFalse(matchings.contains { $0[kIOHIDProductIDKey] as? Int == 0x0144 })
    }

    func testReadOnlySessionBlocksSetAndRestartBeforeWriting() {
        var writes = 0
        let channel = VendorChannel(testWrite: { _ in writes += 1 }, testClose: {}, readOnly: true)
        XCTAssertThrowsError(try channel.send(cmd: .micSwitch, payload: [1], set: true)) {
            guard case VendorChannel.Error.readOnlySession = $0 else {
                return XCTFail("Expected the read-only guard")
            }
        }
        XCTAssertThrowsError(try channel.sendRestartCommand(cmd: .rebootDevice))
        XCTAssertThrowsError(try channel.sendRestartCommand(cmd: .resetFactory))
        XCTAssertEqual(writes, 0)
    }

    func testReadOnlySessionAllowsStatusGet() {
        var writes = 0
        let channel = VendorChannel(testWrite: { report in
            writes += 1
            XCTAssertEqual(report[1], MageProtocol.getHead)
            XCTAssertEqual(report[5], MageProtocol.Cmd.ledLight.rawValue)
        }, testClose: {}, readOnly: true)
        XCTAssertThrowsError(try channel.send(cmd: .ledLight, timeout: 0)) {
            guard case VendorChannel.Error.timeout = $0 else {
                return XCTFail("The accepted GET must reach the response timeout")
            }
        }
        XCTAssertEqual(writes, 1)
    }

    func testRetiringConnectionCompletesPendingRequest() {
        let router = VendorResponseRouter()
        var completions = 0
        var response: Result<[UInt8], VendorChannel.Error>?
        router.activate(generation: 1)
        router.install(.init(generation: 1, sequence: 7, cmd: 6) {
            response = $0
            completions += 1
        })

        router.retire(generation: 1)
        XCTAssertEqual(completions, 1, "Device removal must release the request waiter")
        XCTAssertThrowsError(try XCTUnwrap(response).get()) {
            guard case VendorChannel.Error.deviceNotFound = $0 else {
                return XCTFail("Removal must report a disconnected device")
            }
        }
        XCTAssertFalse(router.retireTimedOut(sequence: 7, generation: 1))
        router.route(cmd: 6, payload: [1], generation: 1)
        XCTAssertEqual(completions, 1, "A late response must not complete the request twice")
    }

    func testInstallingRequestAfterRemovalCompletesImmediately() {
        let router = VendorResponseRouter()
        var completions = 0
        router.activate(generation: 1)
        router.retire(generation: 1)
        router.install(.init(generation: 1, sequence: 7, cmd: 6) { _ in
            completions += 1
        })
        XCTAssertEqual(completions, 1)
    }

    func testOldRemovalDoesNotCancelNewConnection() {
        let router = VendorResponseRouter()
        var completions = 0
        router.activate(generation: 2)
        router.install(.init(generation: 2, sequence: 8, cmd: 6) { _ in
            completions += 1
        })
        router.retire(generation: 1)
        XCTAssertEqual(completions, 0)
        router.route(cmd: 6, payload: [1], generation: 2)
        XCTAssertEqual(completions, 1)
    }

    func testResponseAndRemovalCompleteExactlyOnceWhenRacing() {
        for generation in UInt64(1)...100 {
            let router = VendorResponseRouter()
            let group = DispatchGroup()
            let completionLock = NSLock()
            var completions = 0
            router.activate(generation: generation)
            router.install(.init(generation: generation, sequence: 7, cmd: 6) { _ in
                completionLock.lock()
                completions += 1
                completionLock.unlock()
            })
            group.enter()
            DispatchQueue.global().async {
                router.retire(generation: generation)
                group.leave()
            }
            group.enter()
            DispatchQueue.global().async {
                router.route(cmd: 6, payload: [1], generation: generation)
                group.leave()
            }
            XCTAssertEqual(group.wait(timeout: .now() + 2), .success)
            completionLock.lock()
            let observedCompletions = completions
            completionLock.unlock()
            XCTAssertEqual(observedCompletions, 1)
        }
    }
}
