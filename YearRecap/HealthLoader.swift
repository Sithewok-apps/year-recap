import Foundation
import HealthKit

enum LoadError: LocalizedError {
    case unavailable
    var errorDescription: String? { "Apple Health isn't available on this device." }
}

/// Reads one calendar year of workouts from Apple Health. Read-only; nothing leaves the phone.
final class HealthLoader {
    private let store = HKHealthStore()

    func workouts(in year: Int) async throws -> [WorkoutSummary] {
        guard HKHealthStore.isHealthDataAvailable() else { throw LoadError.unavailable }
        try await store.requestAuthorization(toShare: [], read: [HKObjectType.workoutType()])

        let calendar = Calendar.current
        guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let end = calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1)) else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(predicate)],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        let results = try await descriptor.result(for: store)
        return results.map { w in
            let (name, emoji) = Self.label(for: w.workoutActivityType)
            return WorkoutSummary(
                kind: name,
                emoji: emoji,
                start: w.startDate,
                duration: w.duration,
                km: w.totalDistance?.doubleValue(for: .meterUnit(with: .kilo)) ?? 0,
                kcal: w.totalEnergyBurned?.doubleValue(for: .kilocalorie()) ?? 0
            )
        }
    }

    static func label(for type: HKWorkoutActivityType) -> (String, String) {
        switch type {
        case .running: return ("Running", "🏃")
        case .cycling: return ("Cycling", "🚴")
        case .walking: return ("Walking", "🚶")
        case .hiking: return ("Hiking", "🥾")
        case .swimming: return ("Swimming", "🏊")
        case .yoga: return ("Yoga", "🧘")
        case .pilates: return ("Pilates", "🧘")
        case .functionalStrengthTraining, .traditionalStrengthTraining: return ("Strength", "🏋️")
        case .highIntensityIntervalTraining: return ("HIIT", "🔥")
        case .rowing: return ("Rowing", "🚣")
        case .elliptical: return ("Elliptical", "⚙️")
        case .stairClimbing: return ("Stairs", "🪜")
        case .coreTraining: return ("Core", "💪")
        case .crossTraining, .mixedCardio: return ("Cardio", "❤️")
        case .soccer: return ("Football", "⚽")
        case .basketball: return ("Basketball", "🏀")
        case .tennis: return ("Tennis", "🎾")
        case .golf: return ("Golf", "⛳")
        case .skatingSports: return ("Skating", "⛸️")
        case .snowboarding: return ("Snowboarding", "🏂")
        case .downhillSkiing, .crossCountrySkiing: return ("Skiing", "⛷️")
        case .socialDance, .cardioDance: return ("Dance", "💃")
        case .boxing, .kickboxing, .martialArts: return ("Combat", "🥊")
        default: return ("Workout", "💪")
        }
    }
}
