import AVFoundation
import Foundation

enum DemoData {
    static func lastNight(daysAgo: Int = 0) -> Night {
        let end = Calendar.current.date(byAdding: .day, value: -daysAgo,
            to: Calendar.current.startOfDay(for: Date())) ?? Date()
        var night = Night(startedAt: end.addingTimeInterval(-12 * 60))
        night.finish(at: end.addingTimeInterval(7.5 * 3_600), reason: .normal)
        night.recordedSeconds = 27_720
        night.snoreSeconds = 2_763
        night.minutes = (0..<462).map { minute in
            let bands = [95..<111, 129..<145, 199..<219, 266..<283, 314..<327, 381..<389]
            return MinuteBin(level: bands.contains { $0.contains(minute) } ? (minute % 4 == 0 ? 2 : 3) : 0)
        }
        let offsets = [204, 128, 315, 106, 138, 211, 218, 271, 278, 325, 382, 390]
        night.clips = offsets.enumerated().map { index, minute in
            Clip(startOffset: Double(minute * 60 + (index == 0 ? 50 : 10)), duration: 20 - Double(index % 4) * 3,
                 peakDb: -17 - Double(index), level: index == 0 ? 3 : 2, fileName: "snore-\(index).m4a", notMe: index == 2)
        }
        night.talkClips = [155, 349].enumerated().map { index, minute in
            Clip(startOffset: Double(minute * 60), duration: 4, peakDb: -24, level: 1, fileName: "talk-\(index).m4a")
        }
        night.factors = ["侧睡", "止鼾贴/鼻贴"]
        night.notMeCount = night.exclusions.count
        if daysAgo > 0 {
            let isQuiet = daysAgo % 3 == 0
            let length = (isQuiet ? 22 : 33) + (daysAgo * 7 % 16)
            night.minutes = (0..<462).map { MinuteBin(level: $0 % 100 < length ? 2 : 0) }
            night.snoreSeconds = Double(length * 85)
            night.factors = []
            if isQuiet { night.factors.insert("侧睡") }
            if daysAgo % 4 == 0 { night.factors.insert("止鼾贴/鼻贴") }
            if daysAgo % 4 == 1 { night.factors.insert("喝酒") }
            night.clips = []
            night.talkClips = []
            night.notMeCount = 0
        }
        return night
    }

    static func seed(_ data: inout AppData, store: Store) {
        var night = lastNight()
        if Launch.has("-recovered") {
            night.endReason = .recovered
            night.interruptedSeconds = 540
            for index in 299..<308 { night.minutes[index].interrupted = true }
        }
        data.nights = [night] + (1...18).map { lastNight(daysAgo: $0) }
        writeClips(night, to: store)
    }

    static func seedSoundReview(_ data: inout AppData, store: Store) {
        let demo = (0...2).map { index in
            var night = lastNight(daysAgo: index)
            night.recordedSeconds = 2_700
            night.snoreSeconds = 102 + Double(index * 15)
            night.minutes = Array(repeating: MinuteBin(), count: 45)
            night.clips = [8, 16, 25].enumerated().map { position, minute in
                night.minutes[minute].level = 3
                night.minutes[minute + 1].level = 3
                return Clip(startOffset: Double(minute * 60 + 58), duration: 8,
                            peakDb: -19 - Double(position), level: 3,
                            fileName: position == 2 ? "different.m4a" : "fan-\(position).m4a")
            }
            for minute in 30..<(34 + index) { night.minutes[minute].level = 2 }
            night.talkClips = []
            night.notMeCount = 0
            writeClips(night, to: store) { clip in
                clip.fileName == "different.m4a" ? [170.0, 580.0, 970.0][index] : 112
            }
            return night
        }
        data.nights = demo + Array(data.nights.dropFirst(3))
    }

    #if DEBUG
    static func roomReading(attenuation: Double, variation: Double) throws -> RoomReading {
        let rate = 48_000.0
        let amplitude = 0.2 * pow(10, -attenuation / 20)
        let cycleGains = [-0.5, 0.15, 0, 0.5, -0.25].map { pow(10, variation * $0 / 20) }
        let pcm: [Float] = (0..<Int(rate * RoomReading.duration)).map { index in
            let time = Double(index) / rate
            let shifted = time + 0.48
            let phase = shifted.truncatingRemainder(dividingBy: RoomReading.period)
            let gain = cycleGains[Int(shifted / RoomReading.period) % cycleGains.count]
            let tone = phase < RoomReading.period / 2 ? amplitude * gain * sin(time * 2 * .pi * 360) : 0
            return Float(tone + 0.003 * sin(time * 2 * .pi * 510))
        }
        return try RoomReading.analyze(pcm, rate: rate)
    }

    static var lastRoomMeasurement: RoomMeasurementSummary {
        let date = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
        return RoomMeasurementSummary(date: date, setup: .closedDoor, difference: -11)
    }
    #endif

    static func writeClips(_ night: Night, to store: Store, pitch: (Clip) -> Double = { _ in 112 }) {
        let rate = 16_000.0
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { return }
        for clip in night.clips + night.talkClips {
            let url = store.clipURL(nightID: night.id, fileName: clip.fileName)
            guard !FileManager.default.fileExists(atPath: url.path) else { continue }
            let frames = AVAudioFrameCount(clip.duration * rate)
            guard let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
                  let samples = pcm.floatChannelData?[0] else { continue }
            pcm.frameLength = frames
            let frequency = pitch(clip)
            for index in 0..<Int(frames) {
                let time = Double(index) / rate
                let wave = sin(time * 2 * .pi * frequency) + 0.34 * sin(time * 4 * .pi * frequency)
                let envelope = pow(max(0, sin(time / 4 * 2 * .pi)), 3)
                samples[index] = Float(0.18 * wave * envelope)
            }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000]
            if let file = try? AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false) {
                try? file.write(from: pcm)
            }
        }
    }
}
