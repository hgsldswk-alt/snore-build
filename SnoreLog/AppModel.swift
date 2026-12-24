import Foundation
import AVFoundation
import SwiftUI
import UIKit
import UserNotifications
import WidgetKit

enum AppTab: String, CaseIterable {
    case tonight, history, factors, settings

    var title: String {
        switch self {
        case .tonight: return L.t("今晚")
        case .history: return L.t("历史")
        case .factors: return L.t("因素")
        case .settings: return L.t("设置")
        }
    }

    var icon: String {
        switch self {
        case .tonight: return "moon"
        case .history: return "calendar"
        case .factors: return "slider.horizontal.3"
        case .settings: return "gearshape"
        }
    }
}

struct ShareFiles: Identifiable {
    let id = UUID()
    let urls: [URL]
    var text: String? = nil
    var removeParentWhenFinished = true
}

struct ReviewImpact: Identifiable {
    let before: Night
    let after: Night
    let count: Int
    var id: UUID { before.id }
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var data = AppData()
    @Published private(set) var recordingStart: Date?
    @Published private(set) var starting = false
    @Published private(set) var snoreCount = 0
    @Published private(set) var permissionDenied = false
    @Published private(set) var now = Date()
    @Published private(set) var exportInProgress = false
    @Published private(set) var storageUnavailable = false
    @Published private(set) var fullAudioBytes: Int64 = 0
    @Published var tab = AppTab.tonight
    @Published var path: [UUID] = []
    @Published var paywall = false
    @Published private(set) var checkingFirstLaunch = false
    @Published private(set) var firstLaunchOffer = false
    @Published var previewOffer: PremiumFeature?
    @Published var pendingNightDeletion: Night?
    @Published private(set) var activePreviews: Set<PremiumFeature> = []
    @Published private(set) var themePreview: SnoreTheme?
    @Published var shareNightID: UUID?
    var shareTitleOverride: String?
    @Published var shareFiles: ShareFiles?
    @Published var error: String?
    @Published var recentResultID: UUID?

    let store: Store
    let player = AudioPlayer()
    let reviewIndex = SoundReviewIndex()
    let roomCheck: RoomCheck
    let purchases = Purchases()
    private let recorder = Recorder()
    private var hasUncommittedChanges = false
    private var lastAudioCleanup = Date.distantPast
    private var pendingPreview: ((Bool) -> Void)?
    private var openingOfferInProgress = false
    private var startingRecordingPreviews: Set<PremiumFeature> = []
    private var addingReminder = false
    private var syncingReminders = false
    private var needsReminderSync = false

    var nights: [Night] { data.nights.filter { !$0.inProgress && $0.profileID == data.activeProfileID } }
    var hasPro: Bool { data.entitlement.hasPro(at: now) }
    var remainingDays: Int { data.entitlement.remainingDays(at: now) }
    var theme: SnoreTheme { hasPro ? data.settings.theme : themePreview ?? .amber }
    var profileName: String? { data.profiles.first { $0.id == data.activeProfileID }?.name }
    var recentNights: [Night] { nights.filter { hasPro || data.entitlement.includesInFreeHistory($0.endDate, at: now) } }
    var visibleNights: [Night] { hasPro || activePreviews.contains(.history) ? nights : recentNights }
    var olderNights: [Night] { nights.filter { !data.entitlement.includesInFreeHistory($0.endDate, at: now) } }
    var freeSlotsUsed: Int { data.nights.filter { !$0.inProgress }.count }
    var reviewUndo: SoundReviewEdit? {
        data.soundReviewUndo.last { $0.profileID == data.activeProfileID && !$0.clips.isEmpty }
    }

    private var reviewableNights: [Night] {
        nights.filter {
            hasPro || data.legacyNightIDs.contains($0.id) || data.entitlement.includesInFreeHistory($0.endDate, at: now)
        }
    }

    var reviewAudio: [ReviewAudio] {
        let perNight = reviewableNights.prefix(30).map { night in
            night.sortedClips.filter { !$0.notMe && !$0.fileName.isEmpty }.map { clip in
                ReviewAudio(id: ReviewClipID(nightID: night.id, clipID: clip.id), day: night.dayKey,
                            url: store.clipURL(nightID: night.id, fileName: clip.fileName))
            }
        }
        let largest = perNight.map(\.count).max() ?? 0
        return Array((0..<largest).lazy.flatMap { index in
            perNight.compactMap { $0.indices.contains(index) ? $0[index] : nil }
        }.prefix(240))
    }

    var roomSourceClips: [URL] {
        let store = store
        return Array(reviewableNights.lazy.flatMap { night in
            night.sortedClips.filter { !$0.notMe && !$0.fileName.isEmpty }.map { clip in
                store.clipURL(nightID: night.id, fileName: clip.fileName)
            }
        }.filter { FileManager.default.fileExists(atPath: $0.path) }.prefix(30))
    }

    init() {
        let store = Launch.isolated
            ? Store(root: FileManager.default.temporaryDirectory.appendingPathComponent("SnoreLog-demo-" + Self.testStoreID.uuidString))
            : Store()
        self.store = store
        roomCheck = RoomCheck(store: store)
        do {
            data = try store.load()
            if Launch.has("-demo-night") || Launch.has("-recovered") {
                DemoData.seed(&data, store: store)
                if Launch.has("-sound-review") { DemoData.seedSoundReview(&data, store: store) }
                data.entitlement.purchasedPro = !Launch.has("-paywall") && !Launch.has("-expired") && !Launch.has("-free-demo")
                if Launch.has("-five-nights") { data.nights = Array(data.nights.prefix(Entitlement.freeNightLimit)) }
            }
            if Launch.has("-legacy-install") {
                data.entitlement = Entitlement(firstOpen: Date().addingTimeInterval(-86_400), trialDays: Entitlement.legacyTrialDays)
                data.firstPaywallShown = true
            }
            now = Date()
            if !Launch.isFree && !Launch.isolated && !data.firstPaywallShown && data.entitlement.trialDays == 0,
               let previousStart = TrialAnchor.storedStart() {
                data.entitlement = Entitlement(firstOpen: previousStart, purchasedPro: data.entitlement.purchasedPro,
                    proStartedAt: previousStart, trialDays: Entitlement.legacyTrialDays)
                data.firstPaywallShown = true
            }
            if !Launch.isFree && data.entitlement.trialDays > 0 {
                let start = data.entitlement.proStartedAt ?? now
                data.entitlement.proStartedAt = Launch.isolated ? start : TrialAnchor.earliest(start)
            }
            let recovered = Recovery.finish(&data)
            if let id = recovered.first {
                path = [id]
                recentResultID = id
            }
            if !Launch.isolated { pruneExpiredAudio() }
            if persist() && !Launch.isolated { store.discardUnreferencedAudio(in: data) }
            checkingFirstLaunch = !data.firstPaywallShown && !hasPro && !Launch.has("-skip-first-paywall")
                && (!Launch.isolated || Launch.has("-show-first-paywall"))
        } catch {
            storageUnavailable = true
            self.error = L.t("暂时无法读取本机记录")
        }
        fullAudioBytes = store.fullBytes()

        recorder.onCheckpoint = { [weak self] night in
            guard let self else { return false }
            self.data.upsert(night)
            let previews = self.startingRecordingPreviews
            self.data.usedPreviews.formUnion(previews)
            self.data.queuedRecordingPreviews.subtract(previews)
            if self.persist() {
                self.startingRecordingPreviews.removeAll()
                return true
            }
            self.data.usedPreviews.subtract(previews)
            self.data.queuedRecordingPreviews.formUnion(previews)
            return false
        }
        recorder.onFinish = { [weak self] night, audioError in
            guard let self else { return false }
            self.recordingStart = nil
            self.data.upsert(night)
            if self.data.entitlement.trialDays > 0 && !self.data.entitlement.purchasedPro
                && self.data.entitlement.hasPro(at: night.startedAt) {
                self.data.legacyNightIDs.insert(night.id)
            }
            self.fullAudioBytes = self.store.fullBytes()
            let saved = self.persist(reloadWidget: true)
            if audioError && saved { self.error = L.t("部分音频未能保存，已保留可用记录") }
            self.recentResultID = night.id
            self.open(night.id)
            return saved
        }
        recorder.onCount = { [weak self] count in
            if self?.snoreCount != count { self?.snoreCount = count }
        }
        RecordingActions.stop = { [weak self] id in self?.recorder.stopNight(id) }
        if !Launch.isolated { recorder.clearAbandonedActivities() }
        configureDemo()
    }

    private static var testStoreID: UUID {
        ProcessInfo.processInfo.environment["SNORELOG_UI_TEST_STORE"].flatMap(UUID.init(uuidString:)) ?? UUID()
    }

    private func configureDemo() {
        if Launch.has("-history") { tab = .history }
        if Launch.has("-factors") { tab = .factors }
        if Launch.has("-settings") { tab = .settings }
        if Launch.has("-paywall") { tab = .settings; paywall = true }
        if Launch.has("-mic-denied") { permissionDenied = true }
        if let id = nights.first?.id, Launch.has("-night") || Launch.has("-share") || Launch.has("-recovered") {
            path = [id]
            if Launch.has("-share") { shareNightID = id }
        }
        if Launch.has("-recording") {
            let demoNight = nights.first ?? DemoData.lastNight()
            DemoData.writeClips(demoNight, to: store)
            recorder.startDemo(night: demoNight)
            recordingStart = recorder.startedAt
        }
    }

    func open(_ id: UUID) {
        tab = .tonight
        path = [id]
    }

    func showShare(for id: UUID, title: String? = nil) {
        guard accessibleNight(id) != nil else { return }
        requestPremium(.report) { [weak self] preview in
            guard let self, !preview || self.consumePreview(.report) else { return }
            self.shareTitleOverride = title
            self.shareNightID = id
        }
    }

    func paywallDismissed() { firstLaunchOffer = false }

    func openURL(_ url: URL) {
        guard url.scheme == "snorelog" else { return }
        if url.host == "upgrade" {
            tab = .settings
            if !hasPro && !checkingFirstLaunch {
                let feature: PremiumFeature = url.lastPathComponent == "lock" ? .lockWidget : .homeWidgets
                offerWidgetPreview(feature)
            }
            return
        }
        guard url.host == "night", let id = UUID(uuidString: url.lastPathComponent), accessibleNight(id) != nil else { return }
        open(id)
    }

    func accessibleNight(_ id: UUID) -> Night? {
        nights.first { night in
            night.id == id && (hasPro || data.legacyNightIDs.contains(id) || recentResultID == id
                || (tab == .history && activePreviews.contains(.history))
                || data.entitlement.includesInFreeHistory(night.endDate, at: now))
        }
    }

    func startRecording() async {
        guard !starting, recordingStart == nil else { return }
        guard !storageUnavailable else { self.error = L.t("暂时无法读取本机记录"); return }
        now = Date()
        guard data.entitlement.canAddNight(count: freeSlotsUsed, inDefaultProfile: data.activeProfileID == nil, at: now) else {
            paywall = true
            return
        }
        roomCheck.interrupt()
        starting = true
        defer {
            starting = false
            startingRecordingPreviews.removeAll()
        }
        player.stop()
        let recordingPreviews = hasPro ? Set<PremiumFeature>() : data.queuedRecordingPreviews
        startingRecordingPreviews = recordingPreviews
        do {
            let result = try await recorder.start(store: store,
                keepsFullAudio: (hasPro && data.settings.fullNight) || recordingPreviews.contains(.fullAudio),
                keepsTalk: hasPro || recordingPreviews.contains(.sleepTalk),
                settings: data.settings, profileID: data.activeProfileID)
            switch result {
            case .denied:
                permissionDenied = true
            case .started:
                if Launch.fakeAudio, let night = recorder.demoNight { DemoData.writeClips(night, to: store) }
                permissionDenied = false
                snoreCount = Launch.fakeAudio ? 12 : 0
                recordingStart = recorder.startedAt
            }
        } catch {
            data.nights.removeAll(where: \.inProgress)
            self.error = L.t("暂时无法开始记录")
        }
    }

    func stopRecording() {
        recorder.stop()
    }

    func becameActive() async {
        guard !openingOfferInProgress else { return }
        now = Date()
        let checkingOffer = checkingFirstLaunch
        if checkingOffer { openingOfferInProgress = true }
        if !Launch.isolated { permissionDenied = AVAudioApplication.shared.recordPermission == .denied }
        if !Launch.isolated && recordingStart == nil && now.timeIntervalSince(lastAudioCleanup) >= 3_600 {
            pruneExpiredAudio()
        }
        purchases.start { [weak self] trial, purchased in
            guard let self, !self.storageUnavailable else { return }
            let original = self.data.entitlement
            self.now = Date()
            self.data.entitlement.purchasedPro = purchased
            if let trial {
                let start = min(self.data.entitlement.proStartedAt ?? self.data.entitlement.firstOpen, trial)
                self.data.entitlement.restoreLegacyTrial(purchasedAt: trial, start: TrialAnchor.earliest(start))
            }
            if original != self.data.entitlement { self.persist(reloadWidget: true) }
        }
        await purchases.refresh()
        if checkingOffer {
            checkingFirstLaunch = false
            openingOfferInProgress = false
            data.firstPaywallShown = true
            persist()
            if !hasPro && data.entitlement.trialClaimedAt == nil {
                firstLaunchOffer = true
                paywall = true
            }
        }
        await syncRecurringReminders()
    }

    func watchLegacyExpiry() async {
        let entitlement = data.entitlement
        let delay = entitlement.trialEnd.timeIntervalSinceNow
        guard entitlement.trialDays > 0, !entitlement.purchasedPro, delay > 0 else { return }
        do { try await Task.sleep(for: .seconds(delay)) } catch { return }
        now = Date()
        await syncRecurringReminders()
    }

    private func pruneExpiredAudio() {
        guard !storageUnavailable, !exportInProgress else { return }
        lastAudioCleanup = now
        let before = data.nights
        do { try store.cleanFull(&data, now: now) }
        catch { self.error = L.t("暂时无法删除音频") }
        if before != data.nights { persist() }
        fullAudioBytes = store.fullBytes()
    }

    func wentIntoBackground() {
        roomCheck.interrupt()
        themePreview = nil
        activePreviews.removeAll()
        recorder.checkpoint()
        if hasUncommittedChanges { persist(reloadWidget: recordingStart == nil) }
    }

    @discardableResult
    private func persist(reloadWidget: Bool = false) -> Bool {
        guard !storageUnavailable else { return false }
        do {
            try store.save(data)
            hasUncommittedChanges = false
            if reloadWidget && !Launch.isolated { WidgetCenter.shared.reloadAllTimelines() }
            return true
        } catch {
            hasUncommittedChanges = true
            if recordingStart == nil { self.error = L.t("暂时无法保存，请检查本机空间后再试") }
            return false
        }
    }

    func toggleFactor(_ factor: String, nightID: UUID) {
        guard let index = data.nights.firstIndex(where: { $0.id == nightID }) else { return }
        if data.nights[index].factors.remove(factor) == nil { data.nights[index].factors.insert(factor) }
        persist(reloadWidget: true)
    }

    func toggleNotMe(_ id: UUID, nightID: UUID) {
        guard let index = data.nights.firstIndex(where: { $0.id == nightID }),
              let clipIndex = data.nights[index].clips.firstIndex(where: { $0.id == id }) else { return }
        data.nights[index].clips[clipIndex].notMe.toggle()
        data.nights[index].notMeCount = data.nights[index].exclusions.count
        forgetReviewChange(ReviewClipID(nightID: nightID, clipID: id))
        persist(reloadWidget: true)
    }

    func reviewImpact(_ group: ReviewGroup) -> [ReviewImpact] {
        let ids = Set(group.clips)
        return nights.compactMap { night in
            let after = SoundReview.applying(ids, excluded: true, to: night)
            let count = after.notMeCount - night.notMeCount
            return count > 0 ? ReviewImpact(before: night, after: after, count: count) : nil
        }
    }

    func listenToReview(_ group: ReviewGroup) {
        let entries = Dictionary(uniqueKeysWithValues: reviewAudio.map { ($0.id, $0) })
        do { try player.playReview(group.representatives.compactMap { entries[$0] }) }
        catch { self.error = L.t("这段音频已不可用") }
    }

    func excludeReview(_ group: ReviewGroup) -> Bool {
        guard !starting, recordingStart == nil, !exportInProgress, !storageUnavailable else { return false }
        let ids = Set(group.clips)
        let available = Set(reviewAudio.filter { FileManager.default.fileExists(atPath: $0.url.path) }.map(\.id))
        guard ids.isSubset(of: available), Set(group.clips.map(\.nightID)).count >= 2 else {
            error = L.t("这组声音已变动，请重新打开复核。")
            return false
        }
        var updated = data
        for index in updated.nights.indices where ids.contains(where: { $0.nightID == updated.nights[index].id }) {
            updated.nights[index] = SoundReview.applying(ids, excluded: true, to: updated.nights[index])
        }
        updated.soundReviewUndo.append(SoundReviewEdit(profileID: data.activeProfileID, clips: ids))
        return commitReview(updated)
    }

    func undoReview() {
        guard let edit = reviewUndo, let position = data.soundReviewUndo.lastIndex(of: edit),
              !starting, recordingStart == nil, !exportInProgress, !storageUnavailable else { return }
        var updated = data
        for index in updated.nights.indices where updated.nights[index].profileID == edit.profileID
            && edit.clips.contains(where: { $0.nightID == updated.nights[index].id }) {
            updated.nights[index] = SoundReview.applying(edit.clips, excluded: false, to: updated.nights[index])
        }
        updated.soundReviewUndo.remove(at: position)
        _ = commitReview(updated)
    }

    private func commitReview(_ updated: AppData) -> Bool {
        do {
            try store.save(updated)
            data = updated
            hasUncommittedChanges = false
            player.stop()
            if !Launch.isolated { WidgetCenter.shared.reloadAllTimelines() }
            return true
        } catch {
            self.error = L.t("暂时无法保存，请检查本机空间后再试")
            return false
        }
    }

    private func forgetReviewChange(_ id: ReviewClipID) {
        for index in data.soundReviewUndo.indices { data.soundReviewUndo[index].clips.remove(id) }
        data.soundReviewUndo.removeAll { $0.clips.isEmpty }
    }

    func removeClip(_ clip: Clip, nightID: UUID) {
        guard !exportInProgress, let index = data.nights.firstIndex(where: { $0.id == nightID }) else { return }
        if player.clipID == clip.id { player.stop() }
        if clip.notMe {
            var exclusion = clip
            exclusion.fileName = ""
            data.nights[index].excludedClips.append(exclusion)
        }
        data.nights[index].clips.removeAll { $0.id == clip.id }
        data.nights[index].talkClips.removeAll { $0.id == clip.id }
        forgetReviewChange(ReviewClipID(nightID: nightID, clipID: clip.id))
        if persist(reloadWidget: true) {
            do { try store.removeClip(clip, nightID: nightID) }
            catch { self.error = L.t("暂时无法删除音频") }
        }
    }

    func play(_ clip: Clip, night: Night) {
        do { try player.play(clip, night: night, store: store) }
        catch { self.error = L.t("这段音频已不可用") }
    }

    func play(at offset: Double, night: Night) {
        let nearest = night.clips.min { abs($0.startOffset - offset) < abs($1.startOffset - offset) }
        do {
            if !night.fullSegments.isEmpty {
                try player.play(from: offset, segments: night.fullSegments, store: store)
            } else if let nearest {
                try player.play(nearest, night: night, store: store, toggle: false)
            }
        } catch {
            if !night.fullSegments.isEmpty, let nearest {
                do { try player.play(nearest, night: night, store: store, toggle: false); return } catch {}
            }
            self.error = L.t("这段音频已不可用")
        }
    }

    func setFactors(_ terms: [String]) {
        data.customFactors = FactorList.clean(terms)
        persist()
    }

    func setFullAudio(_ enabled: Bool) {
        guard hasPro || !enabled else { return }
        data.settings.fullNight = enabled
        persist()
    }

    func setAutoEnd(_ minutes: Int?) {
        data.settings.autoEndTime = minutes
        persist()
    }

    func requestPremium(_ feature: PremiumFeature, action: @escaping (Bool) -> Void) {
        now = Date()
        if hasPro {
            action(false)
        } else if data.usedPreviews.contains(feature) {
            paywall = true
        } else if pendingPreview == nil {
            pendingPreview = action
            previewOffer = feature
        }
    }

    func acceptPreview() {
        previewOffer = nil
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            let action = pendingPreview
            pendingPreview = nil
            now = Date()
            action?(!hasPro)
        }
    }

    func cancelPreview() {
        pendingPreview = nil
        previewOffer = nil
    }

    @discardableResult
    func consumePreview(_ feature: PremiumFeature, reloadWidget: Bool = false) -> Bool {
        guard data.usedPreviews.insert(feature).inserted else { return false }
        if persist(reloadWidget: reloadWidget) { return true }
        data.usedPreviews.remove(feature)
        return false
    }

    func showPremiumSection(_ feature: PremiumFeature) {
        requestPremium(feature) { [weak self] preview in
            guard let self, preview, self.consumePreview(feature) else { return }
            self.activePreviews.insert(feature)
        }
    }

    func endHistoryPreviews() {
        activePreviews.subtract([.history, .trends])
    }

    func endFactorsPreview() {
        activePreviews.remove(.factors)
    }

    func queueRecordingPreview(_ feature: PremiumFeature) {
        if data.queuedRecordingPreviews.contains(feature) {
            data.queuedRecordingPreviews.remove(feature)
            persist()
            return
        }
        requestPremium(feature) { [weak self] preview in
            guard let self, preview else { return }
            self.data.queuedRecordingPreviews.insert(feature)
            self.persist()
        }
    }

    func offerWidgetPreview(_ feature: PremiumFeature) {
        requestPremium(feature) { [weak self] preview in
            guard let self, preview else { return }
            let ids = self.recentNights.prefix(feature == .lockWidget ? 1 : 7).map(\.id)
            guard !ids.isEmpty else { self.error = L.t("先记录一晚，再体验小组件。"); return }
            if feature == .lockWidget { self.data.lockWidgetSample = ids }
            else { self.data.homeWidgetSample = ids }
            if self.consumePreview(feature, reloadWidget: true) {
                self.error = L.t("已准备好一份小组件快照，请从系统小组件列表添加。")
            } else if feature == .lockWidget { self.data.lockWidgetSample = [] }
            else { self.data.homeWidgetSample = [] }
        }
    }

    func setTheme(_ theme: SnoreTheme) {
        if theme == .amber {
            themePreview = nil
            if hasPro {
                data.settings.theme = theme
                persist(reloadWidget: true)
            }
            return
        }
        requestPremium(.theme) { [weak self] preview in
            guard let self else { return }
            if preview {
                if self.consumePreview(.theme) { self.themePreview = theme }
            } else {
                self.data.settings.theme = theme
                self.persist(reloadWidget: true)
            }
        }
    }

    func selectProfile(_ id: UUID?) {
        guard id == nil || data.profiles.contains(where: { $0.id == id }) else { return }
        player.stop()
        roomCheck.interrupt()
        path = []
        activePreviews.removeAll()
        data.activeProfileID = id
        persist(reloadWidget: true)
    }

    func addProfile(_ name: String) {
        now = Date()
        guard hasPro else { paywall = true; return }
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !name.isEmpty else { return }
        let profile = SnoreProfile(name: name)
        data.profiles.append(profile)
        selectProfile(profile.id)
    }

    func renameProfile(_ id: UUID, to name: String) {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !name.isEmpty, let index = data.profiles.firstIndex(where: { $0.id == id }) else { return }
        data.profiles[index].name = name
        persist()
    }

    func deleteNight(_ id: UUID) {
        guard !exportInProgress, recordingStart == nil, !starting, nights.contains(where: { $0.id == id }) else { return }
        let original = data
        player.stop()
        data.nights.removeAll { $0.id == id }
        for index in data.soundReviewUndo.indices {
            data.soundReviewUndo[index].clips = data.soundReviewUndo[index].clips.filter { $0.nightID != id }
        }
        data.soundReviewUndo.removeAll { $0.clips.isEmpty }
        data.legacyNightIDs.remove(id)
        data.homeWidgetSample.removeAll { $0 == id }
        data.lockWidgetSample.removeAll { $0 == id }
        if persist(reloadWidget: true) {
            store.discardUnreferencedAudio(in: data)
            fullAudioBytes = store.fullBytes()
        } else {
            data = original
        }
    }

    func setBedtimeReminder(_ minutes: Int?) async {
        if minutes != nil {
            guard await allowNotifications() else { return }
        }
        data.settings.bedtimeReminder = minutes
        persist()
        await syncRecurringReminders()
    }

    func addReminder(_ minutes: Int, preview: Bool) async {
        guard !addingReminder, !data.settings.extraReminders.contains(minutes), minutes != data.settings.bedtimeReminder else { return }
        addingReminder = true
        defer { addingReminder = false }
        guard await allowNotifications() else { return }
        if preview {
            let id = "snorelog.bedtime.sample"
            do {
                if !Launch.isolated {
                    try await UNUserNotificationCenter.current().add(reminder(id: id, minutes: minutes, repeats: false))
                }
                if !consumePreview(.extraReminder) && !Launch.isolated {
                    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
                }
            } catch { self.error = L.t("暂时无法设置提醒") }
        } else {
            data.settings.extraReminders.append(minutes)
            data.settings.extraReminders.sort()
            persist()
            await syncRecurringReminders()
        }
    }

    func removeReminder(_ minutes: Int) async {
        data.settings.extraReminders.removeAll { $0 == minutes }
        persist()
        await syncRecurringReminders()
    }

    private func allowNotifications() async -> Bool {
        if Launch.isolated { return true }
        if (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true { return true }
        error = L.t("请在系统设置中允许通知。")
        return false
    }

    private func reminder(id: String, minutes: Int, repeats: Bool) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = L.t("该准备记录鼾声了")
        content.body = L.t("把手机放到床头，今晚记一晚。")
        content.sound = .default
        let time = DateComponents(hour: minutes / 60, minute: minutes % 60)
        return UNNotificationRequest(identifier: id, content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: time, repeats: repeats))
    }

    private func syncRecurringReminders() async {
        guard !Launch.isolated, !storageUnavailable else { return }
        needsReminderSync = true
        guard !syncingReminders else { return }
        syncingReminders = true
        defer { syncingReminders = false }
        while needsReminderSync {
            needsReminderSync = false
            await applyRecurringReminders()
        }
    }

    private func applyRecurringReminders() async {
        let center = UNUserNotificationCenter.current()
        let prefix = "snorelog.bedtime.daily."
        let saved = await center.pendingNotificationRequests()
        var times = Set(hasPro ? data.settings.extraReminders : [])
        if let basic = data.settings.bedtimeReminder { times.insert(basic) }
        let wanted = Set(times.map { prefix + String($0) })
        let existing = Set(saved.map(\.identifier).filter { $0.hasPrefix(prefix) })
        center.removePendingNotificationRequests(withIdentifiers: Array(existing.subtracting(wanted)))
        for minutes in times {
            let id = prefix + String(minutes)
            guard !existing.contains(id) else { continue }
            do { try await center.add(reminder(id: id, minutes: minutes, repeats: true)) }
            catch { self.error = L.t("暂时无法设置提醒") }
        }
    }

    func cleanFullAudio() {
        guard !exportInProgress, !storageUnavailable else { return }
        player.stop()
        do {
            try store.cleanFull(&data, all: true)
            persist()
            fullAudioBytes = store.fullBytes()
        } catch {
            self.error = L.t("暂时无法删除音频")
        }
    }

    func export(isPreview: Bool) async {
        guard !exportInProgress, !storageUnavailable else { return }
        guard freeSlotsUsed > 0 || !isPreview else {
            error = L.t("暂无记录")
            return
        }
        exportInProgress = true
        defer { exportInProgress = false }
        var snapshot = data
        snapshot.nights = data.nights.filter { !$0.inProgress }
        let store = store
        do {
            let urls = try await Task.detached(priority: .userInitiated) { [snapshot, store] in
                try Export.make(snapshot, store: store)
            }.value
            if isPreview && !consumePreview(.export) {
                if let folder = urls.first?.deletingLastPathComponent() { try? FileManager.default.removeItem(at: folder) }
                return
            }
            shareFiles = ShareFiles(urls: urls)
        } catch {
            self.error = L.t("暂时无法导出记录")
        }
    }

    func dismissMilestone(_ id: String) {
        data.milestones.insert(id)
        persist()
    }

    func shouldRequestReview(for night: Night) -> Bool {
        guard !Launch.isolated, !data.reviewAsked, !paywall, previewOffer == nil, error == nil, recentResultID == night.id,
              night.endReason != .recovered, night.score != nil,
              nights.filter({ $0.score != nil && $0.endReason != .recovered }).count >= 3 else { return false }
        data.reviewAsked = true
        return persist()
    }

}
