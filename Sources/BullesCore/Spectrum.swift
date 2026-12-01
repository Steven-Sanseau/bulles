import Accelerate
import Foundation

/// Turns a short piece of audio into a few frequency bands, for the live waveform.
public final class Spectrum {
    public let bandCount: Int

    private static let size = 1024
    private static let log2Size: vDSP_Length = 10
    private let setup: FFTSetup
    private let window: [Float]

    public init(bandCount: Int = 24) {
        self.bandCount = bandCount
        setup = vDSP_create_fftsetup(Self.log2Size, FFTRadix(kFFTRadix2))!
        var window = [Float](repeating: 0, count: Self.size)
        vDSP_hann_window(&window, vDSP_Length(Self.size), Int32(vDSP_HANN_NORM))
        self.window = window
    }

    deinit {
        vDSP_destroy_fftsetup(setup)
    }

    /// - Parameter samples: mono samples between -1 and 1; the last 1024 are used.
    /// - Returns: `bandCount` values from 0 (silence) to 1 (loud), from 100 Hz up to 6 kHz.
    public func bands(_ samples: UnsafePointer<Float>, count: Int, sampleRate: Double) -> [Float] {
        let size = Self.size
        let used = min(count, size)
        guard used > 0, sampleRate > 0 else { return [Float](repeating: 0, count: bandCount) }

        var input = [Float](repeating: 0, count: size)
        vDSP_vmul(samples + (count - used), 1, window, 1, &input, 1, vDSP_Length(used))

        var real = [Float](repeating: 0, count: size / 2)
        var imaginary = [Float](repeating: 0, count: size / 2)
        var power = [Float](repeating: 0, count: size / 2)
        real.withUnsafeMutableBufferPointer { realPointer in
            imaginary.withUnsafeMutableBufferPointer { imaginaryPointer in
                var split = DSPSplitComplex(realp: realPointer.baseAddress!, imagp: imaginaryPointer.baseAddress!)
                input.withUnsafeBufferPointer { inputPointer in
                    inputPointer.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: size / 2) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(size / 2))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, Self.log2Size, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(size / 2))
            }
        }

        // With this window, a full-scale sine gives a power of size² in its bin.
        let fullScale = Float(size * size)
        let binWidth = sampleRate / Double(size)
        var result = [Float](repeating: 0, count: bandCount)
        for band in 0..<bandCount {
            let low = 100 * pow(60, Double(band) / Double(bandCount))
            let high = 100 * pow(60, Double(band + 1) / Double(bandCount))
            let first = min(max(1, Int(low / binWidth)), size / 2 - 1)
            let last = min(max(first + 1, Int(high / binWidth)), size / 2)
            let peak = power[first..<last].max() ?? 0
            // Speech has less energy in the high bands: lift them a little so that they stay visible.
            let decibels = 10 * log10(peak / fullScale + 1e-12) + Float(band) * 0.6
            result[band] = min(max((decibels + 62) / 40, 0), 1)
        }
        return result
    }
}
