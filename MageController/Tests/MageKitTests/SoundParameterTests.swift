// [INPUT]: Official MAGE codec examples and injected device replies.
// [OUTPUT]: Parameter bounds, readback, preset races, and transport boundary regressions.
// [POS]: Hardware-free tests; no device report is sent.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import XCTest
@testable import MageKit

final class SoundParameterTests: XCTestCase {
    func testOfficialPresetCatalogIncludesBothUserBanks() throws {
        XCTAssertEqual(SoundPreset.all.count, 18)
        XCTAssertEqual(Set(SoundPreset.all.map(\.id)).count, 18)
        XCTAssertEqual(SoundPreset.all.filter(\.custom).count, 6)
        XCTAssertEqual(try SoundCodec.preset([1, 0xA2]), 418)
        XCTAssertThrowsError(try SoundCodec.preset([2, 0]))
        XCTAssertThrowsError(try SoundCodec.preset([0, 0, 0]))
    }
    func testUnknownAndMalformedPresetDoesNotBecomeGameMode() {
        XCTAssertTrue(MageProtocol.isGamePreset(418))
        XCTAssertFalse(MageProtocol.isGamePreset(512))
        XCTAssertNil(MageProtocol.peqPresetValue([1, 1, 0]))
    }
    func testPEQSignedBigEndianFormat() throws {
        let bytes: [UInt8] = [2, 0xFF, 0x88, 0x03, 0xE8, 0x00, 0x46, 0]
        let band = try SoundBand.decode(bytes, index: 2)
        XCTAssertEqual(band.gain, -12)
        XCTAssertEqual(band.frequency, 1000)
        XCTAssertEqual(band.q, 0.7)
        XCTAssertEqual(try band.payload(), bytes)
        XCTAssertThrowsError(try SoundBand.decode(bytes, index: 1))
        XCTAssertThrowsError(try SoundBand.decode(Array(bytes.dropLast()), index: 2))
    }
    func testUnsafeNumbersAndUnsupportedFilterCannotEncode() throws {
        var band = SoundSnapshot.preview.bands[0]
        for value in [Double.nan, .infinity, -24.1, 12.1] {
            band.gain = value
            XCTAssertThrowsError(try band.payload())
        }
        band.gain = 0; band.filter = 2
        XCTAssertThrowsError(try band.payload())
        for field in SoundScalar.allCases {
            XCTAssertThrowsError(try field.payload(.nan))
            XCTAssertThrowsError(try field.payload(field.range.upperBound + 1))
            XCTAssertThrowsError(try field.decode([]))
        }
        XCTAssertEqual(try SoundScalar.globalGain.payload(-24), [0xFF, 0x10])
        XCTAssertEqual(try SoundScalar.globalGain.decode([0xFF, 0x10]), -24)
    }
    func testChangedPresetPreventsAllWrites() {
        var writes = 0
        XCTAssertThrowsError(try SoundEdit.scalar(.spatial, 4).perform(previous: .preview) { _, _, set in
            if set { writes += 1 }
            return [240]
        })
        XCTAssertEqual(writes, 0)
    }
    func testFactoryBandsCannotBeOverwritten() {
        var state = SoundSnapshot.preview
        state.preset = 0
        var writes = 0
        XCTAssertThrowsError(try SoundEdit.band(state.bands[0]).perform(previous: state) { _, _, set in
            if set { writes += 1 }
            return [0]
        })
        XCTAssertEqual(writes, 0)
    }
    func testSetEchoIsInsufficientWithoutMatchingReadback() {
        XCTAssertThrowsError(try SoundEdit.scalar(.spatial, 4).perform(previous: .preview) { cmd, _, set in
            if cmd == .peqPre { return [160] }
            return set ? [4] : [3]
        })
    }
    func testScalarUsesExplicitReadbackAndChecksPresetAgain() throws {
        var calls: [(MageProtocol.Cmd, Bool)] = []
        let result = try SoundEdit.scalar(.spatial, 4).perform(previous: .preview) { cmd, _, set in
            calls.append((cmd, set))
            return cmd == .peqPre ? [160] : [4]
        }
        XCTAssertEqual(result.scalars[.spatial], 4)
        XCTAssertEqual(calls.map(\.0), [.peqPre, .gain3d, .gain3d, .peqPre])
        XCTAssertEqual(calls.map(\.1), [false, true, false, false])
    }
    func testSoundTransportRejectsUnsafeCommandsAndReadOnlyWrites() {
        var writes = 0
        let channel = VendorChannel(testWrite: { _ in writes += 1 }, testClose: {})
        for command: MageProtocol.Cmd in [.resetFactory, .rebootDevice, .channel71Switch, .channel71Config] {
            XCTAssertThrowsError(try channel.sendSound(cmd: command, payload: [0], set: true))
        }
        XCTAssertThrowsError(try channel.sendSound(cmd: .gain3d, payload: [11], set: true))
        let diagnostic = VendorChannel(testWrite: { _ in writes += 1 }, testClose: {}, readOnly: true)
        XCTAssertThrowsError(try diagnostic.sendSound(cmd: .gain3d, payload: [4], set: true))
        XCTAssertEqual(writes, 0)
    }
    func testLateSetEchoCannotFulfillParameterGET() {
        let router = VendorResponseRouter()
        router.activate(generation: 1)
        var replies = 0
        router.install(.init(generation: 1, sequence: 2, cmd: 53, expectedHead: MageProtocol.getHead) { _ in replies += 1 })
        router.route(cmd: 53, payload: [4], generation: 1, head: MageProtocol.setHead)
        XCTAssertEqual(replies, 0)
        router.route(cmd: 53, payload: [4], generation: 1, head: MageProtocol.getHead)
        XCTAssertEqual(replies, 1)
    }
}
