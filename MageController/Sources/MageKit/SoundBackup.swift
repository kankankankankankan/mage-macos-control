// [INPUT]: Confirmed MAGE USER parameters and a preset-scoped device transport.
// [OUTPUT]: Codable backups and verified restoration of changed values.
// [POS]: Keeps Mac backups separate from the device's firmware storage.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import Foundation

public struct SoundBackup: Codable, Equatable, Sendable {
    public let preset: UInt16
    public let bands: [SoundBand]
    public let scalars: [SoundScalar: Double]

    public init(snapshot: SoundSnapshot) throws {
        guard let preset = snapshot.preset else { throw SoundParameterError.unavailable }
        self.preset = preset
        self.bands = snapshot.bands.sorted { $0.index < $1.index }
        self.scalars = snapshot.scalars
        try validate()
    }

    public func validate() throws {
        guard SoundPreset.all.contains(where: { $0.id == preset && $0.custom }),
              bands.map(\.index) == Array(0..<10),
              scalars.count == SoundScalar.allCases.count else { throw SoundParameterError.unavailable }
        for band in bands { _ = try band.payload() }
        for field in SoundScalar.allCases {
            guard let value = scalars[field] else { throw SoundParameterError.unavailable }
            _ = try field.payload(value)
        }
    }

    public func restore(send: (MageProtocol.Cmd, [UInt8], Bool) throws -> [UInt8]) throws -> SoundSnapshot {
        try validate()
        guard try SoundCodec.preset(send(.peqPre, [], false)) == preset else {
            throw SoundParameterError.presetChanged
        }
        var current = try SoundSnapshot.load { try send($0, $1, false) }
        guard current.preset == preset else { throw SoundParameterError.presetChanged }
        let original = try SoundBackup(snapshot: current)
        let effectsChanged = original.scalars[.spatial] != scalars[.spatial]
            || original.scalars[.reverb] != scalars[.reverb]
        if effectsChanged, try send(.channel71Switch, [], false) != [1] {
            throw SoundParameterError.effectsRequireSurround
        }
        for field in SoundScalar.allCases where original.scalars[field] != scalars[field] {
            guard let value = scalars[field] else { throw SoundParameterError.unavailable }
            current = try SoundEdit.scalar(field, value).perform(previous: current, send: send)
        }
        for (existing, saved) in zip(original.bands, bands) where existing != saved {
            current = try SoundEdit.band(saved).perform(previous: current, send: send)
        }
        guard original != self else { return current }
        let confirmed = try SoundSnapshot.load { try send($0, $1, false) }
        guard try SoundBackup(snapshot: confirmed) == self else { throw SoundParameterError.unconfirmed }
        return confirmed
    }
}
