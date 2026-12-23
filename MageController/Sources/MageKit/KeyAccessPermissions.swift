// [INPUT]: Non-prompting Accessibility and CoreGraphics permission snapshots
// [OUTPUT]: Permission diagnostics and precise retry guidance
// [POS]: Permission policy used by ControllerVM; it never requests OS permissions.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import IOKit

public struct KeyAccessPermissions: Equatable {
    public enum SettingsPane: String {
        case accessibility = "Privacy_Accessibility"
        case inputMonitoring = "Privacy_ListenEvent"

        public var buttonTitle: String {
            switch self {
            case .accessibility: "打开辅助功能设置…"
            case .inputMonitoring: "打开输入监控设置…"
            }
        }
    }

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

    public func diagnose(_ failure: KeyTapV2.StartFailure) -> (message: String, settingsPane: SettingsPane?) {
        switch failure {
        case .eventTap:
            if !reportsEventControlAccess {
                return ("当前 App 的辅助功能授权未生效。若升级后仍显示已勾选，请重新授权当前安装的 App，再退出重开。",
                        .accessibility)
            }
            if !listenEvents {
                return ("系统媒体事件监听未能启动。请检查当前 App 的输入监控权限。", .inputMonitoring)
            }
            return ("无法创建系统媒体事件监听，请退出 App 后重试。", nil)
        case .hidOpen(let code):
            let message = "无法打开 MAGE 按键接口（0x\(String(UInt32(bitPattern: code), radix: 16))）。"
            if !listenEvents && (code == kIOReturnNotPermitted || code == kIOReturnNotPrivileged) {
                return (message + "请检查当前 App 的输入监控权限。", .inputMonitoring)
            }
            return (message, nil)
        }
    }
}
