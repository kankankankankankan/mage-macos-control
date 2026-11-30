// [INPUT]: Hidden AppKit windows and isolated installer fixture processes.
// [OUTPUT]: Update sheet exit policy and failure-state recovery regression tests.
// [POS]: Tests updater UI behavior without installing apps or connecting hardware.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import AppKit
import XCTest
@testable import MageControllerApp

@MainActor
final class AppUpdateStateTests: XCTestCase {
    func testUpdateSheetExplicitlyAllowsApplicationTermination() async {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.preventsApplicationTerminationWhenModal = true
        window.contentView = UpdateSheetExitPolicy.ExitPolicyView()
        XCTAssertFalse(window.preventsApplicationTerminationWhenModal)
        window.close()
    }

    func testWorkerFailureUnlocksUpdateUIAndShowsActualError() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let error = root.appendingPathComponent("worker-error.txt")
        try "应用未退出，旧版本保持原样".write(to: error, atomically: true, encoding: .utf8)
        let worker = Process()
        worker.executableURL = URL(fileURLWithPath: "/usr/bin/false")
        try worker.run()
        let model = AppUpdateModel()
        var exitRequested = false
        await model.handOffInstallation(to: worker, errorURL: error) { exitRequested = true }
        XCTAssertTrue(exitRequested)
        XCTAssertFalse(model.busy)
        XCTAssertEqual(model.state, .failed("更新失败：应用未退出，旧版本保持原样"))
    }

    func testUnexpectedWorkerExitCannotLeaveUIInstalling() async throws {
        let worker = Process()
        worker.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try worker.run()
        let model = AppUpdateModel()
        let absentError = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        await model.handOffInstallation(to: worker, errorURL: absentError) {}
        XCTAssertFalse(model.busy)
        XCTAssertTrue(model.statusText.contains("当前 App 保持运行"))
    }
}
