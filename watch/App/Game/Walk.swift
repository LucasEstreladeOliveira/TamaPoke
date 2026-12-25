import Foundation
import HealthKit

/// Step walks: the day's steps (Apple Health, read only) raise the Pokémon on
/// screen when the app opens. Every 1,000 steps is 10 XP (a level is 60), +3 joy
/// and +1 bond (Pet::walk); every 4,000, a berry it found on the way. Up to
/// 20,000 steps a day count.
///
/// Never the same steps twice: what each day has given is kept by date
/// (`creditedKey`, synced with the other device and merged by the most), so
/// reopening the app, or the other device reading the same steps, gives nothing
/// new. Only today and yesterday are read, and never days before the latest one
/// seen, so turning the clock back gives nothing either.
@MainActor
final class Walk: ObservableObject {
    static let shared = Walk()

    nonisolated static let creditedKey = "walk.credited"   // [day: steps already given]
    nonisolated static let gaveKey = "walk.gave"           // [day: [XP, bond, berries]]
    nonisolated static let latestKey = "walk.latest"       // the latest day seen
    private static let askedKey = "walk.asked" // this device asked for Health access once

    static let stepsPerReward = 1000
    static let dailyCap = 20_000
    static let stepsPerBerry = 4000

    enum Access { case unavailable, notAsked, allowed }

    @Published private(set) var access: Access = .notAsked
    @Published private(set) var today = 0          // steps today
    @Published private(set) var week = 0           // steps in the last 7 days, today included
    @Published private(set) var gaveToday = Gift()
    @Published private(set) var lastGift: Gift?    // what the last reading gave, for a moment on screen

    struct Gift: Equatable {
        var xp = 0, bond = 0, berries = 0
        var isEmpty: Bool { xp == 0 && bond == 0 && berries == 0 }
        var array: [Int] { [xp, bond, berries] }
        init() {}
        init(_ a: [Int]) {
            xp = a.count > 0 ? a[0] : 0
            bond = a.count > 1 ? a[1] : 0
            berries = a.count > 2 ? a[2] : 0
        }
    }

    private let store = HKHealthStore()
    private let stepType = HKQuantityType(.stepCount)
    private var updating = false

    /// Steps still to walk for the next reward today (0 once the day's cap is reached).
    var toNext: Int {
        today >= Self.dailyCap ? 0 : Self.stepsPerReward - today % Self.stepsPerReward
    }

    // MARK: reading

    /// Asks for Health access the first time, then reads the steps and gives
    /// what is new. Called when the app comes to the screen.
    func update() async {
        guard !updating else { return }
        updating = true
        defer { updating = false }
        guard HKHealthStore.isHealthDataAvailable() else { access = .unavailable; return }
        if !UserDefaults.standard.bool(forKey: Self.askedKey) {
            UserDefaults.standard.set(true, forKey: Self.askedKey)
            try? await store.requestAuthorization(toShare: [], read: [stepType])
        }
        let status = try? await store.statusForAuthorizationRequest(toShare: [], read: [stepType])
        guard status == .unnecessary else { access = .notAsked; return }
        // Health never says if reading was refused: it then reads 0 steps
        access = .allowed

        let cal = Calendar.current
        let now = Date()
        let start = cal.startOfDay(for: now)
        guard let yesterday = cal.date(byAdding: .day, value: -1, to: start),
              let weekStart = cal.date(byAdding: .day, value: -6, to: start) else { return }

        let todayKey = Self.key(start)
        let d = UserDefaults.standard
        if let latest = d.string(forKey: Self.latestKey), todayKey < latest {
            // the clock went back: read, but give nothing until it is past the latest day again
            today = await steps(from: start, to: now)
            week = await steps(from: weekStart, to: now)
            gaveToday = Gift(gave()[todayKey] ?? [])
            return
        }
        d.set(todayKey, forKey: Self.latestKey)

        var gift = Gift()
        let yKey = Self.key(yesterday)
        gift = add(gift, credit(day: yKey, steps: await steps(from: yesterday, to: start)))
        today = await steps(from: start, to: now)
        gift = add(gift, credit(day: todayKey, steps: today))
        week = await steps(from: weekStart, to: now)
        gaveToday = Gift(gave()[todayKey] ?? [])
        prune(keep: [yKey, todayKey])
        if !gift.isEmpty {
            lastGift = gift
            GameStore.shared.walked()
        }
    }

    /// Asks again (the card's button): Health shows its sheet only while nothing was decided.
    func ask() async {
        UserDefaults.standard.set(false, forKey: Self.askedKey)
        await update()
    }

    func dismissGift() { lastGift = nil }

    private func steps(from start: Date, to end: Date) async -> Int {
        guard end > start else { return 0 }
        let pred = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        return await withCheckedContinuation { cont in
            let q = HKStatisticsQuery(quantityType: stepType, quantitySamplePredicate: pred,
                                      options: .cumulativeSum) { _, stats, _ in
                // no samples is an error too: 0 steps
                let n = stats?.sumQuantity()?.doubleValue(for: .count()) ?? 0
                cont.resume(returning: Int(n))
            }
            store.execute(q)
        }
    }

    // MARK: rewards

    /// Gives what `steps` on `day` have not given yet, to the Pokémon on screen.
    private func credit(day: String, steps: Int) -> Gift {
        var credited = self.credited()
        let done = (credited[day] ?? 0) / Self.stepsPerReward
        let due = min(steps, Self.dailyCap) / Self.stepsPerReward
        guard due > done else { return Gift() }

        var before = TPState()
        tp_get_state(&before)
        let mins = Int(tp_walk(UInt8(due - done)))
        guard mins > 0 else { return Gift() }   // an egg, or a goodbye on screen: later
        var berries = 0
        for k in (done + 1)...due where k * Self.stepsPerReward % Self.stepsPerBerry == 0 {
            tp_walk_berry(UInt8(Int.random(in: 0..<Berry.all.count)))
            berries += 1
        }
        var after = TPState()
        tp_get_state(&after)

        let gift = Gift([mins, max(0, Int(after.bond) - Int(before.bond)), berries])
        credited[day] = due * Self.stepsPerReward
        UserDefaults.standard.set(credited, forKey: Self.creditedKey)
        var g = gave()
        g[day] = add(Gift(g[day] ?? []), gift).array
        UserDefaults.standard.set(g, forKey: Self.gaveKey)
        return gift
    }

    private func add(_ a: Gift, _ b: Gift) -> Gift {
        Gift([a.xp + b.xp, a.bond + b.bond, a.berries + b.berries])
    }

    private func credited() -> [String: Int] {
        UserDefaults.standard.dictionary(forKey: Self.creditedKey) as? [String: Int] ?? [:]
    }
    private func gave() -> [String: [Int]] {
        UserDefaults.standard.dictionary(forKey: Self.gaveKey) as? [String: [Int]] ?? [:]
    }

    /// Only the days still read (today and yesterday) need their record.
    private func prune(keep: Set<String>) {
        let d = UserDefaults.standard
        let c = credited().filter { keep.contains($0.key) }
        d.set(c, forKey: Self.creditedKey)
        let g = gave().filter { keep.contains($0.key) }
        d.set(g, forKey: Self.gaveKey)
    }

    /// A day as yyyy-MM-dd (sorts by date as text).
    static func key(_ day: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    // MARK: the other device

    /// Two devices' walk records as one: each day by the most it has given.
    nonisolated static func merge(into g: inout [String: Any], ours: [String: Any], theirs: [String: Any]) {
        let a = ours[creditedKey] as? [String: Int] ?? [:], b = theirs[creditedKey] as? [String: Int] ?? [:]
        if !a.isEmpty || !b.isEmpty { g[creditedKey] = a.merging(b) { max($0, $1) } }
        let ga = ours[gaveKey] as? [String: [Int]] ?? [:], gb = theirs[gaveKey] as? [String: [Int]] ?? [:]
        if !ga.isEmpty || !gb.isEmpty {
            g[gaveKey] = ga.merging(gb) { x, y in
                (0..<max(x.count, y.count)).map { max($0 < x.count ? x[$0] : 0, $0 < y.count ? y[$0] : 0) }
            }
        }
        let la = ours[latestKey] as? String ?? "", lb = theirs[latestKey] as? String ?? ""
        if !la.isEmpty || !lb.isEmpty { g[latestKey] = max(la, lb) }
    }
}
