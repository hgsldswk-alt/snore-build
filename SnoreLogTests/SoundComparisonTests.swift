import Foundation
import XCTest

final class SoundComparisonTests: XCTestCase {
    func testSoundGroupsRequireSimilarClipsFromDifferentNights() throws {
        let analyzer = try XCTUnwrap(AcousticSpectrum(logSize: 9))
        func makePrint(frequency: Double, amplitude: Double) throws -> SoundPrint {
            let pcm: [Float] = (0..<16_000).map { index in
                let time = Double(index) / SoundPrint.sampleRate
                let wave = sin(time * 2 * .pi * frequency) + 0.3 * sin(time * 4 * .pi * frequency)
                return Float(amplitude * wave)
            }
            return try XCTUnwrap(SoundPrint(samples: pcm, analyzer: analyzer))
        }
        let first = try makePrint(frequency: 120, amplitude: 0.3)
        let second = try makePrint(frequency: 120, amplitude: 0.12)
        let different = try makePrint(frequency: 880, amplitude: 0.3)
        let nightA = UUID(), nightB = UUID()
        func candidate(_ features: SoundPrint, _ night: UUID, _ day: String) -> SoundReview.Candidate {
            .init(id: ReviewClipID(nightID: night, clipID: UUID()), day: day, features: features)
        }
        let a = candidate(first, nightA, "2026-12-01")
        let b = candidate(second, nightB, "2026-12-02")
        let off = candidate(different, nightB, "2026-12-02")
        XCTAssertEqual(SoundReview.groups([a, off, b]).map(\.clips), [[a.id, b.id]])
        XCTAssertTrue(SoundReview.groups([a, candidate(second, nightB, a.day)]).isEmpty)
        XCTAssertNil(SoundPrint(samples: Array(repeating: 0, count: 16_000), analyzer: analyzer))
    }

    func testReviewKeepsOtherMarksAndScoreContributionsInTheSameMinute() throws {
        var night = Night()
        night.minutes = Array(repeating: MinuteBin(level: 3), count: 30)
        night.recordedSeconds = 1800
        let selected = Clip(startOffset: 5, duration: 12, peakDb: -20, level: 3, fileName: "selected")
        let remaining = Clip(startOffset: 25, duration: 9, peakDb: -26, level: 2, fileName: "remaining")
        let manual = Clip(startOffset: 120, duration: 8, peakDb: -35, level: 1, fileName: "manual", notMe: true)
        night.clips = [selected, remaining, manual]
        night.snoreSeconds = 45
        night.notMeCount = 1
        let selectedIDs = Set([ReviewClipID(nightID: night.id, clipID: selected.id)])
        let updated = SoundReview.applying(selectedIDs, excluded: true, to: night)
        XCTAssertEqual(updated.adjustedSnoreSeconds, 25)
        XCTAssertEqual(ScoreCalculator.levels(updated)[0].level, 2)
        XCTAssertEqual(updated.notMeCount, 2)
        var data = AppData()
        data.nights = [updated]
        data.soundReviewUndo = [SoundReviewEdit(profileID: nil, clips: selectedIDs)]
        let restored = try JSONDecoder().decode(AppData.self, from: JSONEncoder().encode(data))
        XCTAssertEqual(SoundReview.applying(restored.soundReviewUndo[0].clips, excluded: false, to: restored.nights[0]), night)
    }

    func testRoomDifferenceRejectsClippingNoiseAndUnstableSignal() throws {
        let rate = 48_000.0
        func pcm(amplitude: Double, background: Double = 0.003, unstable: Bool = false,
                 cycleGains: [Double] = [1]) -> [Float] {
            (0..<Int(rate * RoomReading.duration)).map { index in
                let time = Double(index) / rate
                let shifted = time + 0.48
                let phase = shifted.truncatingRemainder(dividingBy: RoomReading.period)
                let gain = cycleGains[Int(shifted / RoomReading.period) % cycleGains.count]
                let level = (unstable && time > 5 ? amplitude * 0.5 : amplitude) * gain
                let tone = phase < RoomReading.period / 2 ? level * sin(time * 2 * .pi * 360) : 0
                return Float(tone + background * sin(time * 2 * .pi * 510))
            }
        }
        let a = try RoomReading.analyze(pcm(amplitude: 0.2), rate: rate)
        let b = try RoomReading.analyze(pcm(amplitude: 0.2 * pow(10, -14.0 / 20)), rate: rate)
        XCTAssertEqual(RoomComparison(a: a, b: b).difference, -14, accuracy: 0.4)
        let uneven = pcm(amplitude: 0.2, cycleGains: [1, 1.02, 1.04, 1.08, 1.1])
        let reading = try RoomReading.analyze(uneven, rate: rate)
        XCTAssertEqual(reading.variation, 20 * log10(1.1), accuracy: 0.05)
        XCTAssertThrowsError(try RoomReading.analyze(pcm(amplitude: 1), rate: rate)) {
            XCTAssertEqual($0 as? RoomCheckIssue, .clipped)
        }
        XCTAssertThrowsError(try RoomReading.analyze(pcm(amplitude: 0.01, background: 0.12), rate: rate)) {
            XCTAssertEqual($0 as? RoomCheckIssue, .noise)
        }
        XCTAssertThrowsError(try RoomReading.analyze(pcm(amplitude: 0.2, unstable: true), rate: rate)) {
            XCTAssertEqual($0 as? RoomCheckIssue, .unstable)
        }
    }
}
