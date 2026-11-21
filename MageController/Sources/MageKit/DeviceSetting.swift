// MageProtocol 命令与设备状态响应。
// 单次开关请求、响应校验与轮询版本门禁。
// 界面共享的请求状态，不依赖 HID 或 SwiftUI。
import Foundation

public enum DeviceSetting: String, Sendable {
    case indicator, microphone, gameMode

    public var title: String {
        switch self {
        case .indicator: "指示灯"
        case .microphone: "麦克风"
        case .gameMode: "游戏模式"
        }
    }
}

public struct DeviceSettingOperation: Equatable, Sendable {
    public let id = UUID()
    public let setting: DeviceSetting
    public let target: Bool

    public enum Error: LocalizedError {
        case unconfirmed
        public var errorDescription: String? { "设备返回的状态与请求不一致" }
    }

    public func perform(
        send: (MageProtocol.Cmd, [UInt8], Bool) throws -> [UInt8]
    ) throws {
        let reply: [UInt8]
        if setting == .gameMode {
            let preset = target ? MageProtocol.peqPresetGame : MageProtocol.peqPresetHifi
            _ = try send(.peqPre, MageProtocol.peqPresetBytes(preset), true)
            reply = try send(.peqPre, [], false)
            guard MageProtocol.peqPresetValue(reply) == preset else { throw Error.unconfirmed }
        } else {
            let command: MageProtocol.Cmd = setting == .indicator ? .ledLight : .micSwitch
            reply = try send(command, [target ? 1 : 0], true)
            guard reply == [target ? 1 : 0] else { throw Error.unconfirmed }
        }
    }
}

public struct DeviceSettingState: Sendable {
    public private(set) var pending: DeviceSettingOperation?
    public private(set) var revision: UInt64 = 0

    public init() {}

    public func target(for setting: DeviceSetting) -> Bool? {
        pending?.setting == setting ? pending?.target : nil
    }

    public mutating func begin(_ setting: DeviceSetting, target: Bool) -> DeviceSettingOperation? {
        guard pending == nil else { return nil }
        let operation = DeviceSettingOperation(setting: setting, target: target)
        pending = operation
        revision &+= 1
        return operation
    }

    @discardableResult
    public mutating func finish(_ operation: DeviceSettingOperation) -> Bool {
        guard pending?.id == operation.id else { return false }
        pending = nil
        revision &+= 1
        return true
    }

    public mutating func invalidate() {
        pending = nil
        revision &+= 1
    }
}
