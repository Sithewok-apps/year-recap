import SwiftUI
import UIKit

/// Share cards are laid out at 360×640 points and rendered at 3× (1080×1920, story size).
struct CardFrame<Content: View>: View {
    let colors: [Color]
    let year: Int
    var sample = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("MY \(String(year)) IN SPORT")
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                    .kerning(2)
                    .opacity(0.85)
                if sample {
                    Spacer()
                    Text("SAMPLE")
                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(.white.opacity(0.25)))
                }
            }
            Spacer(minLength: 24)
            content
            Spacer(minLength: 24)
            Text("Made with Year Recap")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .opacity(0.7)
        }
        .foregroundStyle(.white)
        .padding(32)
        .frame(width: 360, height: 640, alignment: .leading)
        .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

struct BigStat: View {
    let value: String
    let label: String
    var size: CGFloat = 64
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: size, weight: .black, design: .rounded)).minimumScaleFactor(0.5).lineLimit(1)
            Text(label).font(.system(size: 18, weight: .semibold, design: .rounded)).opacity(0.9)
        }
    }
}

struct Theme: Identifiable {
    let name: String
    let palettes: [[Color]]
    var id: String { name }
}

/// A calendar of the year: one row per month, one square per day, brighter on days with a workout.
struct Heatmap: View {
    let recap: Recap
    /// Share of the year drawn so far, 0...1. The video animates this.
    var reveal: Double = 1
    private static let letters = ["J", "F", "M", "A", "M", "J", "J", "A", "S", "O", "N", "D"]

    private func level(_ month: Int, _ day: Int) -> Double {
        guard month <= recap.daysInMonth.count, day <= recap.daysInMonth[month - 1] else { return 0 }
        let shown = Double((month - 1) * 31 + day) <= reveal * 372
        let n = shown ? (recap.dayCounts[month * 100 + day] ?? 0) : 0
        if n == 0 { return 0.14 }
        return n == 1 ? 0.65 : 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(1...12, id: \.self) { month in
                HStack(spacing: 2) {
                    Text(Heatmap.letters[month - 1])
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .frame(width: 12, alignment: .leading)
                        .opacity(0.8)
                    ForEach(1...31, id: \.self) { day in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.white.opacity(level(month, day)))
                            .frame(width: 7, height: 11)
                    }
                }
            }
        }
    }
}

enum Cards {
    static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r, green: g, blue: b) }
    static let themes: [Theme] = [
        Theme(name: "Sunrise", palettes: classic),
        Theme(name: "Midnight", palettes: Array(repeating: [rgb(0.05, 0.05, 0.12), rgb(0.2, 0.15, 0.4)], count: 5)),
        Theme(name: "Forest", palettes: Array(repeating: [rgb(0.05, 0.3, 0.2), rgb(0.35, 0.55, 0.2)], count: 5)),
        Theme(name: "Ocean", palettes: Array(repeating: [rgb(0.0, 0.35, 0.6), rgb(0.0, 0.7, 0.75)], count: 5)),
        Theme(name: "Mono", palettes: Array(repeating: [rgb(0.1, 0.1, 0.1), rgb(0.35, 0.35, 0.35)], count: 5)),
    ]
    static let classic: [[Color]] = [
        [Color(red: 0.98, green: 0.45, blue: 0.09), Color(red: 0.86, green: 0.15, blue: 0.47)],
        [Color(red: 0.15, green: 0.39, blue: 0.92), Color(red: 0.49, green: 0.23, blue: 0.93)],
        [Color(red: 0.06, green: 0.6, blue: 0.5), Color(red: 0.13, green: 0.35, blue: 0.75)],
        [Color(red: 0.85, green: 0.2, blue: 0.2), Color(red: 0.95, green: 0.6, blue: 0.1)],
        [Color(red: 0.2, green: 0.2, blue: 0.3), Color(red: 0.45, green: 0.2, blue: 0.6)],
    ]

    @ViewBuilder static func totals(_ r: Recap, _ p: [[Color]]) -> some View {
        CardFrame(colors: p[0], year: r.year, sample: r.isSample) {
            VStack(alignment: .leading, spacing: 22) {
                BigStat(value: Fmt.number(Double(r.count)), label: r.count == 1 ? "workout" : "workouts", size: 96)
                BigStat(value: Fmt.number(r.hours), label: "hours moving")
                if r.km >= 1 { BigStat(value: Fmt.number(r.km), label: "kilometres") }
                if r.kcal >= 1 { BigStat(value: Fmt.number(r.kcal), label: "calories burned", size: 44) }
            }
        }
    }

    @ViewBuilder static func favourites(_ r: Recap, _ p: [[Color]]) -> some View {
        CardFrame(colors: p[1], year: r.year, sample: r.isSample) {
            VStack(alignment: .leading, spacing: 20) {
                Text("My top activities").font(.system(size: 30, weight: .black, design: .rounded))
                ForEach(Array(r.topTypes.enumerated()), id: \.element.id) { i, t in
                    HStack(spacing: 14) {
                        Text(t.emoji).font(.system(size: i == 0 ? 56 : 40))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.name).font(.system(size: i == 0 ? 30 : 24, weight: .heavy, design: .rounded))
                            Text("\(t.count)× · \(Fmt.number(t.hours)) h").font(.system(size: 17, weight: .semibold, design: .rounded)).opacity(0.9)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder static func longest(_ r: Recap, _ p: [[Color]]) -> some View {
        CardFrame(colors: p[2], year: r.year, sample: r.isSample) {
            VStack(alignment: .leading, spacing: 18) {
                Text("My longest session").font(.system(size: 30, weight: .black, design: .rounded))
                if let w = r.longest {
                    Text(w.emoji).font(.system(size: 90))
                    BigStat(value: Fmt.duration(w.duration), label: w.kind, size: 72)
                    if w.km >= 0.1 {
                        Text(String(format: "%.1f km", w.km)).font(.system(size: 26, weight: .bold, design: .rounded))
                    }
                    Text(w.start.formatted(date: .long, time: .omitted)).font(.system(size: 18, weight: .semibold, design: .rounded)).opacity(0.9)
                }
            }
        }
    }

    @ViewBuilder static func rhythm(_ r: Recap, _ p: [[Color]]) -> some View {
        CardFrame(colors: p[3], year: r.year, sample: r.isSample) {
            VStack(alignment: .leading, spacing: 24) {
                Text("My rhythm").font(.system(size: 30, weight: .black, design: .rounded))
                if let m = r.bestMonth { BigStat(value: m, label: "best month · \(r.bestMonthCount) workouts", size: 56) }
                if let d = r.favoriteWeekday { BigStat(value: d, label: "most active weekday", size: 56) }
            }
        }
    }

    @ViewBuilder static func consistency(_ r: Recap, _ p: [[Color]]) -> some View {
        CardFrame(colors: p[4], year: r.year, sample: r.isSample) {
            VStack(alignment: .leading, spacing: 24) {
                Text("Showing up").font(.system(size: 30, weight: .black, design: .rounded))
                BigStat(value: Fmt.number(Double(r.activeDays)), label: "active days", size: 96)
                BigStat(value: "\(r.longestStreak)", label: r.longestStreak == 1 ? "day best streak" : "days in a row, best streak")
            }
        }
    }

    @ViewBuilder static func heatmap(_ r: Recap, _ p: [[Color]]) -> some View {
        CardFrame(colors: p[0], year: r.year, sample: r.isSample) {
            VStack(alignment: .leading, spacing: 18) {
                Text("Every day I moved").font(.system(size: 30, weight: .black, design: .rounded))
                Heatmap(recap: r)
                BigStat(value: Fmt.number(Double(r.activeDays)), label: "active days", size: 72)
            }
        }
    }

    /// One image with every card on it, for people who post a single picture.
    @ViewBuilder static func collage(_ r: Recap, _ p: [[Color]], images: [UIImage]) -> some View {
        let rows: [[UIImage]] = stride(from: 0, to: min(images.count, 6), by: 3).map { Array(images[$0..<min($0 + 3, images.count)]) }
        CardFrame(colors: p[4], year: r.year, sample: r.isSample) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(rows.indices, id: \.self) { i in
                    HStack(spacing: 8) {
                        ForEach(rows[i].indices, id: \.self) { j in
                            Image(uiImage: rows[i][j]).resizable().interpolation(.high).aspectRatio(9.0 / 16.0, contentMode: .fit)
                                .frame(width: 93).clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
        }
    }

    static func change(_ now: Double, _ before: Double) -> String {
        guard before > 0 else { return now > 0 ? "new" : "–" }
        let pct = Int(((now - before) / before * 100).rounded())
        return pct > 0 ? "+\(pct)%" : (pct < 0 ? "\(pct)%" : "same")
    }

    /// (label, this year, last year); kilometres only when either year has distance.
    static func comparisonRows(_ r: Recap, _ last: YearTotals) -> [(String, Double, Double)] {
        var rows: [(String, Double, Double)] = [("workouts", Double(r.count), Double(last.count)), ("hours", r.hours, last.hours)]
        if max(r.km, last.km) >= 1 { rows.append(("km", r.km, last.km)) }
        rows.append(("active days", Double(r.activeDays), Double(last.activeDays)))
        return rows
    }

    @ViewBuilder static func comparison(_ r: Recap, _ last: YearTotals, _ p: [[Color]]) -> some View {
        let rows = comparisonRows(r, last)
        CardFrame(colors: p[1], year: r.year, sample: r.isSample) {
            VStack(alignment: .leading, spacing: 20) {
                Text("\(String(r.year)) vs \(String(last.year))").font(.system(size: 30, weight: .black, design: .rounded))
                ForEach(rows.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(Fmt.number(rows[i].1)).font(.system(size: 44, weight: .black, design: .rounded))
                            Text(change(rows[i].1, rows[i].2)).font(.system(size: 24, weight: .heavy, design: .rounded)).opacity(0.9)
                        }
                        Text("\(rows[i].0) · \(Fmt.number(rows[i].2)) in \(String(last.year))")
                            .font(.system(size: 15, weight: .semibold, design: .rounded)).opacity(0.85)
                    }
                }
            }
        }
    }

    /// The free extra: every free card on one image, for people who post a single picture.
    @MainActor static func renderCollage(_ r: Recap, theme: Theme = themes[0], cards: [UIImage]) -> UIImage? {
        let renderer = ImageRenderer(content: collage(r, theme.palettes, images: cards).environment(\.colorScheme, .light))
        renderer.scale = 3
        return renderer.uiImage
    }

    /// The Pro cards: this year vs last year (when Health has last year), and the year heatmap.
    @MainActor static func renderPro(_ r: Recap, theme: Theme = themes[0]) -> [UIImage] {
        let p = theme.palettes
        var views: [AnyView] = []
        if let last = r.lastYear, last.count > 0 { views.append(AnyView(comparison(r, last, p))) }
        views.append(AnyView(heatmap(r, p)))
        return views.compactMap { v in
            let renderer = ImageRenderer(content: v.environment(\.colorScheme, .light))
            renderer.scale = 3
            return renderer.uiImage
        }
    }

    /// All cards for a recap, rendered to images for display and sharing.
    @MainActor static func render(_ r: Recap, theme: Theme = themes[0]) -> [UIImage] {
        let p = theme.palettes
        var views: [AnyView] = [AnyView(totals(r, p)), AnyView(favourites(r, p))]
        if r.longest != nil { views.append(AnyView(longest(r, p))) }
        views.append(AnyView(rhythm(r, p)))
        views.append(AnyView(consistency(r, p)))
        return views.compactMap { v in
            let renderer = ImageRenderer(content: v.environment(\.colorScheme, .light))
            renderer.scale = 3
            return renderer.uiImage
        }
    }
}
