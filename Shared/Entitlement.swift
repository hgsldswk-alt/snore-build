import Foundation

struct Entitlement: Codable, Equatable {
    static let legacyTrialDays = 30
    static let freeNightLimit = 5
    static let freeHistoryDays = 14

    var firstOpen: Date
    var trialClaimedAt: Date?
    var purchasedPro: Bool
    var proStartedAt: Date?
    private(set) var trialDays: Int

    init(firstOpen: Date = Date(), trialClaimedAt: Date? = nil, purchasedPro: Bool = false, proStartedAt: Date? = nil, trialDays: Int = 0) {
        self.firstOpen = firstOpen
        self.trialClaimedAt = trialClaimedAt
        self.purchasedPro = purchasedPro
        self.proStartedAt = proStartedAt
        self.trialDays = trialDays
    }
    enum CodingKeys: String, CodingKey { case firstOpen, trialClaimedAt, purchasedPro, proStartedAt, trialDays }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        firstOpen = try c.decodeIfPresent(Date.self, forKey: .firstOpen) ?? Date()
        trialClaimedAt = try c.decodeIfPresent(Date.self, forKey: .trialClaimedAt)
        purchasedPro = try c.decodeIfPresent(Bool.self, forKey: .purchasedPro) ?? false
        proStartedAt = try c.decodeIfPresent(Date.self, forKey: .proStartedAt)
        trialDays = max(0, try c.decodeIfPresent(Int.self, forKey: .trialDays) ?? Self.legacyTrialDays)
    }
    var trialStart: Date {
        let start = proStartedAt ?? firstOpen
        return trialClaimedAt.map { min(start, $0) } ?? start
    }
    var trialEnd: Date { trialStart.addingTimeInterval(Double(trialDays) * 86_400) }

    mutating func restoreLegacyTrial(purchasedAt date: Date, start: Date) {
        trialClaimedAt = min(trialClaimedAt ?? date, date)
        proStartedAt = min(proStartedAt ?? start, start)
        trialDays = max(trialDays, Self.legacyTrialDays)
    }

    func hasPro(at now: Date) -> Bool {
        Launch.isFree || purchasedPro || (trialDays > 0 && now >= trialStart.addingTimeInterval(-600) && now < trialEnd)
    }

    func remainingDays(at now: Date) -> Int {
        guard trialDays > 0, now < trialEnd else { return 0 }
        let days = ceil(trialEnd.timeIntervalSince(now) / 86_400)
        return days >= Double(trialDays) ? trialDays : Int(days)
    }

    func canAddNight(count: Int, inDefaultProfile: Bool, at now: Date) -> Bool {
        hasPro(at: now) || (inDefaultProfile && count < Self.freeNightLimit)
    }

    func includesInFreeHistory(_ date: Date, at now: Date, calendar: Calendar = .current) -> Bool {
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: 1 - Self.freeHistoryDays, to: today) ?? today
        return date >= start
    }
}
