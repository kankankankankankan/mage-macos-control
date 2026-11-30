// [INPUT]: Parent process liveness, verified identity, and a bounded termination request.
// [OUTPUT]: Exit confirmation before an installed bundle can be replaced.
// [POS]: Updater compatibility gate; never replaces an app or signals an unverified process.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import Foundation

public enum UpdateParentExit {
    public static func wait(
        grace: TimeInterval = 3,
        terminationTimeout: TimeInterval = 5,
        isRunning: () -> Bool,
        matchesInstalledApp: () -> Bool,
        requestTermination: () throws -> Void,
        now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        sleep: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    ) throws {
        func waitUntil(_ deadline: TimeInterval) -> Bool {
            while isRunning() {
                let remaining = deadline - now()
                guard remaining > 0 else { return false }
                sleep(min(0.1, remaining))
            }
            return true
        }
        if waitUntil(now() + grace) { return }
        guard matchesInstalledApp() else {
            if !isRunning() { return }
            throw AppUpdateError.processFailed("无法确认旧 App 的进程身份，已取消更新；旧版本保持原样")
        }
        try requestTermination()
        guard waitUntil(now() + terminationTimeout) else {
            throw AppUpdateError.processFailed("应用未退出，已取消更新；旧版本保持原样")
        }
    }
}
