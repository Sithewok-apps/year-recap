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

        return Recap(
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
            favoriteWeekday: weekday.map { calendar.weekdaySymbols[$0.key - 1] }
        )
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
