// [INPUT]: GitHub Releases API JSON and public release asset URLs
// [OUTPUT]: Release metadata, semantic version comparison, and download client
// [POS]: Shared update protocol layer. It does not install applications or touch devices.
// [PROTOCOL]: Update this header on change, then check AGENTS.md

import Foundation

public struct AppVersion: Comparable, Equatable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init?(_ rawValue: String) {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = value.hasPrefix("v") ? String(value.dropFirst()) : value
        let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy({ $0.isASCII && $0.isNumber }) }),
              let major = Int(parts[0]),
              let minor = Int(parts[1]),
              let patch = Int(parts[2])
        else {
            return nil
        }
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    public var description: String {
        "\(major).\(minor).\(patch)"
    }
}

public struct AppReleaseAsset: Decodable, Equatable, Sendable {
    public let name: String
    public let browserDownloadURL: URL
    public let size: Int
    public let digest: String?

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size, digest
    }
}

public struct AppRelease: Decodable, Equatable, Sendable {
    public let tagName: String
    public let name: String
    public let body: String
    public let htmlURL: URL
    public let publishedAt: Date?
    public let assets: [AppReleaseAsset]
    public let draft: Bool
    public let prerelease: Bool

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case publishedAt = "published_at"
        case assets, draft, prerelease
    }

    public var version: AppVersion? {
        AppVersion(tagName)
    }

    public var appArchive: AppReleaseAsset? {
        assets.first { asset in
            asset.name == "MAGE-Controller-\(version?.description ?? "")-arm64.zip"
        }
    }

    public var checksumFile: AppReleaseAsset? {
        guard let archive = appArchive else { return nil }
        return assets.first { $0.name == archive.name + ".sha256" }
    }

    public var buildInfoFile: AppReleaseAsset? {
        assets.first { $0.name.lowercased() == "build-info.json" }
    }

    public func validate() throws {
        guard !draft, !prerelease, version != nil,
              let archive = appArchive, let checksum = checksumFile,
              htmlURL.absoluteString == "https://github.com/\(AppUpdateClient.repository)/releases/tag/\(tagName)"
        else { throw AppUpdateError.invalidRelease("缺少正式版本、ARM64 ZIP 或校验文件") }
        let prefix = "https://github.com/\(AppUpdateClient.repository)/releases/download/\(tagName)/"
        for asset in [archive, checksum] {
            guard asset.size > 0, asset.size < 150_000_000,
                  asset.browserDownloadURL.absoluteString == prefix + asset.name
            else { throw AppUpdateError.invalidRelease("附件来源或大小不符") }
        }
    }
}

public enum AppUpdateError: LocalizedError, Equatable {
    case invalidResponse
    case httpStatus(Int)
    case invalidRelease(String)
    case checksumMismatch
    case processFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "更新服务器返回了无效响应"
        case .httpStatus(let status):
            return "更新服务器返回 HTTP \(status)"
        case .invalidRelease(let message):
            return "更新包信息无效：\(message)"
        case .checksumMismatch:
            return "更新包校验失败，已停止安装"
        case .processFailed(let message):
            return message
        }
    }
}

public actor AppUpdateClient {
    public static let shared = AppUpdateClient()
    public static let repository = "kankankankankankan/mage-macos-control"

    private let endpoint = URL(string: "https://api.github.com/repos/kankankankankankan/mage-macos-control/releases/latest")!
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func latestRelease() async throws -> AppRelease {
        var request = URLRequest(url: endpoint)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MAGE-Controller-Updater", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AppUpdateError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw AppUpdateError.httpStatus(http.statusCode)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let release = try decoder.decode(AppRelease.self, from: data)
        try release.validate()
        return release
    }

    public func download(
        _ asset: AppReleaseAsset, to destination: URL,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws {
        var request = URLRequest(url: asset.browserDownloadURL)
        request.setValue("MAGE-Controller-Updater", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 120
        let delegate = UpdateDownloadProgress(progress: progress)
        let (temporaryURL, response) = try await session.download(for: request, delegate: delegate)
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        guard let http = response as? HTTPURLResponse else {
            throw AppUpdateError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw AppUpdateError.httpStatus(http.statusCode)
        }
        let size = try temporaryURL.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard size == asset.size else { throw AppUpdateError.invalidRelease("附件长度不符") }
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temporaryURL, to: destination)
    }
}

private final class UpdateDownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let progress: @Sendable (Double) -> Void

    init(progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 {
            progress(min(1, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        }
    }
}
