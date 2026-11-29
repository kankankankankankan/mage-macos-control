// [INPUT]: Verified release payload, canonical installed app, and an explicit backup directory
// [OUTPUT]: Atomic app swap, archived rollback copy, and rollback on launch failure
// [POS]: Post-exit filesystem transaction. Staging and backups never use random .app names.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import Darwin
import Foundation

public enum UpdateInstaller {
    public static var defaultBackupDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MAGE Controller/UpdateBackups", isDirectory: true)
    }

    @discardableResult
    public static func replace(staged: URL, installed: URL,
                               backupDirectory: URL = defaultBackupDirectory,
                               launch: (URL) throws -> Void) throws -> URL {
        let fm = FileManager.default
        let source = staged.standardizedFileURL.resolvingSymlinksInPath()
        let target = installed.standardizedFileURL.resolvingSymlinksInPath()
        let parent = target.deletingLastPathComponent()
        let backupRoot = backupDirectory.standardizedFileURL.resolvingSymlinksInPath()
        guard source.lastPathComponent == "MAGE Controller.app",
              target.lastPathComponent == "MAGE Controller.app", source != target,
              fm.fileExists(atPath: source.path), fm.fileExists(atPath: target.path),
              fm.isWritableFile(atPath: parent.path),
              !source.path.hasPrefix(target.path + "/"),
              !target.path.hasPrefix(source.path + "/"),
              backupRoot != parent, !backupRoot.path.hasPrefix(target.path + "/") else {
            throw AppUpdateError.processFailed("更新目录不符，已取消替换；正式 App 保持原样")
        }
        try fm.createDirectory(at: backupRoot, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        let lockPath = backupRoot.appendingPathComponent(".install.lock").path
        let lockFD = open(lockPath, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard lockFD >= 0 else { throw AppUpdateError.processFailed("无法打开更新事务锁") }
        defer { close(lockFD) }
        guard flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
            throw AppUpdateError.processFailed("另一个更新事务正在执行，已取消重复安装")
        }
        defer { flock(lockFD, LOCK_UN) }
        let backup = backupRoot.appendingPathComponent("MAGE-Controller-\(UUID().uuidString).zip")
        // Prepare a complete copy on the target volume before changing the installed path.
        // The scratch payload is not an .app, so Applications scans cannot register it.
        let transaction = parent.appendingPathComponent(".mage-install-\(UUID().uuidString)")
        try fm.createDirectory(at: transaction, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        let payload = transaction.appendingPathComponent("payload")
        var retainTransaction = false
        defer { if !retainTransaction { try? fm.removeItem(at: transaction) } }
        try fm.copyItem(at: source, to: payload)
        try run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", target.path, backup.path])
        // Both paths are on the target volume. A failed swap leaves the original path intact.
        try swap(payload, target)
        do {
            try launch(target)
        } catch {
            let launchError = error
            do { try swap(payload, target) }
            catch {
                retainTransaction = true
                throw AppUpdateError.processFailed(
                    "自动恢复失败。旧 App 数据保留在 \(payload.path)，备份为 \(backup.path)"
                )
            }
            try? launch(target)
            throw launchError
        }
        return backup
    }

    private static func swap(_ first: URL, _ second: URL) throws {
        let result = first.withUnsafeFileSystemRepresentation { lhs in
            second.withUnsafeFileSystemRepresentation { rhs in
                renameatx_np(AT_FDCWD, lhs!, AT_FDCWD, rhs!, UInt32(RENAME_SWAP))
            }
        }
        guard result == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno),
                          userInfo: [NSLocalizedDescriptionKey: "无法原子替换 App：\(String(cString: strerror(errno)))"])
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
