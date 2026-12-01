import Foundation

/// One workout, reduced to what the recap needs. Built from HealthKit, but kept plain so the maths is easy to check.
struct WorkoutSummary {
    let kind: String
    let emoji: String
    let start: Date
    let duration: TimeInterval   // seconds
    let km: Double
    let kcal: Double
}

struct TypeStat: Identifiable {
    let name: String
    let emoji: String
    let count: Int
    let hours: Double
    var id: String { name }
}

struct Recap {
    var isSample = false
    let year: Int
    let count: Int
    let hours: Double
    let km: Double
    let kcal: Double
    let activeDays: Int
    let longestStreak: Int
    let topTypes: [TypeStat]
    let longest: WorkoutSummary?
    let bestMonth: String?
    let bestMonthCount: Int
    let favoriteWeekday: String?
    /// Workouts per calendar day, keyed month * 100 + day (for the year heatmap).
    let dayCounts: [Int: Int]
    /// Number of days in each of the 12 months of this year.
    let daysInMonth: [Int]

    static func make(year: Int, workouts: [WorkoutSummary], calendar: Calendar = .current) -> Recap {
        let days = Set(workouts.map { calendar.startOfDay(for: $0.start) }).sorted()
        var longestStreak = days.isEmpty ? 0 : 1
        var run = 1
        for (prev, next) in zip(days, days.dropFirst()) {
            if let expected = calendar.date(byAdding: .day, value: 1, to: prev), calendar.isDate(expected, inSameDayAs: next) {
                run += 1
                longestStreak = max(longestStreak, run)
            } else {
                run = 1
            }
        }

        var byType: [String: (emoji: String, count: Int, seconds: Double)] = [:]
        for w in workouts {
            let cur = byType[w.kind] ?? (w.emoji, 0, 0)
            byType[w.kind] = (cur.emoji, cur.count + 1, cur.seconds + w.duration)
        }
        let topTypes = byType
            .map { TypeStat(name: $0.key, emoji: $0.value.emoji, count: $0.value.count, hours: $0.value.seconds / 3600) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.hours > $1.hours }

        var byMonth: [Int: Int] = [:]
        var byWeekday: [Int: Int] = [:]
        for w in workouts {
            byMonth[calendar.component(.month, from: w.start), default: 0] += 1
            byWeekday[calendar.component(.weekday, from: w.start), default: 0] += 1
        }
        let best = byMonth.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }
        let weekday = byWeekday.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }

        var dayCounts: [Int: Int] = [:]
        for w in workouts {
            let c = calendar.dateComponents([.month, .day], from: w.start)
            dayCounts[(c.month ?? 0) * 100 + (c.day ?? 0), default: 0] += 1
        }
        let daysInMonth: [Int] = (1...12).map { month in
            guard let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
                  let range = calendar.range(of: .day, in: .month, for: first) else { return 31 }
            return range.count
        }

        return Recap(
            isSample: false,
            year: year,
            count: workouts.count,
            hours: workouts.reduce(0) { $0 + $1.duration } / 3600,
            km: workouts.reduce(0) { $0 + $1.km },
            kcal: workouts.reduce(0) { $0 + $1.kcal },
            activeDays: days.count,
            longestStreak: longestStreak,
            topTypes: Array(topTypes.prefix(3)),
            longest: workouts.max { $0.duration < $1.duration },
            bestMonth: best.map { calendar.monthSymbols[$0.key - 1] },
            bestMonthCount: best?.value ?? 0,
            favoriteWeekday: weekday.map { calendar.weekdaySymbols[$0.key - 1] },
            dayCounts: dayCounts,
            daysInMonth: daysInMonth
        )
    }
}

extension Recap {
    /// Example data for people with no workouts yet (and for App Review and screenshots). Always labelled as a sample.
    static func sample(year: Int, calendar: Calendar = .current) -> Recap {
        let kinds: [(String, String, Double, Double, Double)] = [   // name, emoji, minutes, km, kcal
            ("Running", "🏃", 38, 6.4, 420), ("Walking", "🚶", 52, 4.1, 230), ("Cycling", "🚴", 65, 21.5, 540),
            ("Strength", "🏋️", 45, 0, 260), ("Yoga", "🧘", 30, 0, 110),
        ]
        var seed: UInt64 = 2026
        func next(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
        var workouts: [WorkoutSummary] = []
        let start = calendar.date(from: DateComponents(year: year, month: 1, day: 3)) ?? .now
        var day = 0
        while day < 330 {
            let pick = [0, 0, 0, 1, 1, 2, 2, 3, 4][next(9)]
            let k = kinds[pick]
            let stretch = 0.75 + Double(next(60)) / 100
            if let date = calendar.date(byAdding: .day, value: day, to: start) {
                workouts.append(WorkoutSummary(kind: k.0, emoji: k.1, start: date, duration: k.2 * 60 * stretch, km: k.3 * stretch, kcal: k.4 * stretch))
            }
            day += [1, 1, 2, 2, 3, 4][next(6)]
        }
        var r = make(year: year, workouts: workouts, calendar: calendar)
        r.isSample = true
        return r
    }
}

enum Fmt {
    static func number(_ x: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: x.rounded())) ?? "\(Int(x))"
    }
    static func duration(_ seconds: TimeInterval) -> String {
        let m = Int(seconds / 60)
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m) min"
    }
}
