import Foundation

enum RoomCheckIssue: Error, Equatable {
    case permission, input, clipped, noise, unstable, unavailable, keepSourceFixed
}

struct RoomReading: Equatable, Sendable {
    let power: Double
    let variation: Double
    let bands: [Double]
    static let period = 2.4
    static let duration = 12.0

    static func decibels(_ power: Double) -> Double { 10 * log10(max(1e-18, power)) }

    static func analyze(_ samples: [Float], rate: Double) throws -> RoomReading {
        let windowsPerCycle = 20
        let cycles = Int((duration / period).rounded())
        guard rate.isFinite, rate >= 32_000, rate <= 192_000,
              let spectrum = AcousticSpectrum(logSize: 11) else { throw RoomCheckIssue.input }
        let windowLength = Int((rate * period / Double(windowsPerCycle)).rounded())
        guard samples.count >= windowLength * windowsPerCycle * cycles else { throw RoomCheckIssue.input }
        guard samples.allSatisfy({ $0.isFinite && abs($0) < 0.99 }) else { throw RoomCheckIssue.clipped }
        let edgeHz: [Double] = [65, 250, 1000, 4500]
        let binScale = Double(spectrum.size) / rate
        let edges: [Int] = edgeHz.map { (hz: Double) -> Int in Int(ceil(hz * binScale)) }
        let power: [[Double]] = (0..<(cycles * windowsPerCycle)).map { (index: Int) -> [Double] in
            let start = index * windowLength
            let first = spectrum.power(samples[start..<(start + spectrum.size)])
            let offset = start + windowLength - spectrum.size
            let last = spectrum.power(samples[offset..<(offset + spectrum.size)])
            return zip(edges, edges.dropFirst()).map { (low: Int, high: Int) -> Double in
                var sum = 0.0
                for bin in low..<high { sum += Double(first[bin]) + Double(last[bin]) }
                return sum / 2
            }
        }
        let totals = power.map { $0.reduce(0, +) }
        func indices(_ phase: Int, in range: Range<Int>) -> [Int] {
            range.flatMap { cycle in (2..<8).map { cycle * windowsPerCycle + ($0 + phase) % windowsPerCycle } }
        }
        guard let phase = (0..<windowsPerCycle).max(by: { first, second in
            median(indices(first, in: 0..<cycles).map { totals[$0] }) <
            median(indices(second, in: 0..<cycles).map { totals[$0] })
        }) else { throw RoomCheckIssue.noise }
        let quiet = (phase + windowsPerCycle / 2) % windowsPerCycle
        var readings: [Double] = []
        var measuredBands: [[Double]] = []
        for cycle in 0..<cycles {
            let on = indices(phase, in: cycle..<(cycle + 1))
            let off = indices(quiet, in: cycle..<(cycle + 1))
            let active = median(on.map { totals[$0] })
            let background = median(off.map { totals[$0] })
            let signal = active - background
            guard signal > 0, decibels(signal) - decibels(background) >= 6 else { throw RoomCheckIssue.noise }
            readings.append(signal)
            measuredBands.append((0..<3).map { band in
                max(0, median(on.map { power[$0][band] }) - median(off.map { power[$0][band] }))
            })
        }
        let variation = decibels(readings.max()!) - decibels(readings.min()!)
        guard variation <= 3 else { throw RoomCheckIssue.unstable }
        return .init(power: median(readings), variation: variation,
                     bands: (0..<3).map { band in median(measuredBands.map { $0[band] }) })
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
    }
}

struct RoomComparison: Equatable {
    let a: RoomReading
    let b: RoomReading
    var difference: Double { RoomReading.decibels(b.power) - RoomReading.decibels(a.power) }
    var resolution: Double { max(2, max(a.variation, b.variation)) }
    var band: Int? { a.bands.indices.max { a.bands[$0] < a.bands[$1] } }
}
