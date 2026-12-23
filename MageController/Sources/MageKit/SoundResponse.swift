// [INPUT]: The MAGE preset's PEQ bands and global gain.
// [OUTPUT]: A predicted magnitude response on a logarithmic frequency grid.
// [POS]: Plot math only. The official MAGE graph uses a 48 kHz reference.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import Foundation

public enum SoundResponse {
    private static let sampleRate = 48_000.0
    public static let frequencies = 20.0...20_000.0

    public static func frequency(at fraction: Double) -> Double {
        frequencies.lowerBound * pow(frequencies.upperBound / frequencies.lowerBound, fraction)
    }

    public static func fraction(at frequency: Double) -> Double {
        log(frequency / frequencies.lowerBound) / log(frequencies.upperBound / frequencies.lowerBound)
    }

    public static func curve(bands: [SoundBand], globalGain: Double, samples: Int = 301) -> [Double] {
        let filters = bands.map(Biquad.init)
        let count = max(2, samples)
        return (0..<count).map { index in
            let hz = frequency(at: Double(index) / Double(count - 1))
            return magnitude(filters: filters, globalGain: globalGain, at: hz)
        }
    }

    /// Exact composite response at one frequency. The graph handle uses this
    /// same calculation as the plotted curve so a control point cannot drift
    /// away from the rendered line.
    public static func response(bands: [SoundBand], globalGain: Double, at frequency: Double) -> Double {
        let filters = bands.map(Biquad.init)
        return magnitude(filters: filters, globalGain: globalGain, at: max(1, frequency))
    }

    /// Include each actual band center in the sampled path, even when it falls
    /// between logarithmic samples. Handles and the rendered line then coincide.
    public static func plotPoints(bands: [SoundBand], globalGain: Double, samples: Int = 301) -> [(frequency: Double, gain: Double)] {
        let filters = bands.map(Biquad.init)
        let count = max(2, samples)
        let grid = (0..<count).map { frequency(at: Double($0) / Double(count - 1)) }
        let centers = bands.map { Double($0.frequency) }.filter { frequencies.contains($0) }
        return Set(grid + centers).sorted().map { hz in
            (hz, magnitude(filters: filters, globalGain: globalGain, at: hz))
        }
    }

    /// Thin contour lines beneath the live response, fading toward the floor.
    public static func contours(bands: [SoundBand], globalGain: Double, samples: Int = 301, layers: Int = 26) -> [[Double]] {
        let filters = bands.map(Biquad.init)
        let count = max(2, samples)
        let floor = -24.0
        let points = (0..<count).map { index -> (Double, Double) in
            let hz = frequency(at: Double(index) / Double(count - 1))
            return (Double(index) / Double(count - 1), magnitude(filters: filters, globalGain: globalGain, at: hz))
        }
        return (1...max(1, layers)).map { layer in
            let t = Double(layer) / Double(layers + 1)
            return points.map { x, value in
                let fade = max(0, value - floor)
                let ripple = 0.12 * sin(x * 9 + t * 3) * sin(.pi * t)
                return value - fade * (t + ripple)
            }
        }
    }

    private static func magnitude(filters: [Biquad], globalGain: Double, at frequency: Double) -> Double {
        let angle = 2 * Double.pi * frequency / sampleRate
        let cos1 = cos(angle), sin1 = sin(angle), cos2 = cos(2 * angle), sin2 = sin(2 * angle)
        return filters.reduce(globalGain) { gain, filter in
            gain + filter.magnitude(cos1: cos1, sin1: sin1, cos2: cos2, sin2: sin2)
        }
    }

    private struct Biquad {
        let numerator: (Double, Double, Double)
        let denominator: (Double, Double, Double)

        init(_ band: SoundBand) {
            let angle = 2 * Double.pi * Double(band.frequency) / SoundResponse.sampleRate
            let cosine = cos(angle)
            let alpha = sin(angle) / (2 * band.q)
            let amp = pow(10, band.gain / 40)
            let feedback = (1 + alpha, -2 * cosine, 1 - alpha)
            switch band.filter {
            case 0:
                numerator = (1 + alpha * amp, -2 * cosine, 1 - alpha * amp)
                denominator = (1 + alpha / amp, -2 * cosine, 1 - alpha / amp)
            case 1:
                let shelf = 2 * sqrt(amp) * alpha
                let sum = amp + 1, difference = amp - 1
                numerator = (amp * (sum - difference * cosine + shelf),
                             2 * amp * (difference - sum * cosine), amp * (sum - difference * cosine - shelf))
                denominator = (sum + difference * cosine + shelf, -2 * (difference + sum * cosine),
                               sum + difference * cosine - shelf)
            case 3:
                numerator = (alpha, 0, -alpha)
                denominator = feedback
            case 4:
                let low = (1 - cosine) / 2
                numerator = (low, 2 * low, low)
                denominator = feedback
            case 5:
                let high = (1 + cosine) / 2
                numerator = (high, -2 * high, high)
                denominator = feedback
            case 6:
                numerator = (feedback.2, feedback.1, feedback.0)
                denominator = feedback
            default:
                numerator = (1, 0, 0)
                denominator = (1, 0, 0)
            }
        }

        func magnitude(cos1: Double, sin1: Double, cos2: Double, sin2: Double) -> Double {
            func power(_ coefficients: (Double, Double, Double)) -> Double {
                let real = coefficients.0 + coefficients.1 * cos1 + coefficients.2 * cos2
                let imaginary = coefficients.1 * sin1 + coefficients.2 * sin2
                return max(1e-30, real * real + imaginary * imaginary)
            }
            return 10 * log10(power(numerator) / power(denominator))
        }
    }
}
