// [INPUT]: MageKit release client and package preparation; current app bundle
// [OUTPUT]: Update progress, install-and-relaunch action, and worker failure recovery
// [POS]: Main-actor UI coordinator. File work runs in UpdatePackage's actor.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import AppKit
import Combine
import MageKit

@MainActor
final class AppUpdateModel: ObservableObject {
    static let shared = AppUpdateModel()

    enum State: Equatable {
        case idle, checking, current, available, downloading, preparing, installing
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var release: AppRelease?
    @Published private(set) var progress: Double = 0
    private var lastCheck: Date?
    private let preview = CommandLine.arguments.contains("--panel-preview")
    let currentVersion = AppVersion(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")

    var currentVersionText: String { currentVersion?.description ?? "开发构建" }
    var busy: Bool { [.checking, .downloading, .preparing, .installing].contains(state) }
    var canInstall: Bool {
        guard let currentVersion, let version = release?.version else { return false }
        return version > currentVersion && !busy && !preview
    }
    var statusText: String {
        switch state {
        case .idle: return "当前版本 \(currentVersionText)"
        case .checking: return "正在检查更新…"
        case .current:
            return currentVersion == nil ? "开发构建已读取版本信息，请安装正式版后使用在线更新" : "已是最新版本 · \(currentVersionText)"
        case .available: return "新版本 \(release?.version?.description ?? "") 可用"
        case .downloading: return "正在下载 · \(Int(progress * 100))%"
        case .preparing: return "正在校验并准备安装…"
        case .installing: return "应用即将退出并重启…"
        case .failed(let message): return message
        }
    }

    func check(automatic: Bool = false) async {
        guard !busy, !preview else { return }
        if automatic, let lastCheck, Date().timeIntervalSince(lastCheck) < 21_600 { return }
        state = .checking
        do {
            let found = try await AppUpdateClient.shared.latestRelease()
            release = found
            lastCheck = Date()
            state = found.version! > (currentVersion ?? found.version!) ? .available : .current
        } catch {
            state = .failed("检查失败：\(error.localizedDescription)")
        }
    }

    func install() async {
        guard canInstall, let release else { return }
        state = .downloading
        progress = 0
        do {
            let prepared = try await UpdatePackage().prepare(
                release: release, currentApp: Bundle.main.bundleURL,
                progress: { [weak self] value in
                    Task { @MainActor in
                        if self?.state == .downloading { self?.progress = value }
                    }
                },
                verifying: { [weak self] in
                    Task { @MainActor in
                        if self?.state == .downloading { self?.state = .preparing }
                    }
                }
            )
            let vm = ControllerVM.shared
            guard !vm.deviceTransitioning, !vm.helperTransitioning, vm.settings.pending == nil else {
                try? FileManager.default.removeItem(at: prepared.stagedApp)
                try? FileManager.default.removeItem(at: prepared.worker.deletingLastPathComponent())
                throw AppUpdateError.processFailed("设备操作尚未结束，已取消安装；请稍后重试")
            }
            // Copy the installer outside the app so it survives replacement.
            let worker = Process()
            worker.executableURL = prepared.worker
            worker.arguments = [String(ProcessInfo.processInfo.processIdentifier),
                                prepared.stagedApp.path, Bundle.main.bundleURL.path]
            worker.standardOutput = FileHandle.nullDevice
            worker.standardError = FileHandle.nullDevice
            do { try worker.run() }
            catch {
                try? FileManager.default.removeItem(at: prepared.stagedApp)
                try? FileManager.default.removeItem(at: prepared.worker.deletingLastPathComponent())
                throw error
            }
            let readyURL = prepared.worker.deletingLastPathComponent().appendingPathComponent("worker-ready")
            var ready = false
            for _ in 0..<50 {
                if (try? String(contentsOf: readyURL, encoding: .utf8)) == Bundle.main.bundleURL.path {
                    ready = true
                    break
                }
                if !worker.isRunning { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard ready else {
                if worker.isRunning { worker.terminate() }
                for _ in 0..<10 {
                    if !worker.isRunning { break }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                if !worker.isRunning {
                    try? FileManager.default.removeItem(at: prepared.worker.deletingLastPathComponent())
                }
                throw AppUpdateError.processFailed("更新组件未确认启动，当前 App 保持运行；请查看更新日志")
            }
            await handOffInstallation(to: worker,
                                      errorURL: prepared.worker.deletingLastPathComponent().appendingPathComponent("worker-error.txt")) {
                NSApp.terminate(nil)
            }
        } catch {
            state = .failed("更新失败：\(error.localizedDescription)")
        }
    }

    // If termination is refused, the live client must observe the worker's terminal result.
    func handOffInstallation(to worker: Process, errorURL: URL,
                             requestTermination: () -> Void) async {
        state = .installing
        requestTermination()
        let status = await Task.detached {
            worker.waitUntilExit()
            return worker.terminationStatus
        }.value
        let detail = (try? String(contentsOf: errorURL, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        state = .failed("更新失败：\(detail.flatMap { $0.isEmpty ? nil : $0 } ?? "更新组件已退出（\(status)），当前 App 保持运行，请重试")")
    }
}
