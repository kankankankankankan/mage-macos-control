// [INPUT]: Validated release assets, current app bundle, and a URLSession client
// [OUTPUT]: Verified sibling app and standalone installer executable
// [POS]: Background package preparation. It never mutates the installed app.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import CryptoKit
import Foundation

public actor UpdatePackage {
    public struct Prepared: Sendable {
        public let stagedApp: URL
        public let worker: URL
    }

    public init() {}

    public func prepare(release: AppRelease, currentApp: URL,
                        client: AppUpdateClient = .shared,
                        progress: @escaping @Sendable (Double) -> Void,
                        verifying: @escaping @Sendable () -> Void) async throws -> Prepared {
        try release.validate()
        let fm = FileManager.default
        let parent = currentApp.deletingLastPathComponent()
        guard currentApp.pathExtension == "app", fm.isWritableFile(atPath: parent.path),
              fm.isWritableFile(atPath: currentApp.path), !currentApp.path.contains("/AppTranslocation/")
        else { throw AppUpdateError.processFailed("请先将 App 移到有写入权限的应用程序目录，再重试") }
        let workerSource = currentApp.appendingPathComponent("Contents/MacOS/mage-updater")
        guard fm.isExecutableFile(atPath: workerSource.path) else {
            throw AppUpdateError.processFailed("此版本缺少更新组件，请手动安装一次新版")
        }
        let work = fm.temporaryDirectory.appendingPathComponent("mage-update-\(UUID().uuidString)")
        let staged = parent.appendingPathComponent(".MAGE-update-\(UUID().uuidString).app")
        try fm.createDirectory(at: work, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        var succeeded = false
        defer {
            if !succeeded {
                try? fm.removeItem(at: staged)
                try? fm.removeItem(at: work)
            }
        }
        let archive = release.appArchive!
        let checksum = release.checksumFile!
        let zip = work.appendingPathComponent(archive.name)
        let sha = work.appendingPathComponent(checksum.name)
        try await client.download(archive, to: zip, progress: progress)
        try await client.download(checksum, to: sha)
        verifying()
        try Self.verifyChecksum(archive: zip, checksum: sha, asset: archive)

        let entries = try UpdateInstaller.run("/usr/bin/unzip", ["-Z1", zip.path])
        try Self.validateArchiveEntries(entries)
        let extracted = work.appendingPathComponent("unpacked")
        try UpdateInstaller.run("/usr/bin/ditto", ["-x", "-k", zip.path, extracted.path])
        let app = extracted.appendingPathComponent("MAGE Controller.app")
        try Self.validateBundle(app, expectedVersion: release.version!)
        try fm.copyItem(at: app, to: staged)
        let worker = work.appendingPathComponent("mage-updater")
        try fm.copyItem(at: workerSource, to: worker)
        succeeded = true
        return Prepared(stagedApp: staged, worker: worker)
    }

    public static func verifyChecksum(archive: URL, checksum: URL, asset: AppReleaseAsset) throws {
        let fields = try String(contentsOf: checksum, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
        guard fields.count == 2, fields[1] == asset.name,
              fields[0].count == 64, fields[0].allSatisfy(\.isHexDigit) else {
            throw AppUpdateError.invalidRelease("SHA-256 文件格式不符")
        }
        let data = try Data(contentsOf: archive, options: .mappedIfSafe)
        let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard fields[0].lowercased() == actual,
              asset.digest == nil || asset.digest == "sha256:\(actual)" else {
            throw AppUpdateError.checksumMismatch
        }
    }

    public static func validateArchiveEntries(_ entries: String) throws {
        let paths = entries.split(whereSeparator: \.isNewline).map(String.init)
        guard !paths.isEmpty, paths.allSatisfy({ path in
            (path.hasPrefix("MAGE Controller.app/") || path.hasPrefix("__MACOSX/"))
                && !path.split(separator: "/").contains("..")
        }) else { throw AppUpdateError.invalidRelease("ZIP 包含非预期路径") }
    }

    public static func validateBundle(_ app: URL, expectedVersion: AppVersion) throws {
        let fm = FileManager.default
        let values = try app.resourceValues(forKeys: [.isSymbolicLinkKey])
        guard values.isSymbolicLink != true,
              let bundle = Bundle(url: app),
              bundle.bundleIdentifier == "com.fiio.mage-controller",
              AppVersion(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") == expectedVersion
        else { throw AppUpdateError.invalidRelease("App 标识或版本不符") }
        let root = app.resolvingSymlinksInPath().path + "/"
        for relative in ["Contents/MacOS/MAGE Controller", "Contents/MacOS/mage-helper", "Contents/MacOS/mage-updater"] {
            let file = app.appendingPathComponent(relative)
            guard file.resolvingSymlinksInPath().path.hasPrefix(root), fm.isExecutableFile(atPath: file.path) else {
                throw AppUpdateError.invalidRelease("缺少有效的 \(relative)")
            }
        }
        try UpdateInstaller.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
    }
}
