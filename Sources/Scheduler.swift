import Foundation

/// A single deadline includes both fades; late callbacks cannot extend a break.
struct BreakTiming {
    enum Phase { case arriving, resting, returning, finished }
    let duration: Double
    let fade: Double
    init(duration: Double, fade: Double) {
        self.duration = duration.isFinite ? max(0, duration) : 0
        self.fade = fade.isFinite ? max(0, min(fade, self.duration / 2)) : 0
    }
    func remaining(after elapsed: Double) -> Double { max(0, duration - max(0, elapsed)) }
    func phase(after elapsed: Double) -> Phase {
        if elapsed >= duration { return .finished }
        if elapsed < fade { return .arriving }
        if elapsed >= duration - fade { return .returning }
        return .resting
    }
}

struct BreakPlan: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var interval: Double
    var duration: Double
    var enabled: Bool = true
    var allowSkipping: Bool = true
    var allowPostponing: Bool = true
    static let defaults = [
        BreakPlan(name: "Normal", interval: 3600, duration: 300),
        BreakPlan(name: "Quick", interval: 1200, duration: 20)
    ]
}

extension BreakPlan {
    private enum CodingKeys: String, CodingKey {
        case id, name, interval, duration, enabled, allowSkipping, allowPostponing
    }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try values.decode(UUID.self, forKey: .id),
            name: try values.decode(String.self, forKey: .name),
            interval: try values.decode(Double.self, forKey: .interval),
            duration: try values.decode(Double.self, forKey: .duration),
            enabled: try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? true,
            allowSkipping: try values.decodeIfPresent(Bool.self, forKey: .allowSkipping) ?? true,
            allowPostponing: try values.decodeIfPresent(Bool.self, forKey: .allowPostponing) ?? true
        )
    }
}

enum IdleMode: String, Codable, CaseIterable {
    case credit, pause, ignore
    var title: String {
        switch self { case .credit: return "Give credit for time away"; case .pause: return "Pause the countdown"; case .ignore: return "Keep counting" }
    }
}

struct Preferences: Codable {
    var plans = BreakPlan.defaults
    var priorityOrderVersion: Int? = 1
    var idleMode: IdleMode = .credit
    var idleThreshold: Double = 60
    var fadeSeconds: Double = 5
    var postpone1: Double = 5
    var postpone2: Double = 10
    var skipMeetingApps = true
    var sound = false
    var workHoursOnly = false
    var weekdaysOnly = false
    var startHour = 8
    var endHour = 17
    var dimOpacity: Double = 0.94
    // Optional storage lets existing preferences decode without losing saved
    // schedules. Missing values preserve the previous, visible menu bar default.
    var showMenuBarCountdown: Bool? = true
    var menuBarCountdownVisible: Bool {
        get { showMenuBarCountdown ?? true }
        set { showMenuBarCountdown = newValue }
    }

    mutating func migratePriorityOrder() {
        guard priorityOrderVersion == nil else { return }
        plans = plans.enumerated().sorted {
            $0.element.duration == $1.element.duration ? $0.offset < $1.offset : $0.element.duration > $1.element.duration
        }.map(\.element)
        priorityOrderVersion = 1
    }
}

/// Detect the return from one continuous idle period. Keep this separate from
/// sleep and from Scheduler's gradual credit policy; reset only once on input.
struct IdleRestTracker {
    private var previousIdle: Double?

    mutating func reset() { previousIdle = nil }

    mutating func returnedAfterIdle(seconds: Double, preferences: Preferences) -> Double? {
        guard seconds.isFinite, seconds >= 0, preferences.idleMode != .ignore else {
            reset(); return nil
        }
        defer { previousIdle = seconds }
        guard let previousIdle, seconds + 0.01 < previousIdle,
              previousIdle >= preferences.idleThreshold else { return nil }
        let restAfterThreshold = previousIdle - preferences.idleThreshold
        return restAfterThreshold > 0 ? restAfterThreshold : nil
    }
}

struct BreakPause: Codable, Equatable {
    var until: Date?
}

/// Measures work rather than wall-clock deadlines. Actual sleep is handled by the app's sleep notifications.
struct Scheduler {
    var remaining: [UUID: Double] = [:]
    var paused = false
    var activeID: UUID?
    var waitingFor: [UUID: UUID] = [:]
    var postponed: Set<UUID> = []
    var breakPauses: [UUID: BreakPause] = [:]

    func isBreakPaused(_ id: UUID) -> Bool { breakPauses[id] != nil }
    mutating func pauseBreak(_ id: UUID, until: Date? = nil) {
        guard activeID != id else { return }
        breakPauses[id] = BreakPause(until: until)
        postponed.remove(id)
        waitingFor = waitingFor.filter { $0.value != id }
    }
    mutating func resumeBreak(_ id: UUID) { breakPauses[id] = nil }
    @discardableResult mutating func expireBreakPauses(now: Date = Date()) -> [UUID: Date] {
        var expired: [UUID: Date] = [:]
        for (id, pause) in breakPauses {
            if let until = pause.until, now >= until { expired[id] = until }
        }
        for id in expired.keys { breakPauses[id] = nil }
        return expired
    }

    mutating func synchronize(_ plans: [BreakPlan]) {
        let ids = Set(plans.map(\.id))
        remaining = remaining.filter { ids.contains($0.key) }
        breakPauses = breakPauses.filter { ids.contains($0.key) }
        if !postponed.isEmpty { postponed.formIntersection(plans.lazy.filter(\.enabled).map(\.id)) }
        for plan in plans where remaining[plan.id] == nil { remaining[plan.id] = plan.interval }
        let positions = Dictionary(uniqueKeysWithValues: plans.enumerated().map { ($0.element.id, $0.offset) })
        waitingFor = waitingFor.filter { entry in
            guard let source = positions[entry.key], let target = positions[entry.value] else { return false }
            return target < source && plans[target].enabled && !isBreakPaused(entry.value)
        }
    }
    mutating func reset(_ plans: [BreakPlan], preservingDisabled: Bool = false) {
        postponed.removeAll()
        waitingFor = preservingDisabled ? waitingFor.filter { entry in plans.contains { $0.id == entry.key && !$0.enabled } } : [:]
        remaining = Dictionary(uniqueKeysWithValues: plans.map { ($0.id, preservingDisabled && !$0.enabled ? remaining[$0.id, default: $0.interval] : $0.interval) })
        synchronize(plans)
    }
    mutating func resetAfterRest(seconds: Double, plans: [BreakPlan]) {
        guard seconds.isFinite, seconds > 0 else { return }
        let rested = Set(plans.filter { $0.duration.isFinite && $0.duration > 0 && seconds >= $0.duration }.map(\.id))
        for plan in plans where rested.contains(plan.id) { remaining[plan.id] = plan.interval }
        postponed.subtract(rested)
        // Rest has satisfied these breaks, including disabled/custom plans.
        // Release their own waits and anything waiting for them to finish.
        waitingFor = waitingFor.filter { !rested.contains($0.key) && !rested.contains($0.value) }
    }
    mutating func postpone(_ plan: BreakPlan, minutes: Double) {
        waitingFor[plan.id] = nil
        remaining[plan.id] = minutes * 60
        if plan.enabled && !isBreakPaused(plan.id) { postponed.insert(plan.id) }
    }
    mutating func skip(_ plan: BreakPlan) {
        postponed.remove(plan.id)
        waitingFor[plan.id] = nil
        waitingFor = waitingFor.filter { $0.value != plan.id }
        remaining[plan.id] = plan.interval
    }
    private mutating func satisfy(_ plan: BreakPlan, with coveringBreak: UUID) {
        let dependents = waitingFor.filter { $0.value == plan.id }.map(\.key)
        skip(plan)
        // A lower break absorbed by a higher one is satisfied when that cover ends.
        for id in dependents { waitingFor[id] = coveringBreak }
    }
    mutating func finish(_ plan: BreakPlan, plans: [BreakPlan] = [], elapsed: Double = 0) {
        activeID = nil
        postponed.remove(plan.id)
        waitingFor[plan.id] = nil
        waitingFor = waitingFor.filter { $0.value != plan.id }
        // Preserve start-to-start cadence instead of adding the rest duration to every interval.
        remaining[plan.id] = max(1, plan.interval - elapsed)
        guard plan.enabled, !isBreakPaused(plan.id), let index = plans.firstIndex(where: { $0.id == plan.id }) else { return }
        if let higher = plans[..<index].first(where: { $0.enabled && !isBreakPaused($0.id) && timeUntilStart($0, plans: plans) <= remaining[plan.id]! }) {
            waitingFor[plan.id] = higher.id
        }
    }
    func timeUntilStart(_ plan: BreakPlan, plans: [BreakPlan]) -> Double {
        guard !isBreakPaused(plan.id) else { return .infinity }
        let left = remaining[plan.id, default: plan.interval]
        guard let blocker = priorityBlocker(for: plan, plans: plans) else { return left }
        return timeUntilStart(blocker, plans: plans) + blocker.duration + left
    }
    func priorityBlocker(for plan: BreakPlan, plans: [BreakPlan]) -> BreakPlan? {
        let wait = waitingFor[plan.id]
        guard wait != nil || !postponed.isEmpty,
              let index = plans.firstIndex(where: { $0.id == plan.id }) else { return nil }
        return plans[..<index].first { candidate in
            candidate.enabled && !isBreakPaused(candidate.id) && (candidate.id == wait || postponed.contains(candidate.id))
        }
    }
    private func countingPlans(_ plans: [BreakPlan]) -> [BreakPlan] {
        var counting: [BreakPlan] = []
        for plan in plans where plan.enabled && !isBreakPaused(plan.id) {
            if waitingFor[plan.id] == nil { counting.append(plan) }
            // A postponed break holds all lower priority timers, including other postponements.
            if postponed.contains(plan.id) { break }
        }
        return counting
    }
    func next(_ plans: [BreakPlan]) -> BreakPlan? {
        // A shorter countdown may be suppressed at its deadline by the
        // five-minute priority window. Forecast the break that will be shown.
        countingPlans(plans).filter {
            !suppressedByHigherPriority($0, plans: plans, after: max(0, remaining[$0.id, default: $0.interval]))
        }.min { remaining[$0.id, default: $0.interval] < remaining[$1.id, default: $1.interval] }
    }
    private func suppressedByHigherPriority(_ plan: BreakPlan, plans: [BreakPlan], after delay: Double) -> Bool {
        guard let index = plans.firstIndex(where: { $0.id == plan.id }) else { return false }
        return plans[..<index].contains {
            $0.enabled && !isBreakPaused($0.id) && timeUntilStart($0, plans: plans) <= delay + 300
        }
    }
    mutating func tick(seconds dt: Double, idle: Double, preferences p: Preferences, excluded: Bool = false, available: Bool = true, now: Date = Date()) -> BreakPlan? {
        synchronize(p.plans)
        let expired = expireBreakPauses(now: now)
        guard !paused, activeID == nil, available, dt > 0 else { return nil }
        // A delayed callback can be caused by background throttling, not just sleep.
        // Keep elapsed work time so an overdue break can still be delivered.
        let isIdle = p.idleMode != .ignore && idle >= p.idleThreshold
        let runnable = countingPlans(p.plans)
        for plan in runnable {
            let counting = expired[plan.id].map { min(dt, max(0, now.timeIntervalSince($0))) } ?? dt
            if isIdle {
                if p.idleMode == .credit && idle >= p.idleThreshold * 2 {
                    remaining[plan.id] = min(plan.interval, remaining[plan.id, default: plan.interval] + counting)
                }
            } else { remaining[plan.id] = max(0, remaining[plan.id, default: plan.interval] - counting) }
        }
        guard !isIdle else { return nil }
        let due = runnable.filter { remaining[$0.id, default: $0.interval] <= 0 }
        guard let candidate = due.first else { return nil }
        if excluded {
            for plan in due { skip(plan) }
            return nil
        }
        // Keep the five-minute collision window, using the user's priority order.
        if suppressedByHigherPriority(candidate, plans: p.plans, after: 0) {
            skip(candidate)
            return nil
        }
        for plan in due where plan.id != candidate.id { satisfy(plan, with: candidate.id) }
        activeID = candidate.id
        return candidate
    }
}

struct SavedCountdown: Codable {
    var id: UUID
    var remaining: Double
    var interval: Double
    var enabled: Bool
    var waitingFor: UUID? = nil
    var postponed: Bool? = nil
}

/// Saves relative countdowns with a timestamp so elapsed time can be applied after relaunch.
struct SavedSchedule: Codable {
    var savedAt: Date
    var countdowns: [SavedCountdown]
    var paused: Bool
    var pauseUntil: Date?
    var breakPauses: [UUID: BreakPause]? = nil
}

extension Scheduler {
    func savedSchedule(plans: [BreakPlan], now: Date = Date(), pauseUntil: Date? = nil, activeElapsed: Double = 0) -> SavedSchedule {
        let countdowns = plans.map { plan in
            let value = plan.id == activeID ? max(1, plan.interval - max(0, activeElapsed)) : remaining[plan.id, default: plan.interval]
            let isPostponed = plan.id != activeID && postponed.contains(plan.id)
            return SavedCountdown(id: plan.id, remaining: value, interval: plan.interval, enabled: plan.enabled,
                                  waitingFor: waitingFor[plan.id], postponed: isPostponed ? true : nil)
        }
        return SavedSchedule(savedAt: now, countdowns: countdowns, paused: paused, pauseUntil: pauseUntil, breakPauses: breakPauses.isEmpty ? nil : breakPauses)
    }
    mutating func restore(_ saved: SavedSchedule, plans: [BreakPlan], now: Date = Date()) -> Date? {
        reset(plans); activeID = nil
        let savedBreakPauses = saved.breakPauses ?? [:]
        breakPauses = savedBreakPauses
        let elapsed = max(0, now.timeIntervalSince(saved.savedAt))
        let countingSeconds: Double
        let restoredPauseUntil: Date?
        if saved.paused {
            if let until = saved.pauseUntil, now >= until {
                paused = false; restoredPauseUntil = nil
                countingSeconds = min(elapsed, max(0, now.timeIntervalSince(until)))
            } else {
                paused = true; restoredPauseUntil = saved.pauseUntil; countingSeconds = 0
            }
        } else { paused = false; restoredPauseUntil = nil; countingSeconds = elapsed }
        for plan in plans {
            if let savedPlan = saved.countdowns.first(where: { $0.id == plan.id }), savedPlan.interval == plan.interval,
               savedPlan.remaining.isFinite, savedPlan.remaining >= 0 {
                waitingFor[plan.id] = savedPlan.waitingFor
                if savedPlan.postponed == true && savedPlan.enabled && !isBreakPaused(plan.id) { postponed.insert(plan.id) }
            }
        }
        synchronize(plans)
        // Drop waits targeting a saved per-break pause even if it expired while quit.
        expireBreakPauses(now: now)
        let countingIDs = Set(countingPlans(plans).map(\.id))
        for plan in plans {
            guard let value = saved.countdowns.first(where: { $0.id == plan.id }),
                  value.interval == plan.interval,
                  value.remaining.isFinite, value.remaining >= 0 else { continue }
            let advance = value.enabled && countingIDs.contains(plan.id)
            let breakCountingSeconds = savedBreakPauses[plan.id]?.until.map { min(countingSeconds, max(0, now.timeIntervalSince($0))) } ?? countingSeconds
            let timeLeft = value.remaining - (advance ? breakCountingSeconds : 0)
            // A break that was missed while the app was quit starts a fresh interval.
            // Relaunch never invents completed/skipped breaks or an interruption backlog.
            remaining[plan.id] = advance && timeLeft <= 0 ? plan.interval : max(0, timeLeft)
        }
        return restoredPauseUntil
    }
}

func clockText(_ seconds: Double) -> String {
    let value = max(0, Int(ceil(seconds)))
    if value >= 3600 { return String(format: "%d:%02d:%02d", value / 3600, (value % 3600) / 60, value % 60) }
    return String(format: "%02d:%02d", value / 60, value % 60)
}
