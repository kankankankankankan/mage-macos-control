// Visual key identities shared by mapping rows and the device diagram.
// Keeps hover feedback independent from HID usages and saved bindings.
import SwiftUI
import MageKit

enum DeviceKey: String, CaseIterable {
    case left, right, up, down, menu, mic

    var diagramBounds: CGRect {
        switch self {
        case .left: CGRect(x: 71.4, y: 119.6, width: 50.6, height: 48.8)
        case .right: CGRect(x: 170.8, y: 119.6, width: 50.6, height: 48.8)
        case .up: CGRect(x: 122, y: 69, width: 48.8, height: 50.6)
        case .down: CGRect(x: 122, y: 168.4, width: 48.8, height: 50.6)
        case .menu: CGRect(x: 300, y: 88, width: 66.7, height: 66.7)
        case .mic: CGRect(x: 409.5, y: 142.9, width: 66.7, height: 66.7)
        }
    }

    var isRound: Bool { self == .menu || self == .mic }

    var systemSymbol: String? {
        switch self {
        case .left: "arrow.left"
        case .right: "arrow.right"
        case .up: "arrow.up"
        case .down: "arrow.down"
        case .mic: "mic.fill"
        case .menu: nil
        }
    }
}

enum KeyHoverStyle {
    static func tint(for scheme: ColorScheme) -> Color {
        Color(hex: scheme == .dark ? 0xD8C4A6 : 0x8E7150)
    }
}

extension DeviceKey {
    var title: String {
        switch self {
        case .left: return "左键"
        case .right: return "右键"
        case .up: return "上键"
        case .down: return "下键"
        case .menu: return "菜单键"
        case .mic: return "麦克风键"
        }
    }
    var caption: String {
        switch self {
        case .left: return "默认 音量 −"
        case .right: return "默认 音量 +"
        case .up: return "与菜单键同步"
        case .down: return "与菜单键同步"
        case .menu: return "与上、下键同步"
        case .mic: return ""
        }
    }
    var symbol: String {
        switch self {
        case .left: return "←"
        case .right: return "→"
        case .up: return "↑"
        case .down: return "↓"
        case .menu: return "M"
        case .mic: return ""
        }
    }
    var defaultAction: KeyAction {
        switch self {
        case .mic: return .keystroke(key: "f13", modifiers: [])
        default: return .block
        }
    }
}
