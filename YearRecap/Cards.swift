import SwiftUI
import UIKit

/// Share cards are laid out at 360×640 points and rendered at 3× (1080×1920, story size).
struct CardFrame<Content: View>: View {
    let colors: [Color]
    let year: Int
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("MY \(String(year)) IN SPORT")
                .font(.system(size: 15, weight: .heavy, design: .rounded))
                .kerning(2)
                .opacity(0.85)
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

enum Cards {
    static let palettes: [[Color]] = [
        [Color(red: 0.98, green: 0.45, blue: 0.09), Color(red: 0.86, green: 0.15, blue: 0.47)],
        [Color(red: 0.15, green: 0.39, blue: 0.92), Color(red: 0.49, green: 0.23, blue: 0.93)],
        [Color(red: 0.06, green: 0.6, blue: 0.5), Color(red: 0.13, green: 0.35, blue: 0.75)],
        [Color(red: 0.85, green: 0.2, blue: 0.2), Color(red: 0.95, green: 0.6, blue: 0.1)],
        [Color(red: 0.2, green: 0.2, blue: 0.3), Color(red: 0.45, green: 0.2, blue: 0.6)],
    ]

    @ViewBuilder static func totals(_ r: Recap) -> some View {
        CardFrame(colors: palettes[0], year: r.year) {
            VStack(alignment: .leading, spacing: 22) {
                BigStat(value: Fmt.number(Double(r.count)), label: r.count == 1 ? "workout" : "workouts", size: 96)
                BigStat(value: Fmt.number(r.hours), label: "hours moving")
                if r.km >= 1 { BigStat(value: Fmt.number(r.km), label: "kilometres") }
                if r.kcal >= 1 { BigStat(value: Fmt.number(r.kcal), label: "calories burned", size: 44) }
            }
        }
    }

    @ViewBuilder static func favourites(_ r: Recap) -> some View {
        CardFrame(colors: palettes[1], year: r.year) {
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

    @ViewBuilder static func longest(_ r: Recap) -> some View {
        CardFrame(colors: palettes[2], year: r.year) {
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

    @ViewBuilder static func rhythm(_ r: Recap) -> some View {
        CardFrame(colors: palettes[3], year: r.year) {
            VStack(alignment: .leading, spacing: 24) {
                Text("My rhythm").font(.system(size: 30, weight: .black, design: .rounded))
                if let m = r.bestMonth { BigStat(value: m, label: "best month · \(r.bestMonthCount) workouts", size: 56) }
                if let d = r.favoriteWeekday { BigStat(value: d, label: "favourite day to move", size: 56) }
            }
        }
    }

    @ViewBuilder static func consistency(_ r: Recap) -> some View {
        CardFrame(colors: palettes[4], year: r.year) {
            VStack(alignment: .leading, spacing: 24) {
                Text("Showing up").font(.system(size: 30, weight: .black, design: .rounded))
                BigStat(value: Fmt.number(Double(r.activeDays)), label: "active days", size: 96)
                BigStat(value: "\(r.longestStreak)", label: r.longestStreak == 1 ? "day best streak" : "days in a row, best streak")
            }
        }
    }

    /// All cards for a recap, rendered to images for display and sharing.
    @MainActor static func render(_ r: Recap) -> [UIImage] {
        var views: [AnyView] = [AnyView(totals(r)), AnyView(favourites(r))]
        if r.longest != nil { views.append(AnyView(longest(r))) }
        views.append(AnyView(rhythm(r)))
        views.append(AnyView(consistency(r)))
        return views.compactMap { v in
            let renderer = ImageRenderer(content: v.environment(\.colorScheme, .light))
            renderer.scale = 3
            return renderer.uiImage
        }
    }
}
