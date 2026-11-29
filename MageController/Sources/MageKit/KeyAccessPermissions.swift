// [INPUT]: Non-prompting Accessibility and CoreGraphics permission snapshots
// [OUTPUT]: Permission diagnostics and precise retry guidance
// [POS]: Permission policy used by ControllerVM; it never requests OS permissions.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import Foundation

public struct KeyAccessPermissions: Equatable {
    public let accessibility: Bool
    public let listenEvents: Bool
    public let postEvents: Bool

    public init(accessibility: Bool, listenEvents: Bool, postEvents: Bool) {
        self.accessibility = accessibility
        self.listenEvents = listenEvents
        self.postEvents = postEvents
    }

    // These snapshots explain a failure. Actual tap creation determines startup success.
    public var reportsEventControlAccess: Bool { accessibility || postEvents }

    public var unavailableMessage: String {
        "当前 App 的辅助功能授权未生效；若已勾选，请退出并重开 App 后重试"
    }

    public func startFailureMessage(_ detail: String) -> String {
        if !reportsEventControlAccess { return unavailableMessage }
        if !listenEvents {
            return "按键监听启动失败，请检查当前 App 的输入监控权限；\(detail)"
        }
        return "权限检查已通过，但监听启动失败：\(detail)"
    }
}
