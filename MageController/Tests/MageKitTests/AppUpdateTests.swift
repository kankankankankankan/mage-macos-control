// [INPUT]: Release JSON fixtures, isolated app folders, and injected launch failures
// [OUTPUT]: Update metadata, integrity, path validation, and rollback regression evidence
// [POS]: Update tests never launch an app or access HID devices.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import XCTest
import CryptoKit
@testable import MageKit

final class AppUpdateTests: XCTestCase {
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

    func testSuccessfulReplacementRetainsExactPreviousApp() throws {
        let root = try temporaryDirectory()
        let installed = try app("MAGE Controller.app", content: "old", in: root)
        let staged = try app(".staged.app", content: "new", in: root)
        var launches = 0
        let backup = try UpdateInstaller.replace(staged: staged, installed: installed) { url in
            XCTAssertEqual(try self.content(url), "new")
            launches += 1
        }
        XCTAssertEqual(try content(installed), "new")
        XCTAssertEqual(try content(backup), "old")
        XCTAssertEqual(launches, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
    }

    func testLaunchFailureRestoresOldAppAndReopensIt() throws {
        let root = try temporaryDirectory()
        let installed = try app("MAGE Controller.app", content: "old", in: root)
        let staged = try app(".staged.app", content: "new", in: root)
        var opened: [String] = []
        XCTAssertThrowsError(try UpdateInstaller.replace(staged: staged, installed: installed) { url in
            opened.append(try self.content(url))
            if opened.count == 1 { throw AppUpdateError.processFailed("injected launch failure") }
        })
        XCTAssertEqual(opened, ["new", "old"])
        XCTAssertEqual(try content(installed), "old")
        XCTAssertEqual(try content(staged), "new")
    }

    func testMissingStageRestoresInstalledApp() throws {
        let root = try temporaryDirectory()
        let installed = try app("MAGE Controller.app", content: "old", in: root)
        XCTAssertThrowsError(try UpdateInstaller.replace(
            staged: root.appendingPathComponent("missing.app"), installed: installed, launch: { _ in }
        ))
        XCTAssertEqual(try content(installed), "old")
    }

    func testWrongInstallDirectoryDoesNotTouchOldApp() throws {
        let root = try temporaryDirectory()
        let installed = try app("MAGE Controller.app", content: "old", in: root)
        let staged = try app(".staged.app", content: "new", in: try temporaryDirectory())
        XCTAssertThrowsError(try UpdateInstaller.replace(staged: staged, installed: installed, launch: { _ in }))
        XCTAssertEqual(try content(installed), "old")
        XCTAssertEqual(try content(staged), "new")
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
