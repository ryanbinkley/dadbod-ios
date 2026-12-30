import DadBodCore
import Foundation
import HealthKit

/// Saves logged workouts to Apple Health as strength training, with when they started and ended.
/// It only writes workouts; it reads nothing from Health. Each workout is sent once, and only to
/// the Health of someone who did it (a trainer logging a client's workout doesn't get it).
final class AppleHealth: @unchecked Sendable {
    static let shared = AppleHealth()
    /// People › Save workouts to Apple Health: send each workout when it's logged.
    static let autoSaveKey = "appleHealthAutoSave"
    private static let sentKey = "appleHealthSent"

    private let store = HKHealthStore()
    private let workouts: Set<HKSampleType> = [HKObjectType.workoutType()]

    enum Outcome { case saved, alreadySaved, notAllowed, notYours, noTimes }
    struct Failed: LocalizedError { var errorDescription: String? { "Apple Health didn't take it." } }

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }
    var isAllowed: Bool { isAvailable && store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized }
    var autoSave: Bool { UserDefaults.standard.bool(forKey: Self.autoSaveKey) }

    func wasSent(_ sessionId: String) -> Bool { sent.contains(sessionId) }
    func isMine(_ session: Session, me: String?) -> Bool { session.people.contains { $0.id == me } }

    /// Asks for Health's OK to save workouts (iOS shows its Health sheet the first time). True if allowed.
    func requestAccess() async -> Bool {
        guard isAvailable else { return false }
        if isAllowed { return true }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            store.requestAuthorization(toShare: workouts, read: nil) { (_: Bool, _: Error?) in done.resume() }
        }
        return isAllowed
    }

    /// Saves a logged workout: strength training, indoors, from its start to when it was logged.
    func save(_ session: Session, me: String?) async throws -> Outcome {
        guard isMine(session, me: me) else { return .notYours }
        if wasSent(session.id) { return .alreadySaved }
        guard let span = HealthSpan.of(startedAt: session.createdAt, finishedAt: session.finishedAt) else { return .noTimes }
        guard await requestAccess() else { return .notAllowed }

        let config = HKWorkoutConfiguration()
        config.activityType = .traditionalStrengthTraining
        config.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: config, device: .local())
        try await step { builder.beginCollection(withStart: span.start, completion: $0) }
        try await step { builder.addMetadata([HKMetadataKeyExternalUUID: session.id], completion: $0) }
        try await step { builder.endCollection(withEnd: span.end, completion: $0) }
        let _: HKWorkout? = try await withCheckedThrowingContinuation { (done: CheckedContinuation<HKWorkout?, Error>) in
            builder.finishWorkout { (workout: HKWorkout?, error: Error?) in
                if let error { done.resume(throwing: error) } else { done.resume(returning: workout) }
            }
        }
        markSent(session.id)
        return .saved
    }

    /// What to tell the person after "Save to Apple Health".
    static func message(_ outcome: Outcome) -> String {
        switch outcome {
        case .saved: "Saved to Apple Health."
        case .alreadySaved: "It's already in Apple Health."
        case .notAllowed: "Apple Health didn't allow it. In the Health app, tap your picture, then Apps › DadBod, and turn on Workouts."
        case .notYours: "Only the people who did this workout can save it to their Apple Health."
        case .noTimes: "This one was left open too long to have its own start and end times, so it wasn't saved."
        }
    }

    private var sent: Set<String> { Set(UserDefaults.standard.stringArray(forKey: Self.sentKey) ?? []) }

    private func markSent(_ sessionId: String) {
        var all = sent
        all.insert(sessionId)
        UserDefaults.standard.set(Array(all), forKey: Self.sentKey)
    }

    /// One HealthKit step that reports back with (worked, error).
    private func step(_ start: (@escaping (Bool, Error?) -> Void) -> Void) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            start { (worked: Bool, error: Error?) in
                if let error { done.resume(throwing: error) } else if worked { done.resume() } else { done.resume(throwing: Failed()) }
            }
        }
    }
}
