// [INPUT]: Official MAGE AA/0A parameter definitions and validated payloads.
// [OUTPUT]: Preset catalog, typed PEQ values, and bounded parameter codecs.
// [POS]: Pure protocol model shared by the editor and hardware-free tests.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import Foundation

public struct SoundPreset: Identifiable, Equatable, Sendable {
    public let id: UInt16
    public let name: String
    public let game: Bool
    public var custom: Bool { (160...162).contains(id) || (416...418).contains(id) }

    public static let all: [SoundPreset] = [
        SoundPreset(id: 0, name: "爵士", game: false),
        SoundPreset(id: 1, name: "流行", game: false),
        SoundPreset(id: 2, name: "摇滚", game: false),
        SoundPreset(id: 3, name: "舞曲", game: false),
        SoundPreset(id: 4, name: "节奏蓝调", game: false),
        SoundPreset(id: 5, name: "古典", game: false),
        SoundPreset(id: 6, name: "嘻哈", game: false),
        SoundPreset(id: 160, name: "USER 1", game: false),
        SoundPreset(id: 161, name: "USER 2", game: false),
        SoundPreset(id: 162, name: "USER 3", game: false),
        SoundPreset(id: 240, name: "关闭 EQ", game: false),
        SoundPreset(id: 257, name: "FPS · 射击", game: true),
        SoundPreset(id: 258, name: "ACT · 动作", game: true),
        SoundPreset(id: 259, name: "MOBA · 竞技", game: true),
        SoundPreset(id: 260, name: "MUG · 音游", game: true),
        SoundPreset(id: 416, name: "GAME USER 1", game: true),
        SoundPreset(id: 417, name: "GAME USER 2", game: true),
        SoundPreset(id: 418, name: "GAME USER 3", game: true),
    ]
}

public enum SoundParameterError: LocalizedError {
    case invalidPayload, outOfRange, presetChanged, unconfirmed, unavailable, effectsRequireSurround
    public var errorDescription: String? {
        switch self {
        case .invalidPayload: "设备参数格式不受支持，原始数据未改动"
        case .outOfRange: "参数超出 MAGE 支持范围"
        case .presetChanged: "设备预设已改变，请重新读取后再编辑"
        case .unconfirmed: "设备读回与请求不一致，设置未确认"
        case .unavailable: "参数尚未完整读取或当前预设不支持此操作"
        case .effectsRequireSurround: "备份中的 3D 或混响与当前值不同，请在 7.1 已开启时恢复"
        }
    }
}

public struct SoundBand: Equatable, Sendable, Identifiable, Codable {
    public var index: Int
    public var gain: Double
    public var frequency: Int
    public var q: Double
    public var filter: Int
    public var id: Int { index }
    public init(index: Int, gain: Double, frequency: Int, q: Double, filter: Int) {
        self.index = index; self.gain = gain; self.frequency = frequency; self.q = q; self.filter = filter
    }
    public static let filters: [(Int, String)] = [
        (0, "峰值"), (1, "低架"), (3, "带通"), (4, "低通"), (5, "高通"), (6, "全通")
    ]
    public func payload() throws -> [UInt8] {
        guard (0..<10).contains(index), gain.isFinite, (-24...12).contains(gain),
              (20...20000).contains(frequency), q.isFinite, (0.25...8).contains(q),
              Self.filters.contains(where: { $0.0 == filter }) else { throw SoundParameterError.outOfRange }
        return [UInt8(index)] + SoundCodec.signedGain(gain) + SoundCodec.word(frequency)
            + SoundCodec.word(Int((q * 100).rounded())) + [UInt8(filter)]
    }
    public static func decode(_ bytes: [UInt8], index: Int) throws -> Self {
        guard bytes.count == 8, Int(bytes[0]) == index else { throw SoundParameterError.invalidPayload }
        let band = Self(index: index, gain: try SoundCodec.gain(Array(bytes[1...2])),
                        frequency: SoundCodec.integer(bytes[3], bytes[4]),
                        q: Double(SoundCodec.integer(bytes[5], bytes[6])) / 100, filter: Int(bytes[7]))
        _ = try band.payload()
        return band
    }
}

public enum SoundScalar: String, CaseIterable, Identifiable, Sendable, Codable {
    case globalGain, spatial, reverb, microphone
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .globalGain: "全局增益"
        case .spatial: "3D 增益"
        case .reverb: "混响"
        case .microphone: "麦克风音量"
        }
    }
    public var range: ClosedRange<Double> {
        switch self {
        case .globalGain: -24...12
        case .spatial, .reverb: 0...10
        case .microphone: 0...100
        }
    }
    public var step: Double { self == .globalGain ? 0.1 : 1 }
    public var command: MageProtocol.Cmd {
        switch self {
        case .globalGain: .globalGain
        case .spatial: .gain3d
        case .reverb: .reverbLevel
        case .microphone: .micVol
        }
    }
    public func payload(_ value: Double) throws -> [UInt8] {
        guard value.isFinite, range.contains(value) else { throw SoundParameterError.outOfRange }
        return self == .globalGain ? SoundCodec.signedGain(value) : [UInt8(value.rounded())]
    }
    public func decode(_ bytes: [UInt8]) throws -> Double {
        let value: Double
        if self == .globalGain { value = try SoundCodec.gain(bytes) }
        else {
            guard bytes.count == 1 else { throw SoundParameterError.invalidPayload }
            value = Double(bytes[0])
        }
        guard range.contains(value) else { throw SoundParameterError.outOfRange }
        return value
    }
}

public enum SoundCodec {
    static func integer(_ high: UInt8, _ low: UInt8) -> Int { Int(high) << 8 | Int(low) }
    static func word(_ value: Int) -> [UInt8] { [UInt8((value >> 8) & 255), UInt8(value & 255)] }
    static func signedGain(_ value: Double) -> [UInt8] { word(Int((value * 10).rounded())) }
    static func gain(_ bytes: [UInt8]) throws -> Double {
        guard bytes.count == 2 else { throw SoundParameterError.invalidPayload }
        return Double(Int16(bitPattern: UInt16(integer(bytes[0], bytes[1])))) / 10
    }
    public static func preset(_ bytes: [UInt8]) throws -> UInt16 {
        guard (1...2).contains(bytes.count), let id = MageProtocol.peqPresetValue(bytes),
              SoundPreset.all.contains(where: { $0.id == id }) else { throw SoundParameterError.invalidPayload }
        return id
    }
}

public struct SoundSnapshot: Sendable {
    public var preset: UInt16?
    public var scalars: [SoundScalar: Double] = [:]
    public var bands: [SoundBand] = []
    public var angleBytes: [UInt8] = []
    public var issues: [String] = []
    public init() {}

    public static func load(send: (MageProtocol.Cmd, [UInt8]) throws -> [UInt8]) throws -> Self {
        var result = Self()
        result.preset = try SoundCodec.preset(send(.peqPre, []))
        for field in SoundScalar.allCases {
            // A timeout retires the channel. Stop instead of probing more commands on a dead session.
            let raw = try send(field.command, [])
            do { result.scalars[field] = try field.decode(raw) }
            catch { result.issues.append("\(field.title)：\(error.localizedDescription)") }
        }
        for index in 0..<(result.preset == 240 ? 0 : 10) {
            let raw = try send(.peqParams, [UInt8(index)])
            do { result.bands.append(try SoundBand.decode(raw, index: index)) }
            catch { result.issues.append("频段 \(index + 1)：\(error.localizedDescription)") }
        }
        result.angleBytes = try send(.channel71Config, [])
        guard try SoundCodec.preset(send(.peqPre, [])) == result.preset else {
            throw SoundParameterError.presetChanged
        }
        return result
    }

    public static var preview: Self {
        var value = Self()
        value.preset = 160
        value.scalars = [.globalGain: 0, .spatial: 0, .reverb: 0, .microphone: 80]
        value.bands = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000].enumerated().map {
            SoundBand(index: $0.offset, gain: 0, frequency: $0.element, q: 1, filter: 0)
        }
        return value
    }
}

public enum SoundEdit: Sendable {
    case refresh
    case preset(UInt16)
    case scalar(SoundScalar, Double)
    case band(SoundBand)
    case backup
    case restore(SoundBackup)

    public func perform(previous: SoundSnapshot,
                        send: (MageProtocol.Cmd, [UInt8], Bool) throws -> [UInt8]) throws -> SoundSnapshot {
        if case .refresh = self { return try SoundSnapshot.load { try send($0, $1, false) } }
        guard let expected = previous.preset else { throw SoundParameterError.unavailable }
        guard try SoundCodec.preset(send(.peqPre, [], false)) == expected else {
            throw SoundParameterError.presetChanged
        }
        var result = previous
        switch self {
        case .refresh: break
        case .backup:
            let fresh = try SoundSnapshot.load { try send($0, $1, false) }
            guard fresh.preset == expected else { throw SoundParameterError.presetChanged }
            _ = try SoundBackup(snapshot: fresh)
            return fresh
        case .restore(let backup):
            guard backup.preset == expected else { throw SoundParameterError.presetChanged }
            return try backup.restore(send: send)
        case .preset(let id):
            guard SoundPreset.all.contains(where: { $0.id == id }) else { throw SoundParameterError.outOfRange }
            _ = try send(.peqPre, MageProtocol.peqPresetBytes(id), true)
            guard try SoundCodec.preset(send(.peqPre, [], false)) == id else { throw SoundParameterError.unconfirmed }
            return try SoundSnapshot.load { try send($0, $1, false) }
        case .scalar(let field, let value):
            guard previous.scalars[field] != nil else { throw SoundParameterError.unavailable }
            let bytes = try field.payload(value)
            _ = try send(field.command, bytes, true)
            let actual = try field.decode(send(field.command, [], false))
            guard try field.payload(actual) == bytes else { throw SoundParameterError.unconfirmed }
            result.scalars[field] = actual
        case .band(let band):
            guard SoundPreset.all.contains(where: { $0.id == expected && $0.custom }),
                  let position = result.bands.firstIndex(where: { $0.index == band.index }) else {
                throw SoundParameterError.unavailable
            }
            let bytes = try band.payload()
            _ = try send(.peqParams, bytes, true)
            let actual = try SoundBand.decode(send(.peqParams, [UInt8(band.index)], false), index: band.index)
            guard try actual.payload() == bytes else { throw SoundParameterError.unconfirmed }
            result.bands[position] = actual
        }
        guard try SoundCodec.preset(send(.peqPre, [], false)) == expected else {
            throw SoundParameterError.presetChanged
        }
        return result
    }
}
