
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showGuide = false

    var body: some View {
        List {
            if !Launch.isFree {
                Section { upgradeCard.listRowBackground(Color.clear) }
            }
            Section {
                fullAudioSetting
                automaticEnd
                Button {
                    model.requestPremium(.export) { preview in
                        Task { await model.export(isPreview: preview) }
                    }
                } label: {
                    HStack {
                        Label(L.t("导出记录"), systemImage: "square.and.arrow.up")
                        Spacer()
                        if model.exportInProgress {
                            ProgressView()
                        } else {
                            Text("CSV + ZIP").font(.caption).foregroundStyle(Palette.secondary)
                            if !model.hasPro { Image(systemName: "lock").font(.caption) }
                        }
                    }
                }
                .disabled(model.exportInProgress || model.storageUnavailable)
                .accessibilityIdentifier("exportSetting")
                Button { showGuide = true } label: { Label(L.t("使用说明"), systemImage: "info.circle") }
                    .accessibilityIdentifier("helpSetting")
            }
            .listRowBackground(Palette.card)

            Section {
                if !model.hasPro {
                    Button { model.queueRecordingPreview(.sleepTalk) } label: {
                        Label(L.t(model.data.queuedRecordingPreviews.contains(.sleepTalk)
                                  ? "下一次记录将保存梦话 · 取消" : "梦话片段"), systemImage: "waveform.bubble")
                    }
                }
                NavigationLink {
                    WidgetSettings()
                } label: { Label(L.t("小组件"), systemImage: "square.grid.2x2") }
                NavigationLink {
                    ReminderSettings()
                } label: { Label(L.t("睡前提醒"), systemImage: "bell") }
                NavigationLink {
                    ThemeSettings()
                } label: { Label(L.t("主题配色"), systemImage: "paintpalette") }
                NavigationLink {
                    ProfileSettings()
                } label: { Label(L.t("多人记录"), systemImage: "person.2") }
            }
            .listRowBackground(Palette.card)
        }
        .scrollContentBackground(.hidden)
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle(L.t("设置"))
        .accessibilityIdentifier("settingsPage")
        .sheet(isPresented: $showGuide) { GuideView() }
    }

    private var upgradeCard: some View {
        Button {
            model.paywall = true
        } label: {
            HStack(spacing: 12) {
                PremiumIcon(symbol: "moon.stars.fill", color: Palette.moon)
                VStack(alignment: .leading, spacing: 5) {
                    Text(L.t(model.data.entitlement.purchasedPro ? "已买断" : "解锁高级版"))
                        .font(.headline).foregroundStyle(.white)
                    if !model.data.entitlement.purchasedPro && model.hasPro && model.remainingDays > 0 {
                        Text(L.f("高级功能还剩 %@ 天", String(model.remainingDays)))
                            .font(.caption).foregroundStyle(Palette.moon)
                    } else {
                        Text(L.t(model.data.entitlement.purchasedPro ? "恢复购买" : "一次买断 · 永久使用"))
                            .font(.caption).foregroundStyle(Palette.pale)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Palette.moon)
            }
            .padding(14)
            .background(Palette.premiumGradient, in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("purchaseSetting")
        .listRowInsets(EdgeInsets())
    }

    private var fullAudioSetting: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.hasPro {
                Toggle(isOn: Binding(get: { model.data.settings.fullNight }, set: model.setFullAudio)) {
                    Label(L.t("整晚录音"), systemImage: "waveform")
                }
                .accessibilityIdentifier("fullAudioSetting")
            } else {
                let queued = model.data.queuedRecordingPreviews.contains(.fullAudio)
                Button { model.queueRecordingPreview(.fullAudio) } label: {
                    HStack {
                        Label(L.t(queued ? "下一次记录将保存整晚录音 · 取消" : "整晚录音"), systemImage: "waveform")
                        Spacer()
                        Image(systemName: queued ? "checkmark.circle" : "lock").font(.caption)
                    }
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("fullAudioSetting")
            }
            Text(L.t("整晚录音会定期清理")).font(.caption).foregroundStyle(Palette.secondary)
            if model.fullAudioBytes > 0 {
                HStack {
                    Text(ByteCountFormatter.string(fromByteCount: model.fullAudioBytes, countStyle: .file))
                    Spacer()
                    Button(L.t("清理整晚录音"), role: .destructive) { model.cleanFullAudio() }
                        .buttonStyle(.borderless)
                        .disabled(model.exportInProgress)
                }
                .font(.caption)
            }
        }
    }

    private var automaticEnd: some View {
        VStack(spacing: 5) {
            Toggle(isOn: Binding(get: { model.data.settings.autoEndTime != nil },
                                 set: { model.setAutoEnd($0 ? 450 : nil) })) {
                Label(L.t("自动结束时间"), systemImage: "clock")
            }
            .accessibilityIdentifier("autoEndSetting")
            if let minutes = model.data.settings.autoEndTime {
                DatePicker(L.t("结束时间"), selection: Binding(get: { clockDate(minutes) },
                    set: { model.setAutoEnd(clockMinutes($0)) }), displayedComponents: .hourAndMinute)
            }
        }
    }
}

private struct WidgetSettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            Section {
                Label(L.t("默认小组件"), systemImage: "square")
                Text(L.t("长按主屏幕或锁屏，通过系统小组件列表添加鼾声记录。"))
                    .font(.footnote).foregroundStyle(Palette.secondary)
            }
            Section(L.t("更多小组件")) {
                widgetRow("主屏幕趋势小组件", symbol: "rectangle", feature: .homeWidgets)
                widgetRow("锁屏小组件", symbol: "lock.iphone", feature: .lockWidget)
            }
        }
        .navigationTitle(L.t("小组件"))
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func widgetRow(_ title: String, symbol: String, feature: PremiumFeature) -> some View {
        if model.hasPro {
            Label(L.t(title), systemImage: symbol)
        } else {
            Button { model.offerWidgetPreview(feature) } label: {
                HStack {
                    Label(L.t(title), systemImage: symbol)
                    Spacer()
                    Image(systemName: "lock").font(.caption)
                }
            }
            .accessibilityIdentifier(feature.rawValue + "Setting")
        }
    }
}

private struct ReminderSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var extraTime = clockDate(21 * 60 + 30)

    var body: some View {
        List {
            Section {
                Toggle(L.t("每日睡前提醒"), isOn: Binding(get: { model.data.settings.bedtimeReminder != nil },
                    set: { enabled in Task { await model.setBedtimeReminder(enabled ? 22 * 60 : nil) } }))
                if let time = model.data.settings.bedtimeReminder {
                    DatePicker(L.t("提醒时间"), selection: Binding(get: { clockDate(time) },
                        set: { date in Task { await model.setBedtimeReminder(clockMinutes(date)) } }),
                        displayedComponents: .hourAndMinute)
                }
            }

            Section(L.t("多次睡前提醒")) {
                if model.hasPro {
                    ForEach(model.data.settings.extraReminders, id: \.self) { time in
                        Text(L.clock(clockDate(time)))
                    }
                    .onDelete { indices in
                        let times = indices.map { model.data.settings.extraReminders[$0] }
                        Task {
                            for time in times { await model.removeReminder(time) }
                        }
                    }
                }
                DatePicker(L.t("提醒时间"), selection: $extraTime, displayedComponents: .hourAndMinute)
                Button {
                    let minutes = clockMinutes(extraTime)
                    model.requestPremium(.extraReminder) { preview in
                        Task { await model.addReminder(minutes, preview: preview) }
                    }
                } label: {
                    Label(L.t("添加额外提醒"), systemImage: model.hasPro ? "bell.badge" : "lock")
                }
                .disabled(model.data.settings.bedtimeReminder == clockMinutes(extraTime)
                          || (model.hasPro && model.data.settings.extraReminders.contains(clockMinutes(extraTime))))
            }
        }
        .navigationTitle(L.t("睡前提醒"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ThemeSettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List(SnoreTheme.allCases, id: \.self) { theme in
            Button { model.setTheme(theme) } label: {
                HStack {
                    PremiumIcon(symbol: "moon.fill", color: theme.accent)
                    Text(theme.title).foregroundStyle(Palette.ink)
                    Spacer()
                    if model.theme == theme {
                        Image(systemName: "checkmark").foregroundStyle(theme.accent)
                    } else if !model.hasPro && theme != .amber {
                        Image(systemName: "lock").font(.caption).foregroundStyle(Palette.secondary)
                    }
                }
            }
        }
        .navigationTitle(L.t("主题配色"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ProfileSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var name = ""
    @State private var editing: SnoreProfile?

    var body: some View {
        List {
            Section {
                profileButton(L.t("我的记录"), id: nil)
                ForEach(model.data.profiles) { profile in
                    profileButton(profile.name, id: profile.id)
                        .swipeActions {
                            Button(L.t("编辑")) { editing = profile; name = profile.name }
                        }
                }
            }
            Section {
                if model.hasPro || editing != nil {
                    TextField(L.t("名字"), text: $name)
                    Button(L.t(editing == nil ? "添加记录本" : "保存")) {
                        if let editing {
                            model.renameProfile(editing.id, to: name)
                            self.editing = nil
                        } else {
                            model.addProfile(name)
                        }
                        name = ""
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else {
                    Button { model.paywall = true } label: {
                        Label(L.t("添加记录本"), systemImage: "lock")
                    }
                }
            }
        }
        .navigationTitle(L.t("多人记录"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func profileButton(_ name: String, id: UUID?) -> some View {
        Button {
            model.selectProfile(id)
        } label: {
            HStack {
                Text(name)
                Spacer()
                if model.data.activeProfileID == id { Image(systemName: "checkmark") }
            }
        }
    }
}

private func clockDate(_ minutes: Int) -> Date {
    Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
}

private func clockMinutes(_ date: Date) -> Int {
    let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
    return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
}

struct GuideView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    item("怎么放手机", "用 iPhone 麦克风录音。把手机放在靠近你的一侧，点开始后即可锁屏。录音时请保持电量，避免从多任务界面上划关闭 App。")
                    item("分数怎么算", "分数按有效录音分钟计算。每分钟强度权重为安静 0、轻 0.4、中 0.7、响 1。把权重相加，除以有效分钟数后乘以 100 并四舍五入。中断的分钟跳过，标为「不是我」的片段所覆盖的分钟权重为 0。有效录音不足 30 分钟也会保存。")
                    item("回放和导出", "点时间轴即可回放。解锁高级版后，可在设置导出 CSV 和 ZIP。")
                    item("录音保存在本机", "录音和因素标签保存在这台 iPhone 上，不会上传。分享时由你选择发出的内容。换机前可导出，或使用 iPhone 备份和快速开始。")
                }
                .padding(22)
            }
            .background(Palette.background.ignoresSafeArea())
            .navigationTitle(L.t("使用说明"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(L.t("完成")) { dismiss() } } }
        }
    }

    private func item(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(L.t(title)).font(.headline).accessibilityAddTraits(.isHeader)
            Text(L.t(body)).foregroundStyle(Palette.secondary).lineSpacing(4)
        }
    }
}
