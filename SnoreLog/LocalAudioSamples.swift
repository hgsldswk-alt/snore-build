import AVFoundation
import Foundation

enum LocalAudioSamples {
    static func read(_ url: URL, rate: Double, seconds: Double = 20) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url),
              let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                  frameCapacity: AVAudioFrameCount(max(1, min(file.length, Int64(seconds * file.processingFormat.sampleRate))))),
              (try? file.read(into: input)) != nil, input.frameLength > 0 else { return nil }
        if input.format == format, let samples = input.floatChannelData?[0] {
            return Array(UnsafeBufferPointer(start: samples, count: Int(input.frameLength)))
        }
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * rate + 4096))
        else { return nil }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, state in
            if supplied { state.pointee = .endOfStream; return nil }
            state.pointee = .haveData
            supplied = true
            return input
        }
        guard status != .error, output.frameLength > 0, let samples = output.floatChannelData?[0] else { return nil }
        return Array(UnsafeBufferPointer(start: samples, count: Int(output.frameLength)))
    }
}

struct ReviewAudio: Hashable, Sendable {
    let id: ReviewClipID
    let day: String
    let url: URL
}

actor SoundReviewIndex {
    private var prints: [ReviewAudio: SoundPrint] = [:]
    private var unreadable: Set<ReviewAudio> = []

    func groups(for entries: [ReviewAudio]) -> [ReviewGroup] {
        let visible = Set(entries)
        prints = prints.filter { visible.contains($0.key) }
        unreadable.formIntersection(visible)
        guard let analyzer = AcousticSpectrum(logSize: 9) else { return [] }
        var candidates: [SoundReview.Candidate] = []
        for entry in entries {
            if Task.isCancelled { return [] }
            if !FileManager.default.fileExists(atPath: entry.url.path) { continue }
            if unreadable.contains(entry) { continue }
            if prints[entry] == nil {
                guard let pcm = LocalAudioSamples.read(entry.url, rate: SoundPrint.sampleRate),
                      let fingerprint = SoundPrint(samples: pcm, analyzer: analyzer) else {
                    unreadable.insert(entry)
                    continue
                }
                prints[entry] = fingerprint
            }
            if let features = prints[entry] {
                candidates.append(.init(id: entry.id, day: entry.day, features: features))
            }
        }
        return SoundReview.groups(candidates)
    }
}
