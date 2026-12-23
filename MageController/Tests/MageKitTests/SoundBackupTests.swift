// [INPUT]: Simulated MAGE USER slot snapshots and HID responses.
// [OUTPUT]: Restore tests for scopes, diffs, and confirmation failures.
// [POS]: Exercises the production restore logic without hardware.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import Foundation
import XCTest
@testable import MageKit

final class SoundBackupTests: XCTestCase {
    func testRestoreChangesOnlyDifferingParametersAndConfirmsReadback() throws {
        let saved = try SoundBackup(snapshot: .preview)
        let fixture = Device()
        fixture.gain = [0xFF, 0xEC]
        fixture.bands[4][2] = 12
        let confirmed = try saved.restore(send: fixture.send)
        XCTAssertEqual(fixture.writes, [.globalGain, .peqParams])
        XCTAssertEqual(try SoundBackup(snapshot: confirmed), saved)
        fixture.writes.removeAll()
        _ = try saved.restore(send: fixture.send)
        XCTAssertTrue(fixture.writes.isEmpty)
    }

    func testDifferentSlotAndSurroundOffCannotWrite() throws {
        let saved = try SoundBackup(snapshot: .preview)
        let fixture = Device()
        fixture.preset = [1, 0xA0]
        XCTAssertThrowsError(try saved.restore(send: fixture.send))
        XCTAssertTrue(fixture.writes.isEmpty)
        fixture.preset = [160]
        fixture.reverb = [3]
        XCTAssertThrowsError(try saved.restore(send: fixture.send)) {
            guard case SoundParameterError.effectsRequireSurround = $0 else { return XCTFail("Unexpected error: \($0)") }
        }
        XCTAssertTrue(fixture.writes.isEmpty)
    }

    func testRequiresACompleteUserSlotAndRestoresFromEncodedBackup() throws {
        var snapshot = SoundSnapshot.preview
        snapshot.preset = 416
        let backup = try SoundBackup(snapshot: snapshot)
        let data = try JSONEncoder().encode(backup)
        XCTAssertEqual(try JSONDecoder().decode(SoundBackup.self, from: data), backup)
        snapshot.bands.removeLast()
        XCTAssertThrowsError(try SoundBackup(snapshot: snapshot))
        snapshot = .preview
        snapshot.preset = 0
        XCTAssertThrowsError(try SoundBackup(snapshot: snapshot))
    }

    func testBackupIsReadOnlyAndFailedWriteIsNeverReportedAsConfirmed() throws {
        let fixture = Device()
        let snapshot = try SoundEdit.backup.perform(previous: .preview, send: fixture.send)
        XCTAssertTrue(fixture.writes.isEmpty)
        let backup = try SoundBackup(snapshot: snapshot)
        fixture.gain = [0, 30]
        fixture.acceptWrites = false
        XCTAssertThrowsError(try backup.restore(send: fixture.send))
        XCTAssertEqual(fixture.writes, [.globalGain])
    }

    private final class Device {
        var preset: [UInt8] = [160]
        var gain: [UInt8] = [0, 0]
        var reverb: [UInt8] = [0]
        var bands = SoundSnapshot.preview.bands.map { try! $0.payload() }
        var writes: [MageProtocol.Cmd] = []
        var acceptWrites = true

        func send(_ command: MageProtocol.Cmd, _ payload: [UInt8], _ set: Bool) throws -> [UInt8] {
            if set {
                writes.append(command)
                guard acceptWrites else { return [] }
                switch command {
                case .globalGain: gain = payload
                case .peqParams: bands[Int(payload[0])] = payload
                default: XCTFail("Unexpected write: \(command)")
                }
                return []
            }
            switch command {
            case .peqPre: return preset
            case .globalGain: return gain
            case .gain3d, .channel71Switch: return [0]
            case .reverbLevel: return reverb
            case .micVol: return [80]
            case .peqParams: return bands[Int(payload[0])]
            case .channel71Config: return []
            default:
                XCTFail("Unexpected read: \(command)")
                return []
            }
        }
    }
}
