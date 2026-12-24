import AVFoundation
import Foundation
import SwiftUI
import UIKit

enum RoomSetup: String, CaseIterable, Codable {
    case closedDoor, otherRoom, otherPillow

    var title: String {
        switch self {
        case .closedDoor: return L.t("门关")
        case .otherRoom: return L.t("换房间")
        case .otherPillow: return L.t("戴耳塞的枕边")
        }
    }

    var instructions: String {
        switch self {
        case .closedDoor: return L.t("关上门，保持手机在原来的枕边。")
        case .otherRoom: return L.t("把测量手机移到另一个房间的枕边。")
        case .otherPillow: return L.t("把手机移到戴耳塞时的枕边位置，露出麦克风。测到的是枕边声量。")
        }
    }

    var comparisonLead: String {
        switch self {
        case .closedDoor: return L.t("关门后")
        case .otherRoom: return L.t("在另一个房间")
        case .otherPillow: return L.t("在戴耳塞的枕边")
        }
    }
}

struct RoomMeasurementSummary: Codable {
    let date: Date
    let setup: RoomSetup
    let difference: Double
}

@MainActor
final class RoomCheck: ObservableObject {
    enum Condition { case a, b }
    @Published private(set) var measuring: Condition?
    @Published private(set) var progress = 0.0
    @Published private(set) var first: RoomReading?
    @Published private(set) var result: RoomComparison?
    @Published private(set) var previousMeasurement: RoomMeasurementSummary?
    @Published private(set) var issue: RoomCheckIssue?
    @Published private(set) var sourcePlaying = false
    @Published private(set) var usesRecording = false
    @Published private(set) var preparingSource = false
    @Published var setup = RoomSetup.closedDoor
    private var source: AVAudioPlayer?
    private var engine: AVAudioEngine?
    private var work: Task<Void, Never>?
    private var sourceWork: Task<Void, Never>?
    private var attempt: UUID?
    private var route: Route?
    private var idleTimerBeforeSound: Bool?
    private var sessionActive = false
    private let session = AVAudioSession.sharedInstance()
    private let store: Store
    private let historyURL: URL
    private var latestMeasurement: RoomMeasurementSummary?

    init(store: Store) {
        self.store = store
        let historyURL = store.root.appendingPathComponent("last-room-measurement.json")
        self.historyURL = historyURL
        #if DEBUG
        if Launch.has("-room-result") {
            latestMeasurement = DemoData.lastRoomMeasurement
            return
        }
        #endif
        if let data = try? Data(contentsOf: historyURL) {
            latestMeasurement = try? JSONDecoder().decode(RoomMeasurementSummary.self, from: data)
        }
    }

    private struct Route: Equatable {
        let inputs: [String]
        let dataSource: NSNumber?
        let sampleRate: Double
        let channels: AVAudioChannelCount
        let outputs: [String]
        let volume: Float?

        init(_ session: AVAudioSession, includeOutput: Bool) {
            inputs = session.currentRoute.inputs.map(\.uid)
            dataSource = session.inputDataSource?.dataSourceID
            sampleRate = session.sampleRate
            channels = AVAudioChannelCount(session.inputNumberOfChannels)
            outputs = includeOutput ? session.currentRoute.outputs.map(\.uid) : []
            volume = includeOutput ? session.outputVolume : nil
        }
    }

    func playSource(_ clips: [URL]) {
        guard measuring == nil, !preparingSource else { return }
        if sourcePlaying {
            interrupt()
            return
        }
        first = nil
        result = nil
        issue = nil
        preparingSource = true
        sourceWork = Task {
            let material = await Task.detached(priority: .userInitiated) { RoomSoundSource.make(from: clips) }.value
            guard !Task.isCancelled else { return }
            preparingSource = false
            do {
                try activate()
                let audio = try AVAudioPlayer(data: material.audio)
                audio.numberOfLoops = -1
                guard audio.play() else { throw RoomCheckIssue.unavailable }
                source = audio
                usesRecording = material.usesRecording
                sourcePlaying = true
                keepScreenOn()
            } catch { fail(.unavailable, discardFirst: true) }
        }
    }

    func measure() {
        guard measuring == nil, !preparingSource else { return }
        issue = nil
        if result != nil { first = nil; result = nil }
        let condition: Condition = first == nil ? .a : .b
        if sourcePlaying && !session.currentRoute.outputs.contains(where: { $0.portType == .bluetoothA2DP }) {
            issue = .keepSourceFixed
            return
        }
        let token = UUID()
        attempt = token
        measuring = condition
        progress = 0
        #if DEBUG
        if Launch.has("-room-result") {
            let attenuation = condition == .a ? 0.0 : 14.0
            let variation = condition == .a ? 0.6 : 0.9
            work = Task {
                let task = Task.detached { try DemoData.roomReading(attenuation: attenuation, variation: variation) }
                do {
                    let reading = try await task.value
                    guard attempt == token else { return }
                    complete(reading, condition: condition)
                } catch {
                    if attempt == token { fail(.unavailable, discardFirst: true) }
                }
            }
            return
        }
        #endif
        work = Task { await takeReading(condition, token: token) }
    }

    private func takeReading(_ condition: Condition, token: UUID) async {
        do {
            let allowed = await AVAudioApplication.requestRecordPermission()
            guard !Task.isCancelled, attempt == token else { return }
            guard allowed else { throw RoomCheckIssue.permission }
            try activate()
            if sourcePlaying && (!session.currentRoute.outputs.contains(where: { $0.portType == .bluetoothA2DP })
                                 || source?.isPlaying != true) { throw RoomCheckIssue.input }
            guard session.currentRoute.inputs.count == 1, session.currentRoute.inputs[0].portType == .builtInMic else {
                throw RoomCheckIssue.input
            }
            let current = Route(session, includeOutput: sourcePlaying)
            if condition == .b && current != route { throw RoomCheckIssue.input }
            route = current
            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            let rate = format.sampleRate
            guard rate >= 32_000, format.channelCount > 0, format.commonFormat == .pcmFormatFloat32,
                  !format.isInterleaved else { throw RoomCheckIssue.input }
            let capture = RoomCapture(target: Int((rate * RoomReading.period / 20).rounded()) * 100,
                                      settling: Int(rate / 2))
            input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in capture.append(buffer) }
            self.engine = engine
            try engine.start()
            keepScreenOn()
            for _ in 0..<64 {
                try await Task.sleep(for: .milliseconds(250))
                guard attempt == token else { return }
                guard route == Route(session, includeOutput: sourcePlaying) else { throw RoomCheckIssue.input }
                progress = capture.progress
                if progress >= 1 { break }
            }
            guard progress >= 1 else { throw RoomCheckIssue.unavailable }
            stopEngine()
            let pcm = capture.samples
            let reading = try await Task.detached(priority: .userInitiated) {
                try RoomReading.analyze(pcm, rate: rate)
            }.value
            guard !Task.isCancelled, attempt == token else { return }
            guard route == Route(session, includeOutput: sourcePlaying) else { throw RoomCheckIssue.input }
            complete(reading, condition: condition)
        } catch {
            guard !Task.isCancelled, attempt == token else { return }
            let issue = error as? RoomCheckIssue ?? .unavailable
            fail(issue, discardFirst: issue == .input || issue == .permission || issue == .clipped)
        }
    }

    private func complete(_ reading: RoomReading, condition: Condition) {
        measuring = nil
        attempt = nil
        if condition == .b, let first {
            let comparison = RoomComparison(a: first, b: reading)
            previousMeasurement = latestMeasurement
            let measurement = RoomMeasurementSummary(date: Date(), setup: setup, difference: comparison.difference)
            latestMeasurement = measurement
            if !Launch.isolated, let data = try? JSONEncoder().encode(measurement) {
                try? store.prepare()
                try? data.write(to: historyURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
            result = comparison
            self.first = nil
            stopAudio()
        } else {
            first = reading
        }
    }

    func routeChanged() {
        if let route, first != nil || measuring != nil,
           route != Route(session, includeOutput: sourcePlaying) {
            fail(.input, discardFirst: true)
        }
    }

    func interrupt() {
        if first != nil || measuring != nil { fail(.input, discardFirst: true) }
        else { stopAudio() }
    }

    func close() {
        prepareAgain(keepResult: true)
    }

    func prepareAgain(keepResult: Bool = false) {
        work?.cancel()
        attempt = nil
        measuring = nil
        first = nil
        issue = nil
        if !keepResult { result = nil }
        stopAudio()
    }

    private func fail(_ reason: RoomCheckIssue, discardFirst: Bool) {
        work?.cancel()
        attempt = nil
        measuring = nil
        progress = 0
        issue = reason
        if discardFirst {
            first = nil
            stopAudio()
        } else {
            stopEngine()
            if first == nil && !sourcePlaying { stopAudio() }
        }
    }

    private func activate() throws {
        if session.category != .playAndRecord || session.mode != .measurement {
            try session.setCategory(.playAndRecord, mode: .measurement,
                                    options: [.defaultToSpeaker, .allowBluetoothA2DP])
        }
        try session.setActive(true)
        sessionActive = true
    }

    private func keepScreenOn() {
        if idleTimerBeforeSound == nil { idleTimerBeforeSound = UIApplication.shared.isIdleTimerDisabled }
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private func stopEngine() {
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        engine = nil
    }

    private func stopAudio() {
        if preparingSource {
            sourceWork?.cancel()
            preparingSource = false
        }
        stopEngine()
        source?.stop()
        source = nil
        sourcePlaying = false
        route = nil
        if sessionActive { try? session.setActive(false, options: [.notifyOthersOnDeactivation]) }
        sessionActive = false
        if let saved = idleTimerBeforeSound { UIApplication.shared.isIdleTimerDisabled = saved }
        idleTimerBeforeSound = nil
    }
}

private final class RoomCapture {
    private let lock = NSLock()
    private let target: Int
    private var settling: Int
    private var stored: [Float] = []

    init(target: Int, settling: Int) {
        self.target = target
        self.settling = settling
        stored.reserveCapacity(target)
    }

    var progress: Double {
        lock.lock(); defer { lock.unlock() }
        return Double(stored.count) / Double(target)
    }

    var samples: [Float] {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData?[0] else { return }
        lock.lock(); defer { lock.unlock() }
        let frames = Int(buffer.frameLength)
        let skip = min(settling, frames)
        settling -= skip
        let count = min(target - stored.count, frames - skip)
        guard count > 0 else { return }
        stored.append(contentsOf: UnsafeBufferPointer(start: channel.advanced(by: skip), count: count))
    }
}
