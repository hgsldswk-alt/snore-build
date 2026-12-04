import AVFoundation
import Combine
import SwiftUI
import UIKit

struct RoomHomeCard: View {
    @ObservedObject var check: RoomCheck
    let measure: () -> Void
    let play: () -> Void
    let showResult: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                PremiumIcon(symbol: "door.left.hand.open", color: Palette.mist)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L.t("隔壁还听得见吗？")).font(.headline).foregroundStyle(Palette.ink)
                    Text(L.t("固定声源后，在伴侣枕边测门开和门关。"))
                        .font(.subheadline).foregroundStyle(Palette.secondary)
                }
                Spacer(minLength: 0)
            }
            if check.result == nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        measurementButton
                        sourceButton
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    VStack(spacing: 8) {
                        measurementButton
                        sourceButton
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                measurementButton
            }
        }
        .modifier(ReviewPanel(color: Palette.mist))
    }

    private var measurementButton: some View {
        Button(action: check.result == nil ? measure : showResult) {
            Label(L.t(check.result == nil ? "测门开" : "查看测声结果"), systemImage: "waveform")
        }
        .buttonStyle(FeatureAction())
        .accessibilityIdentifier("measureRoomA")
    }

    private var sourceButton: some View {
        Button(action: play) {
            Label(L.t("播放测声片段"), systemImage: "speaker.wave.2")
        }
        .buttonStyle(FeatureAction(color: Palette.mist, secondary: true))
        .accessibilityIdentifier("playRoomSourceHome")
    }
}

struct RoomCheckView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var check: RoomCheck
    @State private var share: ShareFiles?
    @State private var shareFailed = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let result = check.result {
                        RoomResultCard(result: result, setup: check.setup)
                        measurementTips
                        previousMeasurement
                    } else {
                        measurementPanel
                    }
                    if let issue = check.issue {
                        VStack(alignment: .leading, spacing: 10) {
                            Label(issue.message, systemImage: "exclamationmark.circle")
                                .font(.subheadline).foregroundStyle(Palette.ink)
                            if issue == .permission {
                                Button(L.t("去设置")) {
                                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                                }
                            }
                        }
                        .modifier(ReviewPanel(color: Palette.accent))
                        .accessibilityIdentifier("roomCheckIssue")
                    }
                    if check.result == nil { sourcePanel }
                }
                .padding(.horizontal, 20).padding(.vertical, 14)
            }
            .safeAreaInset(edge: .bottom) {
                if let result = check.result {
                    Button(action: { shareResult(result) }) {
                        Label(L.t("分享给伴侣"), systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(FeatureAction())
                    .accessibilityIdentifier("shareRoomResult")
                    .padding(.horizontal, 20).padding(.vertical, 10)
                    .background(Palette.background)
                }
            }
            .background(Palette.background.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L.t("关闭")) { dismiss() } }
                if check.result != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button(L.t("再测一次")) { check.prepareAgain() }
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .sheet(item: $share) { ActivitySheet(files: $0) }
        .alert(L.t("暂时无法分享测声结果"), isPresented: $shareFailed) {
            Button(L.t("好"), role: .cancel) {}
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main)) { _ in
            check.routeChanged()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: RunLoop.main)) { note in
            if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                check.interrupt()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification).receive(on: RunLoop.main)) { _ in
            check.interrupt()
        }
    }

    private var measurementTips: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L.t("怎么测更准")).font(.headline).foregroundStyle(Palette.ink)
            tip("speaker.wave.2", "固定声源的位置和音量。")
            tip("mic", "用同一部手机测量，露出麦克风。")
            tip("ear", "等环境安静，再测两种状态。")
        }
        .modifier(ReviewPanel(color: Palette.mist))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("roomMeasurementTips")
    }

    private func tip(_ symbol: String, _ key: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(Palette.mist).frame(width: 20)
                .accessibilityHidden(true)
            Text(L.t(key)).foregroundStyle(Palette.secondary)
        }
        .font(.subheadline)
    }

    private var previousMeasurement: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(L.t("上次测量"), systemImage: "clock.arrow.circlepath")
                .font(.headline).foregroundStyle(Palette.ink)
            if let previous = check.previousMeasurement {
                HStack(spacing: 8) {
                    Text(L.f("%@ · %@", L.date(previous.date), previous.setup.title))
                        .font(.subheadline).foregroundStyle(Palette.secondary)
                    Spacer(minLength: 4)
                    Text(roomDifference(previous.difference))
                        .font(.subheadline.bold()).monospacedDigit().foregroundStyle(Palette.mint)
                        .fixedSize()
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("roomPreviousMeasurement")
            } else {
                Text(L.t("暂无测量记录")).font(.subheadline).foregroundStyle(Palette.secondary)
            }
        }
        .modifier(ReviewPanel(color: Palette.mint))
    }

    private var measurementPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                PremiumIcon(symbol: "waveform", color: Palette.mist)
                Text(L.t("隔壁测声")).font(.title2.bold()).foregroundStyle(Palette.ink)
            }
            if check.first == nil {
                Text(L.t("让另一台设备或蓝牙音箱留在声源处循环播放，把测量手机放在伴侣枕边。"))
                    .font(.subheadline).foregroundStyle(Palette.secondary)
            } else {
                FeatureBadge(title: L.t("门开已测"), color: Palette.mint)
                Menu {
                    ForEach(RoomSetup.allCases, id: \.self) { setup in
                        Button { check.setup = setup } label: {
                            if check.setup == setup { Label(setup.title, systemImage: "checkmark") }
                            else { Text(setup.title) }
                        }
                    }
                } label: {
                    Label(L.f("状态 B · %@", check.setup.title), systemImage: "slider.horizontal.3")
                        .font(.subheadline.bold())
                }
                .disabled(check.measuring != nil)
                Text(check.setup.instructions).font(.subheadline).foregroundStyle(Palette.secondary)
            }
            if let measuring = check.measuring {
                VStack(alignment: .leading, spacing: 7) {
                    Text(measuring == .a ? L.t("正在测状态 A") : L.t("正在测状态 B")).font(.headline)
                    ProgressView(value: check.progress).tint(Palette.mint)
                    Text(L.t("请保持安静和摆位不变。")).font(.footnote).foregroundStyle(Palette.secondary)
                }
                .accessibilityIdentifier("roomCheckProgress")
            } else {
                Button { check.measure() } label: {
                    Label(L.t(check.first == nil ? "测门开" : "测状态 B"), systemImage: "waveform")
                }
                .buttonStyle(FeatureAction())
                .disabled(check.preparingSource)
                .accessibilityIdentifier(check.first == nil ? "measureRoomAInDetail" : "measureRoomB")
            }
        }
        .modifier(ReviewPanel(color: Palette.mist, highlighted: true))
    }

    private var sourcePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                PremiumIcon(symbol: "speaker.wave.2", color: Palette.mint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L.t("循环声源")).font(.headline).foregroundStyle(Palette.ink)
                    Text(sourceCaption).font(.footnote).foregroundStyle(Palette.secondary)
                }
                Spacer(minLength: 0)
                if check.preparingSource { ProgressView() }
            }
            Button {
                model.player.stop()
                check.playSource(model.roomSourceClips)
            } label: {
                Label(L.t(check.sourcePlaying ? "停止播放" : "播放测声片段"),
                      systemImage: check.sourcePlaying ? "stop.fill" : "play.fill")
            }
            .buttonStyle(FeatureAction(color: Palette.mint, secondary: true))
            .disabled(check.measuring != nil || check.preparingSource)
            .accessibilityIdentifier("playRoomSource")
        }
        .modifier(ReviewPanel(color: Palette.mint))
    }

    private var sourceCaption: String {
        if check.sourcePlaying {
            return L.t(check.usesRecording ? "正在循环播放我的鼾声片段" : "正在循环播放内置参考声")
                + "\n" + L.t("两次测量之间请保持声源位置和音量不变。")
        }
        return L.t("优先播放最近的鼾声片段，没有可用片段时播放内置参考声。")
    }

    private func shareResult(_ result: RoomComparison) {
        let renderer = ImageRenderer(content: RoomResultCard(result: result, setup: check.setup)
            .padding(18).frame(width: 390).background(Palette.background)
            .environment(\.colorScheme, .light))
        renderer.scale = 3
        guard let png = renderer.uiImage?.pngData() else { shareFailed = true; return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = folder.appendingPathComponent("room-sound-comparison.png")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try png.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            let text = [result.conclusion(for: check.setup), L.t("#隔壁测声 #鼾声记录"), ShareText.storeURL?.absoluteString]
                .compactMap { $0 }.joined(separator: "\n")
            share = ShareFiles(urls: [file], text: text)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            shareFailed = true
        }
    }
}

private struct RoomResultCard: View {
    let result: RoomComparison
    let setup: RoomSetup

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                PremiumIcon(symbol: "door.left.hand.closed", color: Palette.mist)
                Text(L.t("隔壁测声结果")).font(.title2.bold()).foregroundStyle(Palette.ink)
                    .accessibilityIdentifier("roomCheckResult")
                Spacer(minLength: 0)
                Image(systemName: "waveform").font(.title2.bold()).foregroundStyle(Palette.mint)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(L.t("状态 B 相对门开")).font(.caption.weight(.semibold)).foregroundStyle(Palette.secondary)
                Text(roomDifference(result.difference))
                    .font(.system(size: 48, weight: .bold, design: .rounded))
                    .monospacedDigit().foregroundStyle(Palette.ink)
                    .accessibilityIdentifier("roomDecibels")
            }
            VStack(spacing: 10) {
                bar(title: L.f("状态 A · %@", L.t("门开")), power: result.a.power, color: Palette.mist)
                bar(title: L.f("状态 B · %@", setup.title), power: result.b.power, color: Palette.mint)
            }
            Text(result.conclusion(for: setup))
                .font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("roomConclusion")
            if let band = result.band {
                let frequencies = ["65–250", "250–1,000", "1,000–4,500"]
                Text(L.f("门开时主要频带 %@ Hz · 两次波动各 %@／%@ dB", frequencies[band],
                         result.a.variation.formatted(.number.precision(.fractionLength(1))),
                         result.b.variation.formatted(.number.precision(.fractionLength(1)))))
                    .font(.caption).foregroundStyle(Palette.secondary)
                    .accessibilityIdentifier("roomMeasurementDetails")
            }
        }
        .modifier(ReviewPanel(color: Palette.mist, highlighted: true))
    }

    private func bar(title: String, power: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(Palette.ink)
            GeometryReader { geometry in
                let ratio = sqrt(power / max(result.a.power, result.b.power))
                Capsule().fill(color.opacity(0.12))
                    .overlay(alignment: .leading) {
                        Capsule().fill(color).frame(width: max(5, geometry.size.width * CGFloat(ratio)))
                    }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
        }
    }
}

private func roomDifference(_ value: Double) -> String {
    L.f("%@ dB", value.formatted(.number.sign(strategy: .always()).precision(.fractionLength(0))))
}

private extension RoomComparison {
    func conclusion(for setup: RoomSetup) -> String {
        let magnitude = abs(difference).formatted(.number.precision(.fractionLength(0)))
        let audible = pow(2, difference / 10).formatted(.percent.precision(.fractionLength(0)))
        if abs(difference) <= resolution {
            return L.f("两次声量接近，约 %@ dB 以内的变化难以分辨。",
                       resolution.formatted(.number.precision(.fractionLength(0))))
        }
        if difference < 0 {
            return L.f("%@小了 %@ dB，粗估响度约为门开时的 %@。", setup.comparisonLead, magnitude, audible)
        }
        return L.f("%@大了 %@ dB，粗估响度约为门开时的 %@。", setup.comparisonLead, magnitude, audible)
    }
}

private extension RoomCheckIssue {
    var message: String {
        switch self {
        case .permission: return L.t("请允许麦克风访问，然后重测。")
        case .input: return L.t("测量中断或音频设备变动，请用同一部手机的内置麦克风从门开重测。")
        case .clipped: return L.t("输入声音过大，发生削顶。调低声源音量，再从门开重测。")
        case .noise: return L.t("循环声淹没在背景声里。等安静些，保持声源音量再测。")
        case .unstable: return L.t("这次声量波动较大。固定摆位和音量，等安静些再测。")
        case .unavailable: return L.t("暂时无法完成测声，请重试。")
        case .keepSourceFixed: return L.t("请让这台手机留在声源处，用另一台手机测量；或连接留在原处的蓝牙音箱。")
        }
    }
}
