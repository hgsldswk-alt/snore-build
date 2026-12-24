import Charts
import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var model: AppModel
    @State private var month = Calendar.current.startOfDay(for: Date())
    @State private var days = 7
    private let calendar = Calendar.current
    private var showsTrends: Bool { model.hasPro || model.activePreviews.contains(.trends) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: L.t("历史"))
                calendarCard
                if model.nights.isEmpty {
                    ContentUnavailableView(L.t("暂无记录"), systemImage: "moon",
                        description: Text(L.t("今晚记一次，早上就能在这里看到。")))
                } else {
                    if showsTrends, let best = model.visibleNights.filter({ $0.score != nil }).min(by: { ($0.score ?? 101) < ($1.score ?? 101) }) {
                        NavigationLink(value: best.id) {
                            HStack {
                                Label(L.t("最安静的一晚"), systemImage: "moon.stars")
                                Spacer()
                                Text(L.date(best.endDate)).foregroundStyle(Palette.secondary)
                                Text(best.score.map(String.init) ?? "–").monospacedDigit()
                            }
                            .font(.subheadline)
                            .nightCard()
                        }
                        .buttonStyle(.plain)
                    }
                    trends
                    recentList
                    archiveEntry
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 20)
        }
        .background(Palette.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .accessibilityIdentifier("historyPage")
        .onChange(of: model.tab) { _, tab in
            if tab != .history && !model.hasPro { month = calendar.startOfDay(for: model.now) }
        }
    }

    private var calendarCard: some View {
        VStack(spacing: 11) {
            HStack {
                monthButton(-1, icon: "chevron.left", label: L.t("上个月"))
                Spacer()
                Text(month.formatted(.dateTime.year().month(.wide))).font(.headline)
                Spacer()
                monthButton(1, icon: "chevron.right", label: L.t("下个月"))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                ForEach(0..<7) { offset in
                    let index = (calendar.firstWeekday - 1 + offset) % 7
                    Text(calendar.veryShortStandaloneWeekdaySymbols[index]).font(.caption2).foregroundStyle(Palette.secondary)
                }
                ForEach(Array(monthDates.enumerated()), id: \.offset) { _, date in
                    if let date { dayCell(date) } else { Color.clear.frame(height: 39) }
                }
            }
        }
        .nightCard(12)
    }

    private func monthButton(_ amount: Int, icon: String, label: String) -> some View {
        Button {
            guard let start = calendar.dateInterval(of: .month, for: month)?.start,
                  let shifted = calendar.date(byAdding: .month, value: amount, to: start) else { return }
            month = shifted
        } label: {
            Image(systemName: icon).frame(width: 42, height: 42)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.accent)
        .accessibilityLabel(label)
    }

    private var monthDates: [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: month),
              let count = calendar.range(of: .day, in: .month, for: month)?.count else { return [] }
        let first = calendar.component(.weekday, from: interval.start)
        let blanks = (7 + first - calendar.firstWeekday) % 7
        return Array(repeating: nil, count: blanks) + (0..<count).map { calendar.date(byAdding: .day, value: $0, to: interval.start) }
    }

    @ViewBuilder private func dayCell(_ date: Date) -> some View {
        let key = DayKey.make(date)
        let records = model.visibleNights.filter { $0.dayKey == key }
        if let first = records.first {
            if records.count == 1 {
                NavigationLink(value: first.id) { dayLabel(date, records: records) }
                    .buttonStyle(.plain)
            } else {
                NavigationLink {
                    dayList(date, records: records)
                } label: { dayLabel(date, records: records) }
                .buttonStyle(.plain)
            }
        } else if !model.hasPro && !model.activePreviews.contains(.history)
                    && model.olderNights.contains(where: { $0.dayKey == key }) {
            Button {
                model.showPremiumSection(.history)
            } label: {
                VStack(spacing: 3) {
                    Text(String(calendar.component(.day, from: date))).font(.subheadline)
                    Image(systemName: "lock.fill").font(.system(size: 8))
                }
                .foregroundStyle(Palette.secondary)
                .frame(maxWidth: .infinity, minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L.date(date))
            .accessibilityHint(L.t("查看完整历史"))
        } else {
            dayLabel(date, records: records)
        }
    }

    private func dayLabel(_ date: Date, records: [Night]) -> some View {
        let score = records.compactMap(\.score).max() ?? 0
        return VStack(spacing: 3) {
            Text(String(calendar.component(.day, from: date))).font(.subheadline).foregroundStyle(Palette.ink)
            Circle().fill(records.isEmpty ? Color.clear : Palette.accent.opacity(0.35 + 0.65 * Double(score) / 100))
                .frame(width: 5, height: 5)
        }
        .frame(maxWidth: .infinity, minHeight: 40)
        .background(calendar.isDateInToday(date) ? Palette.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.date(date))
        .accessibilityValue(records.isEmpty ? "" : L.f("%@ 次记录", String(records.count)))
    }

    private func dayList(_ date: Date, records: [Night]) -> some View {
        ScrollView {
            VStack(spacing: 10) {
                ForEach(records) { record in recordLink(record) }
            }
            .padding(22)
        }
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle(L.date(date))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    private var recentList: some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            Text(L.t("最近记录")).font(.headline)
            ForEach(model.visibleNights) { record in recordLink(record) }
        }
    }

    @ViewBuilder private var archiveEntry: some View {
        if !model.olderNights.isEmpty && !model.hasPro && !model.activePreviews.contains(.history) {
            Button {
                model.showPremiumSection(.history)
            } label: {
                Label(L.t("查看完整历史"), systemImage: "lock")
                    .frame(maxWidth: .infinity, alignment: .leading).nightCard()
            }
            .buttonStyle(.plain)
            NavigationLink {
                olderRecords
            } label: {
                Label(L.t("管理旧记录"), systemImage: "archivebox")
                    .frame(maxWidth: .infinity, alignment: .leading).nightCard()
            }
            .buttonStyle(.plain)
        }
    }

    private var olderRecords: some View {
        List(model.olderNights) { record in
            if model.data.legacyNightIDs.contains(record.id) {
                recordLink(record)
                    .swipeActions { deleteButton(record) }
            } else {
                Text(L.date(record.endDate))
                    .contextMenu { deleteButton(record) }
                    .swipeActions { deleteButton(record) }
            }
        }
        .navigationTitle(L.t("管理旧记录"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    private func deleteButton(_ record: Night) -> some View {
        Button(role: .destructive) {
            model.pendingNightDeletion = record
        } label: {
            Label(L.t("删除"), systemImage: "trash")
        }
        .disabled(model.exportInProgress)
    }

    private func recordLink(_ record: Night) -> some View {
        NavigationLink(value: record.id) {
            HStack {
                Text(L.date(record.endDate))
                Text(L.clock(record.startedAt) + "–" + L.clock(record.endDate)).foregroundStyle(Palette.secondary)
                Spacer()
                Text(record.score.map(String.init) ?? "–").monospacedDigit().foregroundStyle(model.theme.accent)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Palette.secondary)
            }
            .font(.subheadline)
            .nightCard(12)
        }
        .buttonStyle(.plain)
        .contextMenu { deleteButton(record) }
    }

    private var trends: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L.t("鼾声趋势")).font(.headline)
                Spacer()
                if !showsTrends { Image(systemName: "lock").foregroundStyle(Palette.secondary) }
            }
            if showsTrends {
                Picker(L.t("时间范围"), selection: $days) {
                    ForEach([7, 30, 90], id: \.self) { count in
                        Text(L.t(count == 7 ? "一周" : count == 30 ? "一月" : "一季")).tag(count)
                    }
                }
                .pickerStyle(.segmented)
                let points = trendPoints
                if points.isEmpty {
                    Text(L.t("暂无分数")).foregroundStyle(Palette.secondary).font(.footnote)
                } else {
                    Chart(points) { point in
                        LineMark(x: .value("Date", point.date), y: .value("Score", point.average))
                        PointMark(x: .value("Date", point.date), y: .value("Score", point.average))
                    }
                    .foregroundStyle(model.theme.accent)
                    .chartYScale(domain: 0.0...100.0)
                    .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
                    .frame(height: 132)
                    .accessibilityLabel(L.t("鼾声趋势"))
                }
            } else {
                Button(L.t("解锁趋势")) { model.showPremiumSection(.trends) }
                    .accessibilityIdentifier("unlockTrends")
            }
        }
        .nightCard()
    }

    private struct TrendPoint: Identifiable {
        let date: Date
        let average: Double
        var id: Date { date }
    }

    private var trendPoints: [TrendPoint] {
        let end = calendar.startOfDay(for: model.now)
        let start = calendar.date(byAdding: .day, value: 1 - days, to: end) ?? end
        let nights = model.nights.filter { $0.endDate >= start }
        let groups = Dictionary(grouping: nights) { calendar.startOfDay(for: $0.endDate) }
        return groups.compactMap { date, records in
            let scores = records.compactMap(\.score)
            guard !scores.isEmpty else { return nil }
            return TrendPoint(date: date, average: Double(scores.reduce(0, +)) / Double(scores.count))
        }.sorted { $0.date < $1.date }
    }
}
