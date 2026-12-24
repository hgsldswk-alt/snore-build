import Accelerate
import Foundation

struct ReviewClipID: Codable, Hashable, Sendable {
    let nightID: UUID
    let clipID: UUID
}

struct SoundReviewEdit: Codable, Equatable {
    let profileID: UUID?
    var clips: Set<ReviewClipID>
}

struct ReviewGroup: Identifiable, Sendable {
    let clips: [ReviewClipID]
    var id: [ReviewClipID] { clips }
    var nightCount: Int { Set(clips.map(\.nightID)).count }

    var representatives: [ReviewClipID] {
        var heard = Set<UUID>()
        let acrossNights = clips.filter { heard.insert($0.nightID).inserted }
        return Array((acrossNights + clips.filter { !acrossNights.contains($0) }).prefix(3))
    }
}

struct SoundPrint {
    static let sampleRate = 8_000.0
    private let spectrum: [Float]
    private let cepstrum: [Float]
    private let shapeVariation: Float
    private let dutyCycle: Float
    private let modulation: Float
    private let duration: Double

    init?(samples: [Float], analyzer: AcousticSpectrum) {
        let size = analyzer.size
        guard samples.count >= Int(Self.sampleRate / 2), samples.allSatisfy(\.isFinite) else { return nil }
        let melWeights = Self.melWeights(size: size)
        let frames = stride(from: 0, through: samples.count - size, by: size).map { start in
            samples[start..<(start + size)]
        }
        let envelope = frames.map(AcousticSpectrum.meanSquare)
        let sorted = envelope.sorted()
        let upper = sorted[sorted.count * 9 / 10]
        guard upper >= 1e-7 else { return nil }
        let active = envelope.indices.filter { envelope[$0] >= upper * 0.12 }
        guard active.count >= 6 else { return nil }
        var sum = [Float](repeating: 0, count: melWeights.count)
        var logarithms = sum
        var squares = sum
        for index in active {
            let power = analyzer.power(frames[index])
            let bands = melWeights.map { filter in filter.reduce(Float.zero) { $0 + power[$1.bin] * $1.weight } }
            let total = max(1e-12, bands.reduce(0, +))
            for position in bands.indices {
                let fraction = bands[position] / total
                let logEnergy = log10(max(0.0001, fraction))
                sum[position] += fraction
                logarithms[position] += logEnergy
                squares[position] += logEnergy * logEnergy
            }
        }
        let count = Float(active.count)
        spectrum = sum.map { $0 / count }
        let means = logarithms.map { $0 / count }
        cepstrum = (1...8).map { coefficient in
            means.enumerated().reduce(Float.zero) { result, band in
                let phase = Float.pi * Float(coefficient) * (Float(band.offset) + 0.5) / Float(means.count)
                return result + band.element * cos(phase) / Float(means.count)
            }
        }
        shapeVariation = sqrt(means.indices.reduce(Float.zero) { value, index in
            value + max(0, squares[index] / count - means[index] * means[index])
        } / Float(means.count))
        let relative = envelope.map { Float(min(1, sqrt($0 / upper))) }
        let shifts = 1...min(10, relative.count - 1)
        modulation = shifts.reduce(Float.zero) { value, lag in
            let differences = zip(relative, relative.dropFirst(lag)).map { abs($0.0 - $0.1) }
            return value + differences.reduce(0, +) / Float(differences.count)
        } / Float(shifts.count)
        dutyCycle = count / Float(frames.count)
        duration = Double(samples.count) / Self.sampleRate
    }

    func similarity(to other: SoundPrint) -> Float {
        guard max(duration, other.duration) / min(duration, other.duration) <= 3,
              abs(dutyCycle - other.dutyCycle) <= 0.22,
              abs(shapeVariation - other.shapeVariation) <= 0.35,
              abs(modulation - other.modulation) <= 0.16 else { return 0 }
        let distance = zip(spectrum, other.spectrum).reduce(Float.zero) { $0 + abs($1.0 - $1.1) }
        let bins = vDSP_Length(cepstrum.count)
        var dot: Float = 0, lhsPower: Float = 0, rhsPower: Float = 0
        vDSP_dotpr(cepstrum, 1, other.cepstrum, 1, &dot, bins)
        vDSP_svesq(cepstrum, 1, &lhsPower, bins)
        vDSP_svesq(other.cepstrum, 1, &rhsPower, bins)
        let cosine = dot / max(1e-6, sqrt(lhsPower * rhsPower))
        return min(cosine, 1 - distance / 2)
    }

    private static func melWeights(size: Int) -> [[(bin: Int, weight: Float)]] {
        func mel(_ hz: Double) -> Double { 2595 * log10(1 + hz / 700) }
        let low = mel(65), high = mel(3800)
        let count = 20
        return (1...count).map { band in
            let spacing = (high - low) / Double(count + 1)
            let center = low + spacing * Double(band)
            return (1..<(size / 2)).compactMap { bin in
                let position = mel(Double(bin) * sampleRate / Double(size))
                let weight = 1 - abs(position - center) / spacing
                return weight > 0 ? (bin, Float(weight)) : nil
            }
        }
    }
}

enum SoundReview {
    struct Candidate {
        let id: ReviewClipID
        let day: String
        let features: SoundPrint
    }

    static func groups(_ candidates: [Candidate]) -> [ReviewGroup] {
        var clusters: [[Candidate]] = []
        for candidate in candidates {
            var best: (index: Int, similarity: Float)?
            for index in clusters.indices {
                let minimum = clusters[index].map { $0.features.similarity(to: candidate.features) }.min() ?? 0
                if minimum >= 0.9 && minimum > (best?.similarity ?? 0) { best = (index, minimum) }
            }
            if let best { clusters[best.index].append(candidate) }
            else { clusters.append([candidate]) }
        }
        return clusters.filter { Set($0.map(\.day)).count >= 2 }
            .map { ReviewGroup(clips: $0.map(\.id)) }
            .sorted { ($0.nightCount, $0.clips.count) > ($1.nightCount, $1.clips.count) }
    }

    static func applying(_ ids: Set<ReviewClipID>, excluded: Bool, to night: Night) -> Night {
        var revised = night
        for index in revised.clips.indices {
            let id = ReviewClipID(nightID: night.id, clipID: revised.clips[index].id)
            if ids.contains(id) { revised.clips[index].notMe = excluded }
        }
        revised.notMeCount = revised.exclusions.count
        return revised
    }
}
