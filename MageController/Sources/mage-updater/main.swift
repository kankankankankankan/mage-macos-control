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
      work.resolvingSymlinksInPath().path.hasPrefix(temporaryRoot),
      staged.resolvingSymlinksInPath().path.hasPrefix(work.resolvingSymlinksInPath().path + "/"),
      UpdateLaunchPolicy.permits(installed) else { exit(2) }
let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("MAGE Controller")
try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
func journal(_ text: String) {
    let url = support.appendingPathComponent("last-update.log")
    let data = Data("[\(ISO8601DateFormatter().string(from: Date()))] \(text)\n".utf8)
    if FileManager.default.fileExists(atPath: url.path), let handle = try? FileHandle(forWritingTo: url) {
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    } else { try? data.write(to: url, options: .atomic) }
}
journal("开始更新，目标=\(installed.path)，父进程=\(parentPID)")
do {
    guard let version = AppVersion(Bundle(url: staged)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") else {
        throw AppUpdateError.invalidRelease("待安装版本无效")
    }
    try UpdatePackage.validateBundle(staged, expectedVersion: version)
    try installed.path.write(to: work.appendingPathComponent("worker-ready"), atomically: true, encoding: .utf8)
    let parentExecutable = installed.appendingPathComponent("Contents/MacOS/MAGE Controller")
    try UpdateParentExit.wait(
        isRunning: { kill(parentPID, 0) == 0 || errno != ESRCH },
        matchesInstalledApp: {
            HelperProcessInspector.matches(pid: parentPID, executableURL: parentExecutable)
        },
        requestTermination: {
            // Older clients cannot quit while their SwiftUI update sheet is modal.
            // Only the original PID at the expected path and UID can receive SIGTERM.
            guard HelperProcessInspector.matches(pid: parentPID, executableURL: parentExecutable) else {
                if kill(parentPID, 0) != 0 && errno == ESRCH { return }
                throw AppUpdateError.processFailed("旧 App 身份已变化，已取消更新")
            }
            journal("旧 App 未自行退出，已核对 PID、用户和安装路径，发送 SIGTERM")
            guard kill(parentPID, SIGTERM) == 0 || errno == ESRCH else {
                throw AppUpdateError.processFailed("无法结束旧 App，已取消更新；旧版本保持原样")
            }
        }
    )
    journal("父进程已退出，更新包已验证，version=\(version)")
    let confirmation = work.appendingPathComponent("launch-confirmed")
    var isFirstLaunch = true
    let backupRoot = UpdateInstaller.defaultBackupDirectory
    let backup = try UpdateInstaller.replace(
        staged: staged,
        installed: installed,
        backupDirectory: backupRoot
    ) { app in
        let requiresConfirmation = isFirstLaunch
        isFirstLaunch = false
        let launchStarted = Date()
        if requiresConfirmation { try UpdatePackage.validateBundle(app, expectedVersion: version) }
        // Refresh only the canonical bundle. Never register or launch the staged payload.
        try UpdateInstaller.run(
            "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
            ["-f", app.path]
        )
        var launchArguments = ["--stdout", "/dev/null", "--stderr", "/dev/null",
                               "-n", "-a", app.path, "--args", "--open-window",
                               "--expected-installation", app.path]
        journal("启动正式 App：\(app.path)，需要确认=\(requiresConfirmation)")
        if requiresConfirmation { launchArguments += ["--update-confirmation", confirmation.path] }
        try UpdateInstaller.run("/usr/bin/open", launchArguments)
        if requiresConfirmation {
            for _ in 0..<80 {
                if FileManager.default.fileExists(atPath: confirmation.path) {
                    journal("正式 App 已确认启动")
                    return
                }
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
    try? backup.path.write(to: support.appendingPathComponent("update-backup-path.txt"), atomically: true, encoding: .utf8)
    journal("更新完成，旧版本归档=\(backup.path)")
    try? FileManager.default.removeItem(at: work)
} catch {
    journal("更新失败：\(error.localizedDescription)")
    try? error.localizedDescription.write(to: work.appendingPathComponent("worker-error.txt"),
                                         atomically: true, encoding: .utf8)
    // A surviving client restores its update UI from the error marker.
    if kill(parentPID, 0) == 0 { exit(1) }
    let alert = NSAlert()
    alert.messageText = "MAGE Controller 更新失败"
    alert.informativeText = "\(error.localizedDescription)\n请重新打开应用后重试。更新前的版本已保留。"
    alert.addButton(withTitle: "好")
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.activate(ignoringOtherApps: true)
    alert.runModal()
    exit(1)
}
