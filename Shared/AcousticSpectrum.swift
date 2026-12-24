import Accelerate
import Foundation

final class AcousticSpectrum {
    private let logSize: vDSP_Length
    private let setup: FFTSetup
    private let window: [Float]
    let size: Int

    init?(logSize: Int) {
        let length = vDSP_Length(logSize)
        let count = 1 << logSize
        guard let setup = vDSP_create_fftsetup(length, FFTRadix(kFFTRadix2)) else { return nil }
        self.logSize = length
        size = count
        self.setup = setup
        var window = [Float](repeating: 0, count: count)
        vDSP_hann_window(&window, vDSP_Length(count), Int32(vDSP_HANN_NORM))
        self.window = window
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    func power(_ frame: ArraySlice<Float>) -> [Float] {
        precondition(frame.count == size)
        var real = [Float](repeating: 0, count: size)
        var imaginary = real
        let binCount = size / 2
        var power = [Float](repeating: 0, count: binCount)
        frame.withUnsafeBufferPointer { input in
            vDSP_vmul(input.baseAddress!, 1, window, 1, &real, 1, vDSP_Length(size))
        }
        real.withUnsafeMutableBufferPointer { real in
            imaginary.withUnsafeMutableBufferPointer { imaginary in
                var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                vDSP_fft_zip(setup, &split, 1, logSize, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(binCount))
            }
        }
        return power
    }

    static func meanSquare(_ frame: ArraySlice<Float>) -> Double {
        guard !frame.isEmpty else { return 0 }
        var result: Float = 0
        frame.withUnsafeBufferPointer { samples in
            vDSP_measqv(samples.baseAddress!, 1, &result, vDSP_Length(samples.count))
        }
        return Double(result)
    }
}
