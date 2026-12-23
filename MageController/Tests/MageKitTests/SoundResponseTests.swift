// [INPUT]: Known PEQ filter responses and the log-frequency coordinate mapping.
// [OUTPUT]: Numerical checks of the curve shown in the editor.
// [POS]: Hardware-free tests of the plotted DSP model.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import XCTest
@testable import MageKit

final class SoundResponseTests: XCTestCase {
    func testLogScaleRoundTripsBothEndsAndIntermediateFrequencies() {
        for hz in [20.0, 31, 250, 1_000, 9_200, 20_000] {
            XCTAssertEqual(SoundResponse.frequency(at: SoundResponse.fraction(at: hz)), hz, accuracy: 0.0001)
        }
        XCTAssertEqual(SoundResponse.fraction(at: 200), 1.0 / 3, accuracy: 0.0001)
    }

    func testPeakingFiltersSumWithGlobalGainAtTheirCenter() {
        let peak = SoundBand(index: 0, gain: 6, frequency: 200, q: 1, filter: 0)
        let curve = SoundResponse.curve(bands: [peak, peak], globalGain: -3, samples: 301)
        XCTAssertEqual(curve[100], 9, accuracy: 0.0001)
        XCTAssertLessThan(curve[0], -2.6)
        XCTAssertLessThan(curve[300], -2.9)
    }

    func testShelfPassAndAllPassHaveDistinctResponses() {
        let shelf = SoundBand(index: 0, gain: 6, frequency: 2_000, q: 0.71, filter: 1)
        let low = SoundBand(index: 0, gain: 0, frequency: 2_000, q: 0.71, filter: 4)
        let high = SoundBand(index: 0, gain: 0, frequency: 2_000, q: 0.71, filter: 5)
        let all = SoundBand(index: 0, gain: 0, frequency: 2_000, q: 0.71, filter: 6)
        let shelfCurve = SoundResponse.curve(bands: [shelf], globalGain: 0)
        XCTAssertEqual(shelfCurve[0], 6, accuracy: 0.002)
        XCTAssertEqual(shelfCurve[300], 0, accuracy: 0.002)
        XCTAssertLessThan(SoundResponse.curve(bands: [low], globalGain: 0)[300], -30)
        XCTAssertLessThan(SoundResponse.curve(bands: [high], globalGain: 0)[0], -70)
        for value in SoundResponse.curve(bands: [all], globalGain: 0) {
            XCTAssertEqual(value, 0, accuracy: 0.0001)
        }
    }

    func testPointResponseMatchesPlottedCurveAtBandCenter() {
        let bands = [
            SoundBand(index: 0, gain: -3.5, frequency: 32, q: 0.71, filter: 0),
            SoundBand(index: 1, gain: 4.0, frequency: 64, q: 0.71, filter: 0),
            SoundBand(index: 2, gain: -2.0, frequency: 125, q: 0.71, filter: 0),
        ]
        let globalGain = -6.0
        let filters = SoundResponse.curve(bands: bands, globalGain: globalGain, samples: 1_001)

        for band in bands {
            let fraction = SoundResponse.fraction(at: Double(band.frequency))
            let curveIndex = Int((fraction * Double(filters.count - 1)).rounded())
            let exact = SoundResponse.response(
                bands: bands,
                globalGain: globalGain,
                at: Double(band.frequency)
            )
            XCTAssertEqual(filters[curveIndex], exact, accuracy: 0.06)
        }
    }

    func testCurveSamplesUseExactPointResponseCalculation() {
        let bands = [
            SoundBand(index: 0, gain: 5.5, frequency: 250, q: 1.2, filter: 0),
            SoundBand(index: 1, gain: -4.0, frequency: 4_000, q: 0.8, filter: 1),
        ]
        let curve = SoundResponse.curve(bands: bands, globalGain: -3, samples: 31)
        for (index, value) in curve.enumerated() {
            let hz = SoundResponse.frequency(at: Double(index) / Double(curve.count - 1))
            XCTAssertEqual(
                value,
                SoundResponse.response(bands: bands, globalGain: -3, at: hz),
                accuracy: 0.000_000_1
            )
        }
    }
}
