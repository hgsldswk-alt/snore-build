import SwiftUI

@main
struct SnoreLogApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .task { await model.becameActive() }
                .task(id: model.data.entitlement) { await model.watchLegacyExpiry() }
                .onChange(of: scenePhase) { _, stage in
                    if stage == .active { Task { await model.becameActive() } }
                    if stage == .background { model.wentIntoBackground() }
                }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            if model.checkingFirstLaunch {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.background.ignoresSafeArea())
            } else {
                tabs
            }
        }
        .tint(model.theme.accent)
        .onOpenURL(perform: model.openURL)
        .fullScreenCover(isPresented: Binding(get: { model.recordingStart != nil }, set: { _ in })) {
            if let startedAt = model.recordingStart {
                RecordingView(startedAt: startedAt)
            }
        }
        .sheet(isPresented: $model.paywall, onDismiss: model.paywallDismissed) { PaywallView(purchases: model.purchases) }
        .sheet(isPresented: Binding(get: { model.shareNightID != nil }, set: { if !$0 { model.shareNightID = nil } })) {
            if let id = model.shareNightID { ShareCardView(nightID: id) }
        }
        .sheet(item: $model.shareFiles) { ActivitySheet(files: $0) }
        .alert(L.t("高级功能可免费体验 1 次"),
               isPresented: Binding(get: { model.previewOffer != nil }, set: { _ in })) {
            Button(L.t("取消"), role: .cancel) { model.cancelPreview() }
            Button(L.t("继续"), action: model.acceptPreview)
        }
        .alert(L.t("删除这晚的记录？"), isPresented: Binding(get: { model.pendingNightDeletion != nil },
            set: { if !$0 { model.pendingNightDeletion = nil } }), presenting: model.pendingNightDeletion) { record in
            Button(L.t("删除"), role: .destructive) { model.deleteNight(record.id) }
            Button(L.t("取消"), role: .cancel) {}
        } message: { _ in
            Text(L.t("这晚的记录和录音会一起删除。"))
        }
        .alert(L.t("鼾声记录"), isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button(L.t("好"), role: .cancel) {}
        } message: { Text(model.error ?? "") }
        .preferredColorScheme(Launch.isolated && !Launch.has("-light") ? .dark : nil)
    }

    private var tabs: some View {
        TabView(selection: $model.tab) {
            NavigationStack(path: $model.path) {
                TonightView()
                    .navigationDestination(for: UUID.self) { id in
                        NightView(nightID: id)
                    }
            }
            .tabItem { tabLabel(.tonight) }.tag(AppTab.tonight)

            NavigationStack {
                HistoryView()
                    .navigationDestination(for: UUID.self) { NightView(nightID: $0) }
            }
            .tabItem { tabLabel(.history) }.tag(AppTab.history)

            NavigationStack { FactorsView() }
                .tabItem { tabLabel(.factors) }.tag(AppTab.factors)

            NavigationStack { SettingsView() }
                .tabItem { tabLabel(.settings) }.tag(AppTab.settings)
        }
        .onChange(of: model.tab) { previous, _ in
            if previous == .history { model.endHistoryPreviews() }
            if previous == .factors { model.endFactorsPreview() }
        }
    }

    private func tabLabel(_ tab: AppTab) -> some View {
        Label(tab.title, systemImage: tab.icon).accessibilityIdentifier(tab.rawValue + "Tab")
    }
}
