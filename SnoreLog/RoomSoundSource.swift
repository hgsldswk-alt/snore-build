import Foundation

enum RoomSoundSource {
    static let rate = 16_000.0

    static func make(from clips: [URL]) -> (audio: Data, usesRecording: Bool) {
        for url in clips {
            if let samples = LocalAudioSamples.read(url, rate: rate),
               let excerpt = excerpt(from: samples) {
                return (wav(loop(excerpt)), true)
            }
        }
        let reference = (0..<Int(rate * RoomReading.period / 2)).map { index -> Float in
            let time = Double(index) / rate
            let phase = 2 * Double.pi * (112 * time + 0.9 * sin(time * 5))
            let modulation = 0.78 + 0.22 * sin(time * 11)
            return Float(modulation * (sin(phase) + 0.46 * sin(2 * phase) + 0.22 * sin(5 * phase)))
        }
        return (wav(loop(reference)), false)
    }

    private static func excerpt(from samples: [Float]) -> [Float]? {
        let length = Int(rate * RoomReading.period / 2)
        guard samples.count >= Int(rate * 0.25), samples.allSatisfy(\.isFinite) else { return nil }
        if samples.count < length {
            guard AcousticSpectrum.meanSquare(samples[...]) >= 1e-7 else { return nil }
            return (0..<length).map { index in
                let phase = index % samples.count
                let edge = min(phase, samples.count - 1 - phase)
                return samples[phase] * min(1, Float(edge) / 160)
            }
        }
        let offsets = Array(stride(from: 0, through: samples.count - length, by: Int(rate / 5))) + [samples.count - length]
        let best = offsets.max {
            AcousticSpectrum.meanSquare(samples[$0..<($0 + length)]) <
            AcousticSpectrum.meanSquare(samples[$1..<($1 + length)])
        } ?? 0
        let excerpt = samples[best..<(best + length)]
        return AcousticSpectrum.meanSquare(excerpt) >= 1e-7 ? Array(excerpt) : nil
    }

    private static func loop(_ excerpt: [Float]) -> [Float] {
        let square = AcousticSpectrum.meanSquare(excerpt[...])
        let peak = excerpt.map { abs($0) }.max() ?? 0
        let gain = Float(min(0.75 / Double(max(0.0001, peak)), 0.20 / sqrt(max(1e-8, square))))
        let tapered = excerpt.enumerated().map { index, sample in
            let edge = min(index, excerpt.count - 1 - index)
            return sample * gain * min(1, Float(edge) / 320)
        }
        return tapered + [Float](repeating: 0, count: excerpt.count)
    }

    private static func wav(_ samples: [Float]) -> Data {
        var result = Data()
        func tag(_ text: String) { result.append(contentsOf: text.utf8) }
        func integer<T: FixedWidthInteger>(_ value: T) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { result.append(contentsOf: $0) }
        }
        tag("RIFF"); integer(UInt32(36 + samples.count * 2)); tag("WAVE")
        tag("fmt "); integer(UInt32(16)); integer(UInt16(1)); integer(UInt16(1))
        integer(UInt32(rate)); integer(UInt32(rate * 2)); integer(UInt16(2)); integer(UInt16(16))
        tag("data"); integer(UInt32(samples.count * 2))
        for sample in samples { integer(Int16((sample * Float(Int16.max)).rounded())) }
        return result
    }
}
