// [INPUT]: Validated USER slot snapshots and the Application Support directory.
// [OUTPUT]: An atomic local backup per music or game USER slot.
// [POS]: Local storage only. The device transport never reads these files directly.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import Foundation
import MageKit

struct SoundBackupStore {
    let directory: URL

    private func file(for preset: UInt16) -> URL {
        directory.appendingPathComponent("preset-\(preset).json")
    }

    func save(_ backup: SoundBackup) throws {
        try backup.validate()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(backup).write(to: file(for: backup.preset), options: .atomic)
    }

    func load(preset: UInt16) throws -> SoundBackup? {
        let data: Data
        do { data = try Data(contentsOf: file(for: preset)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        let backup = try JSONDecoder().decode(SoundBackup.self, from: data)
        guard backup.preset == preset else { throw SoundParameterError.presetChanged }
        try backup.validate()
        return backup
    }
}
