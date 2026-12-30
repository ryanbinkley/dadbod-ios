import DadBodCore
import Foundation
import HealthKit

/// Saves logged workouts to Apple Health as strength training, with when they started and ended.
/// Each workout is sent once, and only to the Health of someone who did it (a trainer logging a
/// client's workout doesn't get it). The only thing it reads is Health's workouts, so the same
/// session isn't there twice: if an Apple Watch or Oura already saved it, DadBod's copy isn't
/// added, and if one saves it later, DadBod takes its own copy back out (`tidy`).
final class AppleHealth: @unchecked Sendable {
    static let shared = AppleHealth()
    /// People › Save workouts to Apple Health: send each workout when it's logged.
    static let autoSaveKey = "appleHealthAutoSave"
    private static let sentKey = "appleHealthSent"

    private let store = HKHealthStore()
    private let workouts: Set<HKSampleType> = [HKObjectType.workoutType()]
    /// Workouts from other sources that may be the same session as DadBod's.
    private static let liftingTypes: Set<HKWorkoutActivityType> = [
        .traditionalStrengthTraining, .functionalStrengthTraining, .crossTraining, .coreTraining,
        .highIntensityIntervalTraining, .other,
    ]

    enum Outcome { case saved, alreadySaved, alreadyIn(String), notAllowed, notYours, noTimes }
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
            store.requestAuthorization(toShare: workouts, read: workouts) { (_: Bool, _: Error?) in done.resume() }
        }
        return isAllowed
    }

    /// Saves a logged workout: strength training, indoors, from its start to when it was logged.
    func save(_ session: Session, me: String?) async throws -> Outcome {
        guard isMine(session, me: me) else { return .notYours }
        if wasSent(session.id) { return .alreadySaved }
        guard let span = HealthSpan.of(startedAt: session.createdAt, finishedAt: session.finishedAt) else { return .noTimes }
        guard await requestAccess() else { return .notAllowed }
        // Already there from an Apple Watch or Oura: that one has the heart rate, so DadBod's isn't added.
        if let other = await workouts(from: span.start, to: span.end).first(where: { (w: HKWorkout) in
            isFromElsewhere(w) && HealthSpan.isSameWorkout(span, (w.startDate, w.endDate))
        }) {
            markSent(session.id)
            return .alreadyIn(other.sourceRevision.source.name)
        }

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

    /// When the app opens: if another source (an Apple Watch ended after Log it, Oura syncing later)
    /// has since saved the same session, take DadBod's copy back out. Looks back two weeks.
    func tidy() async {
        guard isAllowed, !sent.isEmpty else { return }
        let all = await workouts(from: Date().addingTimeInterval(-14 * 24 * 60 * 60), to: Date())
        let others = all.filter(isFromElsewhere)
        for mine in all where isOurs(mine) {
            let span = (start: mine.startDate, end: mine.endDate)
            guard others.contains(where: { HealthSpan.isSameWorkout(span, ($0.startDate, $0.endDate)) }) else { continue }
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                store.delete(mine) { (_: Bool, _: Error?) in done.resume() }
            }
        }
    }

    /// What to tell the person after "Save to Apple Health".
    static func message(_ outcome: Outcome) -> String {
        switch outcome {
        case .saved: "Saved to Apple Health."
        case .alreadySaved: "It's already in Apple Health."
        case .alreadyIn(let source): "\(source) already saved this workout to Apple Health, so DadBod didn't add it again."
        case .notAllowed: "Apple Health didn't allow it. In the Health app, tap your picture, then Apps › DadBod, and turn on Workouts."
        case .notYours: "Only the people who did this workout can save it to their Apple Health."
        case .noTimes: "This one was left open too long to have its own start and end times, so it wasn't saved."
        }
    }

    private func isOurs(_ w: HKWorkout) -> Bool {
        w.sourceRevision.source.bundleIdentifier == HKSource.default().bundleIdentifier
    }

    private func isFromElsewhere(_ w: HKWorkout) -> Bool {
        !isOurs(w) && Self.liftingTypes.contains(w.workoutActivityType)
    }

    /// Health's workouts that overlap this time. None if Health won't let DadBod look.
    private func workouts(from start: Date, to end: Date) async -> [HKWorkout] {
        let around = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        return await withCheckedContinuation { (done: CheckedContinuation<[HKWorkout], Never>) in
            let query = HKSampleQuery(sampleType: HKObjectType.workoutType(), predicate: around,
                                      limit: HKObjectQueryNoLimit, sortDescriptors: nil) { (_: HKSampleQuery, found: [HKSample]?, _: Error?) in
                done.resume(returning: (found as? [HKWorkout]) ?? [])
            }
            store.execute(query)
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
