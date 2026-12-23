// [INPUT]: Equalizer graph geometry and realistic SoundBand values.
// [OUTPUT]: Regression coverage for stable drag translation and edge clamping.
// [POS]: Hardware-free layout tests; no device writes or SwiftUI event synthesis.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import XCTest
import MageKit
@testable import MageControllerApp

final class EqualizerLayoutTests: XCTestCase {
    private let plot = EqualizerLayout.plot(in: CGSize(width: 600, height: 204))

    func testZeroTranslationKeepsFrequencyAndGainStable() {
        let origin = SoundBand(index: 1, gain: -3.5, frequency: 1_000, q: 1, filter: 0)
        let result = EqualizerLayout.band(
            from: origin,
            translation: .zero,
            in: plot,
            usesGain: true
        )
        XCTAssertEqual(result, origin)
    }

    func testDragChangesOnlyGainAndKeepsFrequencyFixed() {
        let origin = SoundBand(index: 1, gain: 0, frequency: 1_000, q: 1, filter: 0)
        let result = EqualizerLayout.band(
            from: origin,
            translation: CGSize(width: plot.width * 0.25, height: -plot.height / 4),
            in: plot,
            usesGain: true
        )
        XCTAssertEqual(result.frequency, origin.frequency)
        XCTAssertEqual(result.gain, 9.0, accuracy: 0.11)
    }

    func testDragClampsAtFrequencyAndGainEdges() {
        let origin = SoundBand(index: 4, gain: 0, frequency: 500, q: 1, filter: 0)
        let high = EqualizerLayout.band(
            from: origin,
            translation: CGSize(width: plot.width * 10, height: -plot.height * 10),
            in: plot,
            usesGain: true
        )
        XCTAssertEqual(high.frequency, origin.frequency)
        XCTAssertEqual(high.gain, 12)

        let low = EqualizerLayout.band(
            from: origin,
            translation: CGSize(width: -plot.width * 10, height: plot.height * 10),
            in: plot,
            usesGain: true
        )
        XCTAssertEqual(low.frequency, origin.frequency)
        XCTAssertEqual(low.gain, -24)
    }

    func testFilterWithoutGainOnlyMovesFrequency() {
        let origin = SoundBand(index: 3, gain: 6, frequency: 250, q: 1, filter: 5)
        let result = EqualizerLayout.band(
            from: origin,
            translation: CGSize(width: plot.width / 4, height: -plot.height / 2),
            in: plot,
            usesGain: EqualizerLayout.usesGain(origin)
        )
        XCTAssertEqual(result.frequency, origin.frequency)
        XCTAssertEqual(result.gain, origin.gain)
    }

    func testBandButtonsUseTheSameColumnsAsGraphPoints() {
        let frequencies = [32, 64, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]
        for hz in frequencies {
            XCTAssertEqual(
                EqualizerLayout.columnX(for: hz, in: plot),
                plot.minX + plot.width * SoundResponse.fraction(at: Double(hz)),
                accuracy: 0.000_1
            )
        }
    }

    func testBandButtonsFitBetweenAdjacentFrequencyPoints() {
        for width in [577.0, 777.0, 1_470.0] {
            let plot = EqualizerLayout.plot(in: CGSize(width: width, height: 204))
            let spacing = EqualizerLayout.columnX(for: 64, in: plot)
                - EqualizerLayout.columnX(for: 32, in: plot)
            let buttonWidth = EqualizerLayout.bandButtonWidth(in: plot)
            XCTAssertLessThan(buttonWidth, spacing)
            XCTAssertGreaterThanOrEqual(
                EqualizerLayout.columnX(for: 32, in: plot) - buttonWidth / 2,
                0
            )
            XCTAssertLessThanOrEqual(
                EqualizerLayout.columnX(for: 16_000, in: plot) + buttonWidth / 2,
                width
            )
        }
    }

    func testFlatResponseAndZeroGridShareExactlyTheSameHeight() {
        let snapshot = SoundSnapshot.preview
        let bands = snapshot.bands
        let points = SoundResponse.plotPoints(bands: bands, globalGain: 0)
        let zeroY = EqualizerLayout.y(for: 0, in: plot)
        XCTAssertEqual(zeroY, plot.minY + plot.height / 3, accuracy: 0.000_001)
        for band in bands {
            let point = points.first { $0.frequency == Double(band.frequency) }
            XCTAssertNotNil(point)
            let response = SoundResponse.response(bands: bands, globalGain: 0, at: Double(band.frequency))
            XCTAssertEqual(response, 0, accuracy: 0.000_001)
            XCTAssertEqual(EqualizerLayout.y(for: response, in: plot), zeroY, accuracy: 0.000_001)
            XCTAssertEqual(EqualizerLayout.responseLabel(response), "0.0 dB")
        }
        XCTAssertEqual(EqualizerLayout.responseLabel(-0.000_001), "0.0 dB")
    }

    func testZeroBandGainDoesNotHideGlobalGain() {
        let bands = SoundSnapshot.preview.bands
        let response = SoundResponse.response(bands: bands, globalGain: -6, at: 32)
        XCTAssertEqual(response, -6, accuracy: 0.000_001)
        XCTAssertEqual(EqualizerLayout.y(for: response, in: plot), plot.midY, accuracy: 0.000_001)
        XCTAssertEqual(EqualizerLayout.responseLabel(response), "-6.0 dB")
    }

    func testContourLayersStayBelowTheirResponseAndAboveTheFloor() {
        let bands = SoundSnapshot.preview.bands
        let curves = SoundResponse.contours(bands: bands, globalGain: 0, samples: 31, layers: 8)
        XCTAssertEqual(curves.count, 8)
        for (offset, layer) in curves.enumerated() {
            XCTAssertEqual(layer.count, 31)
            let t = Double(offset + 1) / 9
            for (index, value) in layer.enumerated() {
                XCTAssertGreaterThan(value, -24.000_001)
                XCTAssertLessThanOrEqual(value, 0.000_001)
                let y = EqualizerLayout.contourY(response: 0, layer: Double(offset + 1),
                                                 xFraction: Double(index) / 30,
                                                 layers: 8, plot: plot)
                XCTAssertGreaterThanOrEqual(y, EqualizerLayout.y(for: 0, in: plot))
                XCTAssertLessThanOrEqual(y, plot.maxY + 0.000_001)
                XCTAssertLessThan(value, -24 * t * 0.6 + 0.000_001)
            }
        }
    }

    func testDisconnectedInputHasNoFabricatedContours() {
        XCTAssertNil(EqualizerLayout.contours([], globalGain: 0))
    }
}
