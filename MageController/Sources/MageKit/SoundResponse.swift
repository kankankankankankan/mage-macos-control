// [INPUT]: The MAGE preset's PEQ bands and global gain.
// [OUTPUT]: A predicted magnitude response on a logarithmic frequency grid.
// [POS]: Plot math only. The official MAGE graph uses a 48 kHz reference.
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
            let angle = 2 * Double.pi * hz / sampleRate
            let cos1 = cos(angle), sin1 = sin(angle), cos2 = cos(2 * angle), sin2 = sin(2 * angle)
            return filters.reduce(globalGain) { gain, filter in
                gain + filter.magnitude(cos1: cos1, sin1: sin1, cos2: cos2, sin2: sin2)
            }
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
