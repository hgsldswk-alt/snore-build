import SwiftUI

struct SoundReviewHomeCard: View {
    @EnvironmentObject private var model: AppModel
    let group: ReviewGroup?
    let loading: Bool
    let next: (() -> Void)?
    let listen: (ReviewGroup) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                PremiumIcon(symbol: "waveform", color: model.theme.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L.t("跨夜同类声复核")).font(.title2.bold()).foregroundStyle(Palette.ink)
                    if let group {
                        Text(L.f("%@ 晚录到 %@ 段相似的声音", String(group.nightCount), String(group.clips.count)))
                            .accessibilityIdentifier("reviewGroup")
                    } else if loading {
                        Text(L.t("正在比较录到的声音"))
                    } else if model.reviewUndo == nil {
                        Text(L.t("录到两晚以上的相似声音，就能在这里一起回听。"))
                    }
                }
                .font(.subheadline).foregroundStyle(Palette.secondary)
                Spacer(minLength: 0)
                if loading { ProgressView().accessibilityHidden(true) }
                if group == nil && !loading && model.reviewUndo == nil {
                    VStack(spacing: 3) {
                        Image(systemName: "moon.stars").font(.system(size: 20)).foregroundStyle(model.theme.accent)
                        HStack(spacing: 6) {
                            Image(systemName: "speaker.wave.1").foregroundStyle(Palette.mist)
                            Image(systemName: "waveform").foregroundStyle(Palette.mint)
                        }
                        .font(.caption)
                    }
                    .accessibilityHidden(true)
                }
                if let next {
                    Button(action: next) {
                        Image(systemName: "chevron.right.circle.fill").font(.title3)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(L.t("下一组声音"))
                    .buttonStyle(.plain).foregroundStyle(model.theme.accent)
                }
            }
            if let edit = model.reviewUndo {
                Button { model.undoReview() } label: {
                    Label(L.f("撤销排除的 %@ 段", String(edit.clips.count)), systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(FeatureAction(color: model.theme.accent, secondary: true))
                .accessibilityIdentifier("undoSoundReview")
            }
            if let group {
                Button { listen(group) } label: {
                    Label(L.t("先听这组"), systemImage: "play.fill")
                }
                .buttonStyle(FeatureAction(color: model.theme.accent))
                .accessibilityIdentifier("listenSoundReview")
            }
        }
        .modifier(ReviewPanel(color: model.theme.accent, highlighted: true))
    }
}

struct SoundReviewDetail: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var player: AudioPlayer
    let group: ReviewGroup
    @State private var feedback: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(L.t("跨夜同类声复核"), systemImage: "waveform")
                            .font(.title2.bold()).foregroundStyle(Palette.ink)
                            .accessibilityIdentifier("soundReviewDetail")
                        Text(L.f("%@ 晚录到 %@ 段相似的声音", String(group.nightCount), String(group.clips.count)))
                            .font(.subheadline).foregroundStyle(Palette.secondary)
                        ForEach(Array(group.representatives.enumerated()), id: \.element) { index, item in
                            representative(item, index: index)
                        }
                    }
                    .modifier(ReviewPanel(color: model.theme.accent, highlighted: true))

                    VStack(alignment: .leading, spacing: 10) {
                        Text(L.t("整组排除后")).font(.headline).foregroundStyle(Palette.secondary)
                        ForEach(model.reviewImpact(group)) { impact in
                            HStack(spacing: 10) {
                                PremiumIcon(symbol: "moon.stars", color: Palette.mist)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(L.date(impact.before.endDate)).font(.subheadline.bold())
                                    Text(L.f("排除 %@ 段 · %@", String(impact.count),
                                             L.duration(impact.before.adjustedSnoreSeconds - impact.after.adjustedSnoreSeconds)))
                                        .font(.caption).foregroundStyle(Palette.secondary)
                                }
                                Spacer(minLength: 4)
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(L.t("鼾声分")).font(.caption).foregroundStyle(Palette.secondary)
                                    Text(L.f("%@ → %@", impact.before.score.map(String.init) ?? "–",
                                             impact.after.score.map(String.init) ?? "–"))
                                        .font(.system(size: 20, weight: .bold, design: .rounded))
                                        .foregroundStyle(Palette.mint).monospacedDigit()
                                        .fixedSize()
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                        if let feedback {
                            Text(feedback).font(.footnote).foregroundStyle(Palette.secondary)
                        }
                    }
                    .modifier(ReviewPanel(color: Palette.mist))
                }
                .padding(20)
            }
            .background(Palette.background.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    Button {
                        if model.excludeReview(group) { dismiss() }
                        else { feedback = model.error; model.error = nil }
                    } label: {
                        Label(L.t("整组排除"), systemImage: "minus.circle")
                    }
                    .buttonStyle(FeatureAction(color: model.theme.accent))
                    .disabled(model.starting || model.recordingStart != nil || model.exportInProgress)
                    .accessibilityIdentifier("excludeSoundReview")
                    Text(L.t("各晚分数会重算，可在首页一键撤销。"))
                        .font(.footnote).foregroundStyle(Palette.secondary).multilineTextAlignment(.center)
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background(Palette.background)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L.t("关闭")) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    playbackButton
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var playbackButton: some View {
        let activeIndex = group.representatives.firstIndex { $0.clipID == player.clipID }
        let playing = player.isPlaying && activeIndex != nil
        let title: String
        if let activeIndex, playing {
            title = L.f("正在播放 样本 %@", String(activeIndex + 1))
        } else {
            title = L.t(activeIndex == nil ? "重听样本" : "继续播放")
        }
        return Button {
            if playing { player.pauseClip() }
            else if activeIndex == nil || !player.resumePausedClip() { model.listenToReview(group) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                Text(title).lineLimit(1).minimumScaleFactor(0.75)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(model.theme.accent)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(model.theme.accent.opacity(0.12), in: Capsule())
        }
        .accessibilityLabel(title)
        .accessibilityHint(playing ? L.t("暂停播放") : "")
        .accessibilityIdentifier("reviewPlayback")
    }

    private func representative(_ id: ReviewClipID, index: Int) -> some View {
        let night = model.accessibleNight(id.nightID)
        let clip = night?.clips.first { $0.id == id.clipID }
        let url = clip.map { model.store.clipURL(nightID: id.nightID, fileName: $0.fileName) }
        let current = player.clipID == id.clipID
        return ReviewSampleRow(number: index + 1, date: night?.endDate, url: url,
                               playing: current && player.isPlaying) {
            if current && player.isPlaying {
                player.pauseClip()
            } else if let night, let clip, !current || !player.resumePausedClip() {
                model.play(clip, night: night)
            }
        }
    }
}

private struct ReviewSampleRow: View {
    let number: Int
    let date: Date?
    let url: URL?
    let playing: Bool
    let play: () -> Void
    @State private var preview: ClipReviewPreview?

    var body: some View {
        Button(action: play) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    PremiumIcon(symbol: playing ? "pause.fill" : "play.fill", color: Palette.mint)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L.f("样本 %@", String(number))).font(.subheadline.weight(.medium))
                        Text(preview?.category.map { L.f("可能是：%@", $0.title) } ?? L.t("未识别"))
                            .font(.caption).foregroundStyle(Palette.secondary)
                    }
                    Spacer(minLength: 4)
                    if let date {
                        Text(L.date(date)).font(.caption).foregroundStyle(Palette.secondary)
                    }
                }
                waveform
                    .frame(height: 28)
                    .padding(.horizontal, 6)
                    .background(Palette.mint.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .disabled(url == nil)
        .buttonStyle(.plain).foregroundStyle(Palette.ink)
        .accessibilityAddTraits(playing ? .isSelected : [])
        .accessibilityIdentifier(preview == nil ? "reviewSample_\(number)" : "reviewSampleWithWaveform_\(number)")
        .task(id: url) {
            preview = nil
            guard let url else { return }
            let loaded = await Task.detached(priority: .userInitiated) { ClipReviewPreview.load(url) }.value
            guard !Task.isCancelled else { return }
            preview = loaded
        }
    }

    private var waveform: some View {
        Canvas { context, size in
            guard let envelope = preview?.envelope, !envelope.isEmpty else { return }
            let step = size.width / CGFloat(envelope.count)
            let width = max(1, step * 0.58)
            for (index, amplitude) in envelope.enumerated() {
                let height = max(2, CGFloat(amplitude) * (size.height - 6))
                let rect = CGRect(x: CGFloat(index) * step + (step - width) / 2,
                                  y: (size.height - height) / 2, width: width, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: width / 2),
                             with: .color(Palette.mint.opacity(playing ? 0.95 : 0.65)))
            }
        }
    }
}
