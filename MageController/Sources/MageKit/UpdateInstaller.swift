// [INPUT]: A staged sibling app and an installed app after the owning process exits
// [OUTPUT]: Atomic directory replacement, retained backup, and rollback on launch failure
// [POS]: Installer transaction shared by the standalone updater and filesystem tests.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import Foundation

public enum UpdateInstaller {
    @discardableResult
    public static func replace(staged: URL, installed: URL,
                               launch: (URL) throws -> Void) throws -> URL {
        let fm = FileManager.default
        let parent = installed.deletingLastPathComponent().standardizedFileURL
        guard staged.deletingLastPathComponent().standardizedFileURL == parent,
              staged.pathExtension == "app", installed.pathExtension == "app",
              staged != installed else {
            throw AppUpdateError.processFailed("更新目录不符，已取消替换")
        }
        let backup = parent.appendingPathComponent(".MAGE-backup-\(UUID().uuidString).app")
        try fm.moveItem(at: installed, to: backup)
        do {
            try fm.moveItem(at: staged, to: installed)
            try launch(installed)
            return backup
        } catch {
            let originalError = error
            do {
                if fm.fileExists(atPath: installed.path) { try fm.moveItem(at: installed, to: staged) }
                try fm.moveItem(at: backup, to: installed)
            } catch {
                throw AppUpdateError.processFailed("自动恢复失败。更新前的 App 保留在：\(backup.path)")
            }
            try? launch(installed)
            throw originalError
        }
    }

    @discardableResult
    public static func run(_ executable: String, _ arguments: [String]) throws -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        // Drain before waiting so a full pipe cannot deadlock the child process.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        guard process.terminationStatus == 0 else {
            throw AppUpdateError.processFailed("\(URL(fileURLWithPath: executable).lastPathComponent)：\(text.prefix(240))")
        }
        return text
    }
}
