import Foundation
import SoundAnalysis

struct ClipReviewPreview: Sendable {
    enum Category: Sendable {
        case fan, speech, pet, other

        var title: String {
            switch self {
            case .fan: return L.t("风扇")
            case .speech: return L.t("说话")
            case .pet: return L.t("宠物")
            case .other: return L.t("其他")
            }
        }

        init(identifier: String) {
            switch identifier {
            case "fan", "electric_fan", "mechanical_fan", "ventilation_fan": self = .fan
            case "speech", "conversation", "whispering", "narration": self = .speech
            case "dog", "cat", "bark", "dog_bark", "dog_barking", "cat_meow", "meow", "purr": self = .pet
            default: self = .other
            }
        }
    }

    let envelope: [Double]
    let category: Category?

    static func load(_ url: URL) -> ClipReviewPreview? {
        guard let pcm = LocalAudioSamples.read(url, rate: SoundPrint.sampleRate, seconds: 30),
              !pcm.isEmpty else { return nil }
        let count = min(64, pcm.count)
        let envelope = (0..<count).map { index in
            let start = index * pcm.count / count
            let end = (index + 1) * pcm.count / count
            return sqrt(AcousticSpectrum.meanSquare(pcm[start..<end]))
        }
        let peak = max(1e-5, envelope.max() ?? 0)
        return ClipReviewPreview(envelope: envelope.map { $0 / peak }, category: classify(url))
    }

    private static func classify(_ url: URL) -> Category? {
        guard let analyzer = try? SNAudioFileAnalyzer(url: url),
              let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) else { return nil }
        let observer = ReviewClassificationObserver()
        do {
            try analyzer.add(request, withObserver: observer)
            analyzer.analyze()
            return observer.category
        } catch {
            return nil
        }
    }
}

private final class ReviewClassificationObserver: NSObject, SNResultsObserving {
    private let lock = NSLock()
    private var best: (identifier: String, confidence: Double)?
    private var failed = false

    var category: ClipReviewPreview.Category? {
        lock.lock()
        defer { lock.unlock() }
        guard !failed, let best else { return nil }
        return .init(identifier: best.identifier)
    }

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let result = result as? SNClassificationResult,
              let candidate = result.classifications.first,
              candidate.identifier != "silence", candidate.confidence >= 0.5 else { return }
        lock.lock()
        defer { lock.unlock() }
        if candidate.confidence > (best?.confidence ?? 0) {
            best = (candidate.identifier, candidate.confidence)
        }
    }

    func request(_ request: SNRequest, didFailWithError error: Error) {
        lock.lock()
        failed = true
        lock.unlock()
    }
}
