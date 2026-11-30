// [INPUT]: Release JSON fixtures, isolated app folders, and injected launch failures
// [OUTPUT]: Update metadata, integrity, path validation, and rollback regression evidence
// [POS]: Update tests never launch an app or access HID devices.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import XCTest
import CryptoKit
@testable import MageKit

final class AppUpdateTests: XCTestCase {
    func testParentExitDoesNotSignalAClientThatQuitsNormally() throws {
        var clock: TimeInterval = 0
        var signals = 0
        try UpdateParentExit.wait(isRunning: { clock < 0.2 }, matchesInstalledApp: { false },
                                 requestTermination: { signals += 1 }, now: { clock },
                                 sleep: { clock += $0 })
        XCTAssertEqual(signals, 0)
    }

    func testParentExitRejectsUnknownProcessBeforeSendingSignal() {
        var clock: TimeInterval = 0
        var signals = 0
        XCTAssertThrowsError(try UpdateParentExit.wait(
            isRunning: { true }, matchesInstalledApp: { false },
            requestTermination: { signals += 1 }, now: { clock }, sleep: { clock += $0 }
        ))
        XCTAssertEqual(signals, 0)
        XCTAssertEqual(clock, 3, accuracy: 0.01)
    }

    func testParentExitAcceptsNaturalExitDuringIdentityCheck() throws {
        var probes = 0
        var signals = 0
        try UpdateParentExit.wait(
            grace: 0, isRunning: { probes += 1; return probes == 1 },
            matchesInstalledApp: { false }, requestTermination: { signals += 1 }
        )
        XCTAssertEqual(signals, 0)
    }

    func testParentExitTimesOutWithoutReplacingAppWhenTerminationIsIgnored() {
        var clock: TimeInterval = 0
        var signals = 0
        XCTAssertThrowsError(try UpdateParentExit.wait(
            isRunning: { true }, matchesInstalledApp: { true },
            requestTermination: { signals += 1 }, now: { clock }, sleep: { clock += $0 }
        ))
        XCTAssertEqual(signals, 1)
        XCTAssertEqual(clock, 8, accuracy: 0.01)
    }

    func testParentExitTerminatesOnlyAnOwnedVerifiedFixtureProcess() throws {
        let child = Process()
        let executable = URL(fileURLWithPath: "/bin/sleep")
        child.executableURL = executable
        child.arguments = ["20"]
        try child.run()
        defer { if child.isRunning { child.terminate() }; child.waitUntilExit() }
        var signals = 0
        try UpdateParentExit.wait(
            grace: 0, terminationTimeout: 3, isRunning: { child.isRunning },
            matchesInstalledApp: {
                HelperProcessInspector.matches(pid: child.processIdentifier, executableURL: executable)
            },
            requestTermination: { signals += 1; child.terminate() }
        )
        XCTAssertEqual(signals, 1)
        XCTAssertFalse(child.isRunning)
    }

    private func releaseData(_ changes: [String: Any] = [:]) throws -> Data {
        let base = "https://github.com/\(AppUpdateClient.repository)/releases"
        var object: [String: Any] = [
            "tag_name": "v0.1.3", "name": "MAGE Controller 0.1.3", "body": "修复对齐\n新增在线更新",
            "html_url": "\(base)/tag/v0.1.3", "published_at": "2026-11-29T12:00:00Z",
            "draft": false, "prerelease": false,
            "assets": ["MAGE-Controller-0.1.3-arm64.zip", "MAGE-Controller-0.1.3-arm64.zip.sha256"].map {
                ["name": $0, "browser_download_url": "\(base)/download/v0.1.3/\($0)", "size": 100] as [String: Any]
            }
        ]
        object.merge(changes) { _, new in new }
        return try JSONSerialization.data(withJSONObject: object)
    }

    private func release(_ changes: [String: Any] = [:]) throws -> AppRelease {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(AppRelease.self, from: releaseData(changes))
    }

    private func temporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mage-update-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func app(_ name: String, content: String, in root: URL) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try content.write(to: url.appendingPathComponent("version"), atomically: true, encoding: .utf8)
        return url
    }

    private func content(_ app: URL) throws -> String {
        try String(contentsOf: app.appendingPathComponent("version"), encoding: .utf8)
    }

    func testVersionsCompareNumericallyAndRejectAmbiguousTags() {
        XCTAssertTrue(AppVersion("v0.1.10")! > AppVersion("0.1.9")!)
        XCTAssertTrue(AppVersion("1.0.0")! > AppVersion("0.99.99")!)
        XCTAssertEqual(AppVersion("0.1.3"), AppVersion("v0.1.3"))
        for bad in ["", "0.1", "0.1.3.4", "0.1.3-beta", "vv0.1.3", "-1.2.3", "0.1.3junk"] {
            XCTAssertNil(AppVersion(bad), bad)
        }
    }

    func testReleaseSelectsExactMatchingArchiveAndPreservesNotes() throws {
        let item = try release()
        try item.validate()
        XCTAssertEqual(item.appArchive?.name, "MAGE-Controller-0.1.3-arm64.zip")
        XCTAssertEqual(item.checksumFile?.name, "MAGE-Controller-0.1.3-arm64.zip.sha256")
        XCTAssertEqual(item.body, "修复对齐\n新增在线更新")
        XCTAssertNotNil(item.publishedAt)
    }

    func testRejectsUntrustedIncompleteAndPrereleaseMetadata() throws {
        for change: [String: Any] in [
            ["html_url": "https://example.com/release"], ["prerelease": true],
            ["draft": true], ["assets": []], ["tag_name": "v0.1.3-beta"]
        ] {
            XCTAssertThrowsError(try release(change).validate())
        }
        let asset = ["name": "MAGE-Controller-0.1.3-arm64.zip",
                     "browser_download_url": "https://example.com/app.zip", "size": 100] as [String: Any]
        XCTAssertThrowsError(try release(["assets": [asset]]).validate())
    }

    func testChecksumRejectsCorruptionFilenameAndDigestMismatch() throws {
        let root = try temporaryDirectory()
        let item = try release().appArchive!
        let archive = root.appendingPathComponent(item.name)
        let checksum = root.appendingPathComponent("checksum")
        let data = Data("verified package".utf8)
        try data.write(to: archive)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        try "\(hash)  \(item.name)\n".write(to: checksum, atomically: true, encoding: .utf8)
        try UpdatePackage.verifyChecksum(archive: archive, checksum: checksum, asset: item)
        try Data("corrupted".utf8).write(to: archive)
        XCTAssertThrowsError(try UpdatePackage.verifyChecksum(archive: archive, checksum: checksum, asset: item))
        try data.write(to: archive)
        let wrongDigest = try JSONDecoder().decode(AppReleaseAsset.self, from: JSONSerialization.data(withJSONObject: [
            "name": item.name, "browser_download_url": item.browserDownloadURL.absoluteString,
            "size": data.count, "digest": "sha256:" + String(repeating: "0", count: 64)
        ]))
        XCTAssertThrowsError(try UpdatePackage.verifyChecksum(archive: archive, checksum: checksum, asset: wrongDigest))
        try "\(hash)  other.zip".write(to: checksum, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try UpdatePackage.verifyChecksum(archive: archive, checksum: checksum, asset: item))
    }

    func testArchivePathsRejectTraversalAndOtherApps() throws {
        try UpdatePackage.validateArchiveEntries("MAGE Controller.app/\nMAGE Controller.app/Contents/Info.plist\n__MACOSX/MAGE Controller.app/._Contents\n")
        for invalid in ["../outside", "/tmp/outside", "MAGE Controller.app/../../outside", "Another.app/Contents/Info.plist", ""] {
            XCTAssertThrowsError(try UpdatePackage.validateArchiveEntries(invalid))
        }
    }

    private func installation() throws -> (installed: URL, staged: URL, backups: URL) {
        let root = try temporaryDirectory()
        let installed = try app("MAGE Controller.app", content: "old", in: root.appendingPathComponent("Applications"))
        let staged = try app("MAGE Controller.app", content: "new", in: root.appendingPathComponent("Downloads"))
        return (installed, staged, root.appendingPathComponent("Support/UpdateBackups"))
    }

    private func archivedContent(_ archive: URL) throws -> String {
        let output = try temporaryDirectory()
        try UpdateInstaller.run("/usr/bin/ditto", ["-x", "-k", archive.path, output.path])
        return try content(output.appendingPathComponent("MAGE Controller.app"))
    }

    private func assertOnlyCanonicalApp(_ installed: URL, file: StaticString = #filePath, line: UInt = #line) throws {
        let entries = try FileManager.default.contentsOfDirectory(atPath: installed.deletingLastPathComponent().path)
        XCTAssertEqual(entries, ["MAGE Controller.app"], file: file, line: line)
    }

    func testSuccessfulReplacementArchivesOldAppOutsideApplications() throws {
        let paths = try installation()
        var launches = 0
        let backup = try UpdateInstaller.replace(staged: paths.staged, installed: paths.installed,
                                                backupDirectory: paths.backups) { url in
            XCTAssertEqual(url, paths.installed.resolvingSymlinksInPath())
            XCTAssertEqual(try self.content(url), "new")
            let entries = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
            XCTAssertEqual(entries.filter { $0.hasSuffix(".app") }, ["MAGE Controller.app"])
            launches += 1
        }
        XCTAssertEqual(backup.pathExtension, "zip")
        XCTAssertEqual(backup.deletingLastPathComponent(), paths.backups.resolvingSymlinksInPath())
        XCTAssertEqual(try archivedContent(backup), "old")
        XCTAssertEqual(try content(paths.installed), "new")
        XCTAssertEqual(try content(paths.staged), "new")
        XCTAssertEqual(launches, 1)
        try assertOnlyCanonicalApp(paths.installed)
    }

    func testLaunchFailureAtomicallyRestoresOriginalAppAndReopensIt() throws {
        let paths = try installation()
        let inode = try FileManager.default.attributesOfItem(atPath: paths.installed.path)[.systemFileNumber] as? NSNumber
        var opened: [String] = []
        XCTAssertThrowsError(try UpdateInstaller.replace(
            staged: paths.staged, installed: paths.installed, backupDirectory: paths.backups
        ) { url in
            opened.append(try self.content(url))
            if opened.count == 1 { throw AppUpdateError.processFailed("injected launch failure") }
        })
        XCTAssertEqual(opened, ["new", "old"])
        XCTAssertEqual(try content(paths.installed), "old")
        XCTAssertEqual(try content(paths.staged), "new")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: paths.installed.path)[.systemFileNumber] as? NSNumber, inode)
        try assertOnlyCanonicalApp(paths.installed)
    }

    func testMissingStageNeverMovesInstalledApp() throws {
        let paths = try installation()
        try FileManager.default.removeItem(at: paths.staged)
        var launched = false
        XCTAssertThrowsError(try UpdateInstaller.replace(
            staged: paths.staged, installed: paths.installed, backupDirectory: paths.backups,
            launch: { _ in launched = true }
        ))
        XCTAssertFalse(launched)
        XCTAssertEqual(try content(paths.installed), "old")
        try assertOnlyCanonicalApp(paths.installed)
    }

    func testRandomAppNamesAreRejectedBeforeReplacement() throws {
        let paths = try installation()
        let random = paths.staged.deletingLastPathComponent().appendingPathComponent(".MAGE-update-test.app")
        try FileManager.default.moveItem(at: paths.staged, to: random)
        XCTAssertThrowsError(try UpdateInstaller.replace(
            staged: random, installed: paths.installed, backupDirectory: paths.backups, launch: { _ in }
        ))
        XCTAssertEqual(try content(paths.installed), "old")
        try assertOnlyCanonicalApp(paths.installed)
    }

    func testBackupFailureLeavesOldAppAndNoTransactionDebris() throws {
        let paths = try installation()
        let invalidRoot = paths.backups.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: invalidRoot, withIntermediateDirectories: true)
        let blocked = invalidRoot.appendingPathComponent("not-a-directory")
        try Data("blocked".utf8).write(to: blocked)
        XCTAssertThrowsError(try UpdateInstaller.replace(
            staged: paths.staged, installed: paths.installed, backupDirectory: blocked, launch: { _ in }
        ))
        XCTAssertEqual(try content(paths.installed), "old")
        try assertOnlyCanonicalApp(paths.installed)
    }

    func testBackupCannotBePlacedInsideInstalledApp() throws {
        let paths = try installation()
        XCTAssertThrowsError(try UpdateInstaller.replace(
            staged: paths.staged, installed: paths.installed,
            backupDirectory: paths.installed.appendingPathComponent("backup"), launch: { _ in }
        ))
        XCTAssertEqual(try content(paths.installed), "old")
        try assertOnlyCanonicalApp(paths.installed)
    }

    func testConcurrentInstallIsRejectedWithoutChangingActiveTransaction() throws {
        let paths = try installation()
        _ = try UpdateInstaller.replace(staged: paths.staged, installed: paths.installed,
                                         backupDirectory: paths.backups) { _ in
            XCTAssertThrowsError(try UpdateInstaller.replace(
                staged: paths.staged, installed: paths.installed,
                backupDirectory: paths.backups, launch: { _ in XCTFail("Second launch must not run") }
            ))
            XCTAssertEqual(try self.content(paths.installed), "new")
        }
        XCTAssertEqual(try content(paths.installed), "new")
        try assertOnlyCanonicalApp(paths.installed)
    }

    func testStartupRejectsStagingBackupAndUnexpectedLocations() {
        let official = URL(fileURLWithPath: "/Applications/MAGE Controller.app")
        XCTAssertTrue(UpdateLaunchPolicy.permits(official, expectedInstallation: official))
        for path in [
            "/Applications/.MAGE-update-UUID.app",
            "/Applications/.MAGE-backup-UUID.app",
            "/Applications/.mage-install-UUID/payload",
            "/private/var/tmp/mage-update-UUID/MAGE Controller.app",
            "/Users/example/Library/Application Support/MAGE Controller/UpdateBackups/MAGE Controller.app"
        ] {
            XCTAssertFalse(UpdateLaunchPolicy.permits(URL(fileURLWithPath: path)), path)
        }
        XCTAssertFalse(UpdateLaunchPolicy.permits(
            URL(fileURLWithPath: "/Volumes/Other/MAGE Controller.app"), expectedInstallation: official
        ))
        XCTAssertTrue(UpdateLaunchPolicy.permits(URL(fileURLWithPath: "/Applications/Other/MAGE Controller.app")))
    }

    func testClientUsesOfficialEndpointAndReadsReleaseNotes() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [UpdateAPIStub.self]
        let fixture = try releaseData()
        UpdateAPIStub.respond(status: 200, data: fixture)
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let found = try await AppUpdateClient(session: session).latestRelease()
        XCTAssertEqual(found.body, "修复对齐\n新增在线更新")
        XCTAssertEqual(found.version, AppVersion("0.1.3"))
    }

    func testClientReportsRateLimitWithoutOfferingAnUpdate() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [UpdateAPIStub.self]
        UpdateAPIStub.respond(status: 403, data: Data())
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        do {
            _ = try await AppUpdateClient(session: session).latestRelease()
            XCTFail("Expected HTTP error")
        } catch {
            XCTAssertEqual(error as? AppUpdateError, .httpStatus(403))
        }
    }
}

private final class UpdateAPIStub: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var responseStatus = 200
    private static var responseData = Data()

    static func respond(status: Int, data: Data) {
        lock.lock()
        defer { lock.unlock() }
        responseStatus = status
        responseData = data
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        XCTAssertEqual(request.url?.absoluteString,
                       "https://api.github.com/repos/\(AppUpdateClient.repository)/releases/latest")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
        XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
        Self.lock.lock()
        let status = Self.responseStatus
        let data = Self.responseData
        Self.lock.unlock()
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
