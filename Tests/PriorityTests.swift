import Foundation

@main enum PriorityTests {
    static func main() {
        func expect(_ value: Bool, _ message: String) { testCheck(value, message) }
        var p = Preferences()
        let normal = p.plans[0], quick = p.plans[1]
        let collisions: [(Double, Double, UUID)] = [(300, 51, normal.id), (351, 51, normal.id), (352, 51, quick.id), (0, 0, normal.id)]
        for (normalLeft, quickLeft, expected) in collisions {
            var forecast = Scheduler(); forecast.reset(p.plans)
            forecast.remaining[normal.id] = normalLeft; forecast.remaining[quick.id] = quickLeft
            let untouched = forecast.remaining
            expect(forecast.next(p.plans)?.id == expected, "Upcoming must account for the priority collision window, including its exact boundary")
            expect(forecast.remaining == untouched, "Forecasting must not advance, skip, or reset countdowns")
            var actual: BreakPlan?
            for _ in 0..<1000 {
                actual = forecast.tick(seconds: 1, idle: 0, preferences: p)
                if actual != nil { break }
            }
            expect(actual?.id == expected, "The predicted break must match the first break actually delivered")
        }
        var pausedForecast = Scheduler(); pausedForecast.reset(p.plans)
        pausedForecast.remaining[normal.id] = 300; pausedForecast.remaining[quick.id] = 51
        pausedForecast.pauseBreak(normal.id)
        expect(pausedForecast.next(p.plans)?.id == quick.id, "A paused higher-priority break must not suppress the forecast")
        pausedForecast.resumeBreak(normal.id); pausedForecast.postpone(normal, minutes: 1)
        expect(pausedForecast.next(p.plans)?.id == normal.id, "A postponed higher-priority break must remain upcoming")
        var s = Scheduler(); s.reset(p.plans)
        s.remaining[normal.id] = 600
        s.finish(quick, plans: p.plans, elapsed: 20)
        expect(s.waitingFor[quick.id] == normal.id && s.remaining[quick.id] == 1180, "Completed Quick waits for the upcoming higher-priority Normal")
        expect(s.next(p.plans)?.id == normal.id, "Next countdown excludes waiting breaks")
        expect(s.tick(seconds: 599, idle: 0, preferences: p) == nil && s.remaining[quick.id] == 1180, "Waiting countdown stays frozen before the higher break starts")
        expect(s.tick(seconds: 1, idle: 0, preferences: p)?.id == normal.id, "Higher break still starts on time")
        _ = s.tick(seconds: 300, idle: 0, preferences: p)
        expect(s.remaining[quick.id] == 1180 && s.waitingFor[quick.id] == normal.id, "Waiting includes the higher break's full duration")
        s.finish(normal, plans: p.plans, elapsed: 300)
        expect(s.waitingFor[quick.id] == nil && s.remaining[quick.id] == 1180, "Completion releases the preserved countdown")
        _ = s.tick(seconds: 60, idle: 0, preferences: p)
        expect(s.remaining[quick.id] == 1120, "Countdown resumes after higher completion")

        s.reset(p.plans); s.remaining[normal.id] = 1200
        s.finish(quick, plans: p.plans, elapsed: 20)
        expect(s.waitingFor.isEmpty, "A higher break scheduled after the new countdown does not hold it")
        s.remaining[normal.id] = 600; s.finish(quick, plans: p.plans)
        p.idleMode = .credit
        _ = s.tick(seconds: 30, idle: 1000, preferences: p)
        expect(s.remaining[quick.id] == 1200, "Idle credit leaves a waiting countdown unchanged")
        s.paused = true; _ = s.tick(seconds: 30, idle: 0, preferences: p)
        expect(s.waitingFor[quick.id] == normal.id && s.remaining[quick.id] == 1200, "Pause preserves the priority wait")
        s.paused = false; s.postpone(normal, minutes: 20)
        expect(s.waitingFor[quick.id] == normal.id, "Postponing the higher break retains the wait")
        s.skip(normal)
        expect(s.waitingFor.isEmpty, "Skipping the awaited occurrence releases dependent countdowns")

        for change in 0..<3 {
            var changed = p
            s.reset(p.plans); s.remaining[normal.id] = 600; s.finish(quick, plans: p.plans)
            if change == 0 { changed.plans[0].enabled = false }
            if change == 1 { changed.plans.removeFirst() }
            if change == 2 { changed.plans.reverse() }
            s.synchronize(changed.plans)
            expect(s.waitingFor.isEmpty && s.remaining[quick.id] == 1200, "Disable, delete, and priority reversal release obsolete waits without resetting countdowns")
        }
        p.plans.reverse(); s.reset(p.plans)
        s.remaining[normal.id] = 0; s.remaining[quick.id] = 0
        expect(s.tick(seconds: 1, idle: 0, preferences: p)?.id == quick.id, "User order wins over duration when breaks are simultaneously due")
        s.finish(quick, plans: p.plans, elapsed: 20)
        expect(s.waitingFor[quick.id] == nil, "Top-priority break never waits for a lower break")

        let medium = BreakPlan(name: "Stretch", interval: 800, duration: 30)
        p.plans = [normal, medium, quick]; s.reset(p.plans)
        s.remaining[normal.id] = 500; s.remaining[medium.id] = 100
        s.finish(quick, plans: p.plans)
        expect(s.waitingFor[quick.id] == normal.id, "Among upcoming higher breaks, the most significant one controls the wait")
        s.waitingFor = [medium.id: normal.id]; s.remaining[normal.id] = 1000; s.remaining[medium.id] = 600
        s.finish(quick, plans: p.plans, elapsed: 20)
        expect(s.waitingFor[quick.id] == normal.id, "Transitive waits remain ordered without cycles")
        s.remaining[normal.id] = 1300
        s.finish(quick, plans: p.plans, elapsed: 20)
        expect(s.waitingFor[quick.id] == nil, "An already-waiting higher break cannot falsely appear to start earlier")

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        s.reset(p.plans)
        s.remaining[normal.id] = 2000; s.remaining[quick.id] = 120
        s.postpone(medium, minutes: 5)
        _ = s.tick(seconds: 60, idle: 0, preferences: p)
        expect(s.remaining[normal.id] == 1940 && s.remaining[medium.id] == 240 && s.remaining[quick.id] == 120,
               "Postpone freezes even an earlier lower countdown while higher priorities keep counting")
        s.postpone(normal, minutes: 5)
        let overlappingPostponements = try! JSONDecoder().decode(SavedSchedule.self, from: JSONEncoder().encode(s.savedSchedule(plans: p.plans, now: now)))
        _ = s.restore(overlappingPostponements, plans: p.plans, now: now.addingTimeInterval(60))
        expect(s.remaining[normal.id] == 240 && s.remaining[medium.id] == 240 && s.remaining[quick.id] == 120,
               "Relaunch advances only the higher of two postponed countdowns")
        expect(s.tick(seconds: 240, idle: 0, preferences: p)?.id == normal.id, "The postponed higher break starts after its delay")
        _ = s.tick(seconds: 300, idle: 0, preferences: p)
        expect(s.remaining[quick.id] == 120, "The lower countdown stays frozen throughout the higher break")
        s.finish(normal, plans: p.plans, elapsed: 300)
        expect(s.priorityBlocker(for: quick, plans: p.plans)?.id == medium.id, "Finishing the first break leaves the second postponement in effect")
        _ = s.tick(seconds: 60, idle: 0, preferences: p)
        expect(s.remaining[medium.id] == 180 && s.remaining[quick.id] == 120, "The lower timer stays frozen during the second postponement")
        s.skip(medium)
        _ = s.tick(seconds: 1, idle: 0, preferences: p)
        expect(s.priorityBlocker(for: quick, plans: p.plans) == nil && s.remaining[quick.id] == 119, "Skipping the postponed break releases the lower countdown")
        s.postpone(normal, minutes: 5)
        s.pauseBreak(normal.id, until: now.addingTimeInterval(900))
        expect(s.priorityBlocker(for: quick, plans: p.plans) == nil, "A separate timed Pause releases the postponement hold")
        s.resumeBreak(normal.id)

        p.plans = [normal, medium, quick]; s.reset(p.plans)
        s.waitingFor[quick.id] = medium.id
        s.remaining[medium.id] = 10; s.activeID = normal.id
        let beforeCover = s.remaining, beforeWaits = s.waitingFor
        _ = s.tick(seconds: 20, idle: 0, preferences: p)
        expect(s.remaining == beforeCover && s.waitingFor == beforeWaits, "An active cover cannot advance or absorb another scheduled break")
        s.finish(normal, plans: p.plans, elapsed: 300)
        expect(s.waitingFor[quick.id] == medium.id && s.remaining[medium.id] == 10, "Unfinished higher-priority breaks keep their countdowns and dependents")
        s.finish(medium, plans: p.plans, elapsed: 30)
        expect(s.waitingFor[quick.id] == nil, "Taking the actual awaited break releases its dependents")
        p.plans = [normal, quick]; s.reset(p.plans); s.remaining[normal.id] = 600
        s.finish(quick, plans: p.plans, elapsed: 20)
        let saved = try! JSONDecoder().decode(SavedSchedule.self, from: JSONEncoder().encode(s.savedSchedule(plans: p.plans, now: now)))
        var restored = Scheduler()
        _ = restored.restore(saved, plans: p.plans, now: now.addingTimeInterval(60))
        expect(restored.remaining[quick.id] == 1180 && restored.remaining[normal.id] == 540 && restored.waitingFor[quick.id] == normal.id, "Waiting persists while only running countdowns advance across quit")
        _ = restored.restore(saved, plans: p.plans, now: now.addingTimeInterval(3600))
        expect(restored.remaining[quick.id] == 1180 && restored.waitingFor[quick.id] == normal.id, "Missed higher breaks create no fake completion and keep the wait")
        var legacySaved = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as! [String: Any]
        var countdowns = legacySaved["countdowns"] as! [[String: Any]]
        for index in countdowns.indices { countdowns[index].removeValue(forKey: "waitingFor") }
        legacySaved["countdowns"] = countdowns
        let legacySchedule = try! JSONDecoder().decode(SavedSchedule.self, from: JSONSerialization.data(withJSONObject: legacySaved))
        _ = restored.restore(legacySchedule, plans: p.plans, now: now)
        expect(restored.waitingFor.isEmpty, "Older schedules migrate without invented waits")

        p.plans = [quick, medium, normal]
        var legacy = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as! [String: Any]
        legacy.removeValue(forKey: "priorityOrderVersion")
        var migrated = try! JSONDecoder().decode(Preferences.self, from: JSONSerialization.data(withJSONObject: legacy))
        migrated.migratePriorityOrder()
        expect(migrated.plans.map(\.id) == [normal.id, medium.id, quick.id], "Existing breaks initially sort by duration, most significant first")
        migrated.plans.reverse()
        var customOrder = try! JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(migrated))
        customOrder.migratePriorityOrder()
        expect(customOrder.plans == migrated.plans, "A saved user order is never resorted")
        print("Priority tests passed: completion waits, full-duration release, user order, idle/pause, postponement, skip, disable/delete/reorder, transitive waits, quit persistence, and migration")
    }
}
