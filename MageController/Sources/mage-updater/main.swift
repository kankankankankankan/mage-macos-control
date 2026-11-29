// [INPUT]: Parent PID, verified staged app, and installed app paths
// [OUTPUT]: Post-exit replacement, relaunch, and user-visible failure recovery
// [POS]: Standalone updater. It has no HID or configuration side effects.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import AppKit
import Darwin
import MageKit

let arguments = CommandLine.arguments
guard arguments.count == 4, let parentPID = Int32(arguments[1]), parentPID > 1 else { exit(2) }
let staged = URL(fileURLWithPath: arguments[2])
let installed = URL(fileURLWithPath: arguments[3])
let work = URL(fileURLWithPath: arguments[0]).deletingLastPathComponent()
let temporaryRoot = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/"
guard work.lastPathComponent.hasPrefix("mage-update-"),
      work.resolvingSymlinksInPath().path.hasPrefix(temporaryRoot) else { exit(2) }
do {
    for _ in 0..<120 {
        if kill(parentPID, 0) != 0 { break }
        Thread.sleep(forTimeInterval: 0.25)
    }
    guard kill(parentPID, 0) != 0 else {
        throw AppUpdateError.processFailed("应用未退出，已取消更新；旧版本保持原样")
    }
    guard let version = AppVersion(Bundle(url: staged)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") else {
        throw AppUpdateError.invalidRelease("待安装版本无效")
    }
    try UpdatePackage.validateBundle(staged, expectedVersion: version)
    let confirmation = work.appendingPathComponent("launch-confirmed")
    var isFirstLaunch = true
    let backup = try UpdateInstaller.replace(staged: staged, installed: installed) { app in
        let requiresConfirmation = isFirstLaunch
        isFirstLaunch = false
        let launchStarted = Date()
        var launchArguments = ["--stdout", "/dev/null", "--stderr", "/dev/null",
                               "-n", app.path, "--args", "--open-window"]
        if requiresConfirmation { launchArguments += ["--update-confirmation", confirmation.path] }
        try UpdateInstaller.run("/usr/bin/open", launchArguments)
        if requiresConfirmation {
            for _ in 0..<80 {
                if FileManager.default.fileExists(atPath: confirmation.path) { return }
                Thread.sleep(forTimeInterval: 0.25)
            }
            for process in NSWorkspace.shared.runningApplications
                where process.bundleURL?.standardizedFileURL == app.standardizedFileURL
                    && (process.launchDate ?? .distantPast) >= launchStarted {
                process.terminate()
                for _ in 0..<8 {
                    if process.isTerminated { break }
                    Thread.sleep(forTimeInterval: 0.25)
                }
                if !process.isTerminated { process.forceTerminate() }
            }
            throw AppUpdateError.processFailed("新版本未确认启动，已恢复更新前的 App")
        }
    }
    let receipt = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MAGE Controller")
    try? FileManager.default.createDirectory(at: receipt, withIntermediateDirectories: true)
    try? backup.path.write(to: receipt.appendingPathComponent("update-backup-path.txt"), atomically: true, encoding: .utf8)
    try? FileManager.default.removeItem(at: work)
} catch {
    let alert = NSAlert()
    alert.messageText = "MAGE Controller 更新失败"
    alert.informativeText = "\(error.localizedDescription)\n请重新打开应用后重试。更新前的版本已保留。"
    alert.addButton(withTitle: "好")
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.activate(ignoringOtherApps: true)
    alert.runModal()
    exit(1)
}
