import XCTest
@testable import DadBodCore

final class StrengthTests: XCTestCase {
    func testEstimatedOneRepMax() {
        XCTAssertEqual(Strength.estimatedOneRepMax(weight: 185, reps: 8), 234.3)
        XCTAssertEqual(Strength.estimatedOneRepMax(weight: 225, reps: 1), 225)
        XCTAssertNil(Strength.estimatedOneRepMax(weight: 100, reps: 13))
        XCTAssertNil(Strength.estimatedOneRepMax(weight: nil, reps: 5))
        XCTAssertEqual(Strength.bestEstimate([SetEntry(weight: 135, reps: 10), SetEntry(weight: 155, reps: 8), SetEntry(weight: 200, reps: 3, done: false)]), 196.3)
    }

    func testQuickWeights() {
        XCTAssertEqual(Strength.quickWeights(current: nil, lastTime: 155, max: 165), [145, 150, 155, 160, 165, 170])
        XCTAssertEqual(Strength.quickWeights(current: 100, lastTime: nil, max: nil), [90, 95, 100, 105, 110])
        XCTAssertEqual(Strength.quickWeights(current: nil, lastTime: nil, max: nil), [])
        XCTAssertEqual(Strength.quickWeights(current: 5, lastTime: nil, max: nil), [5, 10, 15])
    }

    func testQuickReps() {
        XCTAssertEqual(Strength.quickReps(current: 10, lastTime: nil), [8, 9, 10, 11, 12])
        XCTAssertEqual(Strength.quickReps(current: nil, lastTime: 8), [6, 7, 8, 9, 10])
        XCTAssertEqual(Strength.quickReps(current: nil, lastTime: nil), [8, 9, 10, 11, 12])
        XCTAssertEqual(Strength.quickReps(current: 2, lastTime: nil), [1, 2, 3, 4, 5])
        XCTAssertEqual(Strength.quickReps(current: 12, lastTime: 6), [6, 10, 11, 12, 13, 14])
    }

    func testNextSet() {
        let last = [SetEntry(setNo: 1, weight: 135, reps: 10), SetEntry(setNo: 2, weight: 155, reps: 8)]
        XCTAssertEqual(Strength.nextSet(current: [], lastTime: last).weight, 135)
        XCTAssertEqual(Strength.nextSet(current: [SetEntry(weight: 140, reps: 10)], lastTime: last).weight, 140)
        let third = Strength.nextSet(current: [SetEntry(), SetEntry(), SetEntry()], lastTime: [])
        XCTAssertEqual(third.setNo, 4)
        XCTAssertNil(third.weight)
    }

    func testNewBest() {
        let before = PersonSets(userId: "u", lastTime: LastTime(date: "2026-12-01", sets: []), bestE1rm: 196.3, bestReps: 12, bestSeconds: 40)
        XCTAssertTrue(Strength.isNewBest(kind: .weight, sets: [SetEntry(weight: 175, reps: 6)], before: before))
        XCTAssertFalse(Strength.isNewBest(kind: .weight, sets: [SetEntry(weight: 155, reps: 8)], before: before))
        XCTAssertFalse(Strength.isNewBest(kind: .weight, sets: [SetEntry(weight: 175, reps: 6, done: false)], before: before))
        XCTAssertTrue(Strength.isNewBest(kind: .timed, sets: [SetEntry(seconds: 45)], before: before))
        XCTAssertFalse(Strength.isNewBest(kind: .weight, sets: [SetEntry(weight: 100, reps: 5)], before: PersonSets(userId: "u")))
    }

    func testDescribe() {
        let sets = [SetEntry(weight: 135, reps: 10), SetEntry(weight: 155, reps: 8), SetEntry(weight: 155, reps: 8)]
        XCTAssertEqual(Strength.describe(sets, kind: .weight), "135×10, 155×8 ×2")
        XCTAssertEqual(Strength.describe([SetEntry(weight: 132.5, reps: 5)], kind: .weight), "132.5×5")
        XCTAssertEqual(Strength.describe([SetEntry(seconds: 45), SetEntry(seconds: 90)], kind: .timed), "45s, 1:30")
        XCTAssertEqual(Strength.describe([SetEntry(reps: 12)], kind: .bodyweight), "×12")
    }

    func testDays() {
        let tz = TimeZone(identifier: "America/Anchorage")!
        let today = Day.date("2026-12-10", timeZone: tz)!.addingTimeInterval(12 * 3600)
        XCTAssertEqual(Day.friendly("2026-12-10", today: today, timeZone: tz), "Today")
        XCTAssertEqual(Day.friendly("2026-12-09", today: today, timeZone: tz), "Yesterday")
        XCTAssertEqual(Day.friendly("2026-12-03", today: today, timeZone: tz), "Thu Dec 3")
        XCTAssertEqual(Day.friendly("2025-12-03", today: today, timeZone: tz), "Dec 3, 2025")
    }
}

final class DemoBackendTests: XCTestCase {
    func testDemoTrainingDay() async throws {
        let demo = DemoBackend(today: "2026-12-10")
        let me = try await demo.me()
        XCTAssertEqual(me.user.name, "Jo")
        XCTAssertEqual(me.clients.map(\.name), ["Ryan", "Sam"])

        let progress = try await demo.progress(userId: "u-ryan")
        let squat = try XCTUnwrap(progress.first { $0.exercise.name == "Smith Squat" })
        XCTAssertEqual(squat.days, 12)
        XCTAssertEqual(squat.maxWeight, 182.5)
        XCTAssertGreaterThan(squat.e1rmChange ?? 0, 0)

        let s = try await demo.startSession(workoutId: "w-legs", date: "2026-12-10", people: ["u-ryan", "u-sam"])
        let ryanSquat = s.items[2].sets(for: "u-ryan")
        XCTAssertEqual(ryanSquat.lastTime?.date, "2026-12-03")
        XCTAssertEqual(ryanSquat.maxWeight, 182.5)

        try await demo.putSets(sessionId: s.id, userId: "u-ryan", position: 2, sets: [SetEntry(weight: 185, reps: 8)])
        let after = try await demo.session(id: s.id)
        XCTAssertEqual(after.items[2].sets(for: "u-ryan").sets.first?.weight, 185)
        let list = try await demo.sessions(userId: "u-ryan")
        XCTAssertEqual(list.first?.id, s.id)
    }
}

/// Runs the Swift client against a real server. Start one locally first:
///   cd server && npx wrangler d1 migrations apply dadbod --local && npx wrangler dev --local --var DEV_AUTH:1
/// then: DADBOD_SERVER_URL=http://127.0.0.1:8787 swift test
final class ServerTests: XCTestCase {
    func testAgainstServer() async throws {
        guard let base = ProcessInfo.processInfo.environment["DADBOD_SERVER_URL"].flatMap(URL.init(string:)) else {
            throw XCTSkip("Set DADBOD_SERVER_URL to run against a local server")
        }
        let tag = String(UUID().uuidString.prefix(6))
        let trainer = APIClient(baseURL: base, token: nil)
        let client = APIClient(baseURL: base, token: nil)
        let t = try await trainer.signInForDevelopment(name: "Trainer \(tag)")
        let c = try await client.signInForDevelopment(name: "Client \(tag)")

        let invite = try await trainer.createInvite(kind: "client")
        let linked = try await client.acceptInvite(code: invite.code)
        XCTAssertEqual(linked.trainers.map(\.id), [t.user.id])

        var items = try await trainer.interpret(text: "Smith Squat 3x10\nPlank 45s\nbox jumps")
        XCTAssertEqual(items.map(\.kind), [.weight, .timed, .bodyweight])
        XCTAssertEqual(items[0].prescription, "3x10")
        items[2].name = "Box Jump \(tag)"
        let workout = try await trainer.saveWorkout(title: "Test \(tag)", text: "", saved: true, items: items)
        XCTAssertEqual(workout.items.count, 3)
        let before = try await client.workouts()
        XCTAssertFalse(before.contains { $0.id == workout.id }, "a workout is its author's until shared")
        let shared = try await trainer.shareWorkout(id: workout.id, with: [c.user.id])
        XCTAssertEqual(shared.sharedWith, [c.user.id])
        let library = try await client.workouts()
        XCTAssertTrue(library.contains { $0.id == workout.id })

        let s1 = try await trainer.startSession(workoutId: workout.id, date: "2026-12-01", people: [c.user.id])
        try await client.putSets(sessionId: s1.id, userId: c.user.id, position: 0, sets: [SetEntry(weight: 135, reps: 10), SetEntry(weight: 155, reps: 8)])
        try await client.putSets(sessionId: s1.id, userId: c.user.id, position: 1, sets: [SetEntry(seconds: 45)])
        _ = try await client.finish(sessionId: s1.id)

        let s2 = try await trainer.startSession(workoutId: workout.id, date: "2026-12-08", people: [c.user.id])
        let squat = s2.items[0].sets(for: c.user.id)
        XCTAssertEqual(squat.lastTime?.sets.map(\.weight), [135, 155])
        XCTAssertEqual(squat.maxWeight, 155)
        XCTAssertEqual(squat.bestE1rm, 196.3)

        let progress = try await trainer.progress(userId: c.user.id)
        XCTAssertEqual(progress.first { $0.exercise.id == squat.userId || $0.exercise.name == "Smith Squat" }?.bestE1rm, 196.3)
        let history = try await client.history(userId: c.user.id, exerciseId: s2.items[1].exercise.id)
        XCTAssertEqual(history.summary.bestSeconds, 45)

        _ = try await client.changeDate(sessionId: s2.id, date: "2026-12-09")
        try await trainer.deleteSession(id: s2.id)
        try await client.deleteAccount()
        do { _ = try await client.me(); XCTFail("should be signed out") } catch let e as BackendError { XCTAssertTrue(e.isSignedOut) }
    }
}

final class ExerciseListTests: XCTestCase {
    func testSearchMatchesNamesAndNicknames() {
        let bench = ExerciseListing(id: "1", name: "Bench Press", kind: .weight, tags: ExerciseTags(bodyPart: "chest"), aliases: ["bench", "bp"])
        XCTAssertTrue(bench.matches(""))
        XCTAssertTrue(bench.matches("bench"))
        XCTAssertTrue(bench.matches("PRESS ben"))
        XCTAssertTrue(bench.matches("bp"))
        XCTAssertFalse(bench.matches("squat"))
    }

    func testClearedTagsAreSentAsNull() throws {
        let json = try JSONEncoder().encode(ExerciseTags(bodyPart: "legs"))
        let obj = try JSONSerialization.jsonObject(with: json) as! [String: Any]
        XCTAssertEqual(obj["bodyPart"] as? String, "legs")
        XCTAssertTrue(obj["role"] is NSNull)
        XCTAssertEqual(Set(obj.keys), ["bodyPart", "movement", "role", "equipment"])
    }

    func testDemoMergeAndLineKind() async throws {
        let demo = DemoBackend(today: "2026-12-10", asUser: "jo")
        var list = try await demo.exerciseList()
        let lunge = try XCTUnwrap(list.first { $0.name == "Lunge" })
        let step = try XCTUnwrap(list.first { $0.name == "Curtsy Step-Up" })
        _ = try await demo.mergeExercise(id: step.id, into: lunge.id)
        list = try await demo.exerciseList()
        XCTAssertFalse(list.contains { $0.id == step.id })

        let s = try await demo.startSession(workoutId: "w-legs", date: "2026-12-10", people: ["u-ryan"])
        let plank = try XCTUnwrap(s.items.first { $0.exercise.name == "Copenhagen Plank" })
        XCTAssertEqual(plank.logKind, .timed)
        let after = try await demo.setLineKind(sessionId: s.id, position: plank.position, kind: .weight)
        XCTAssertEqual(after.items.first { $0.position == plank.position }?.logKind, .weight)
    }
}

final class SectionTests: XCTestCase {
    func testWarmupComesFirstAndCarriesIntoTheSession() async throws {
        let demo = DemoBackend(today: "2026-12-10", asUser: "jo")
        let items = [
            InterpretedItem(line: "Squat", name: "Squat", kind: .weight, section: .work),
            InterpretedItem(line: "90/90", name: "90/90", kind: .checkoff, section: .warmup),
        ]
        let w = try await demo.saveWorkout(title: "T", text: "", saved: false, items: items)
        XCTAssertEqual(w.items.map(\.exercise.name), ["90/90", "Squat"])
        XCTAssertEqual(w.items.map(\.isWarmup), [true, false])
        let s = try await demo.startSession(workoutId: w.id, date: "2026-12-10", people: ["u-jo"])
        XCTAssertEqual(s.items.map(\.isWarmup), [true, false])
        let more = try await demo.addItem(sessionId: s.id, exerciseId: nil, name: "Band Walk", kind: .checkoff, section: .warmup)
        XCTAssertTrue(more.items.last?.isWarmup == true)
    }
}

final class PlannedSetsTests: XCTestCase {
    func testLastTimeIsCopiedUnticked() {
        let last = [SetEntry(setNo: 1, weight: 135, reps: 10), SetEntry(setNo: 2, weight: 155, reps: 8)]
        let p = Strength.plannedSets(lastTime: last, prescription: "3x10", kind: .weight)
        XCTAssertEqual(p.map(\.weight), [135, 155])
        XCTAssertEqual(p.map(\.reps), [10, 8])
        XCTAssertTrue(p.allSatisfy { !$0.done })
    }

    func testPrescriptionWhenThereIsNoLastTime() {
        XCTAssertEqual(Strength.plannedSets(lastTime: nil, prescription: "3x10", kind: .weight).map(\.reps), [10, 10, 10])
        XCTAssertEqual(Strength.plannedSets(lastTime: [], prescription: "3 x 30s", kind: .timed).map(\.seconds), [30, 30, 30])
        XCTAssertEqual(Strength.plannedSets(lastTime: nil, prescription: "45s", kind: .timed).map(\.seconds), [45])
        XCTAssertEqual(Strength.plannedSets(lastTime: nil, prescription: "1 min", kind: .timed).map(\.seconds), [60])
        XCTAssertEqual(Strength.plannedSets(lastTime: nil, prescription: nil, kind: .bodyweight).count, 1)
        XCTAssertEqual(Strength.plannedSets(lastTime: nil, prescription: "3x10", kind: .checkoff).count, 0)
    }
}

/// At Finish a set counts as done once it has a number in it, ticked or not: there's no tick to forget.
final class SetEntryTests: XCTestCase {
    func testASetWithANumberIsDone() {
        let planned = Strength.plannedSets(lastTime: [SetEntry(setNo: 1, weight: 135, reps: 10)], prescription: nil, kind: .weight)
        XCTAssertTrue(Strength.settled(planned).allSatisfy(\.done), "filled in from last time counts as done")
        let mixed = Strength.settled([SetEntry(reps: 8, done: false), SetEntry(done: true), SetEntry(seconds: 30, done: false)])
        XCTAssertEqual(mixed.map(\.done), [true, false, true], "an empty set isn't done")
    }

    func testATypedNumberCarriesDownToSetsThatHadTheOldOne() {
        let sets = [SetEntry(weight: 135, reps: 8), SetEntry(weight: 135, reps: 8), SetEntry(weight: 155, reps: 6)]
        var changed = sets
        changed[0].weight = 145
        let next = Strength.carryDown(changed, from: 0, old: sets[0])
        XCTAssertEqual(next.map(\.weight), [145, 145, 155], "a set that was different keeps its own weight")
        XCTAssertEqual(next.map(\.reps), [8, 8, 6], "only the number that changed carries down")

        var reps = next
        reps[1].reps = 6
        XCTAssertEqual(Strength.carryDown(reps, from: 1, old: next[1]).map(\.reps), [8, 6, 6], "never carries up")
        XCTAssertEqual(Strength.carryDown(sets, from: 9, old: sets[0]), sets)
    }

    func testNextBoxGoesWeightRepsThenTheNextSet() {
        XCTAssertEqual(Strength.nextBox(set: 0, box: 0, of: 3, kind: .weight).map { [$0.set, $0.box] }, [0, 1])
        XCTAssertEqual(Strength.nextBox(set: 0, box: 1, of: 3, kind: .weight).map { [$0.set, $0.box] }, [1, 0])
        XCTAssertNil(Strength.nextBox(set: 2, box: 1, of: 3, kind: .weight), "the last box moves on")
        XCTAssertEqual(Strength.nextBox(set: 0, box: 0, of: 2, kind: .timed).map { [$0.set, $0.box] }, [1, 0])
        XCTAssertNil(Strength.nextBox(set: 1, box: 0, of: 2, kind: .bodyweight))
        XCTAssertNil(Strength.nextBox(set: 0, box: 0, of: 1, kind: .checkoff))
    }
}

final class RepeatTests: XCTestCase {
    func testRepeatCopiesTheExercisesNotTheSets() async throws {
        let demo = DemoBackend(today: "2026-12-10", asUser: "jo")
        let again = try await demo.repeatSession(sessionId: "s-past-1", date: "2026-12-10", people: nil)
        XCTAssertNotEqual(again.id, "s-past-1")
        XCTAssertNil(again.finishedAt)
        XCTAssertEqual(again.people.map(\.id), ["u-ryan", "u-sam"])
        XCTAssertFalse(again.items.isEmpty)
        XCTAssertTrue(again.items.allSatisfy { $0.people.allSatisfy { $0.sets.isEmpty } })
    }
}

final class ExerciseMatcherTests: XCTestCase {
    private func ex(_ name: String, aliases: [String] = [], uses: Int = 0) -> ExerciseListing {
        ExerciseListing(id: name, name: name, kind: .weight, tags: ExerciseTags(), aliases: aliases, uses: uses)
    }
    private lazy var list = [
        ex("Glute Bridge"), ex("Hip Thrust"), ex("Goblet Squat"), ex("Smith Squat"), ex("Bench Press"),
        ex("Romanian Deadlift", aliases: ["rdl"]), ex("Push-Up"), ex("DB Curl"), ex("Plank"), ex("Single-Leg Press"),
    ]

    func testKeyMatchesTheServer() {
        XCTAssertEqual(ExerciseMatcher.key("Courtesy Step-Ups"), "courtesy step up")
        XCTAssertEqual(ExerciseMatcher.key("RDL 3x10"), "rdl")
        XCTAssertEqual(ExerciseMatcher.key("Copenhagens 30s"), "copenhagen")
        XCTAssertEqual(ExerciseMatcher.key("Hanging abs"), "hanging abs")
        XCTAssertEqual(ExerciseMatcher.key("Banded press (light)"), "banded press")
    }

    func testExactIgnoresCasePluralsSpacesAndSetsReps() {
        XCTAssertEqual(ExerciseMatcher.exact("glute bridges", in: list)?.name, "Glute Bridge")
        XCTAssertEqual(ExerciseMatcher.exact("pushups", in: list)?.name, "Push-Up")
        XCTAssertEqual(ExerciseMatcher.exact("rdl 3x10", in: list)?.name, "Romanian Deadlift", "by its nickname")
        XCTAssertNil(ExerciseMatcher.exact("glute thrusters", in: list))
        XCTAssertNil(ExerciseMatcher.exact("  ", in: list))
    }

    func testCloseOnesAreOfferedBeforeAddingANewOne() {
        let thrusters = ExerciseMatcher.close(to: "glute thrusters", in: list).map(\.name)
        XCTAssertTrue(thrusters.contains("Hip Thrust"), "\(thrusters)")
        XCTAssertTrue(thrusters.contains("Glute Bridge"), "\(thrusters)")
        XCTAssertEqual(ExerciseMatcher.close(to: "romainian deadlift", in: list).first?.name, "Romanian Deadlift", "a typo")
        XCTAssertEqual(ExerciseMatcher.close(to: "bench", in: list).first?.name, "Bench Press")
        XCTAssertEqual(ExerciseMatcher.close(to: "zercher carry", in: list), [])
        XCTAssertLessThanOrEqual(ExerciseMatcher.close(to: "squat", in: list).count, 3)
    }

    func testSuggestionsWhileTyping() {
        let list = self.list + [ex("Squat Jump", uses: 1), ex("Back Squat", uses: 9)]
        XCTAssertEqual(ExerciseMatcher.suggestions(for: "squ", in: list).first?.name, "Squat Jump", "starts with what's typed")
        XCTAssertEqual(ExerciseMatcher.suggestions(for: "squat", in: list)[1].name, "Back Squat", "then the most used")
        XCTAssertEqual(ExerciseMatcher.suggestions(for: "", in: list), [])
    }
}

final class EmptyWorkoutTests: XCTestCase {
    func testAnEmptyWorkoutIsBuiltAsItGoesAndSavedWhenLogged() async throws {
        let demo = DemoBackend(today: "2026-12-10", asUser: "jo")
        let s = try await demo.startEmptySession(title: "Thursday, Dec 10", date: "2026-12-10", people: ["u-jo"])
        XCTAssertTrue(s.items.isEmpty)
        XCTAssertNil(s.workoutId)
        let one = try await demo.addItem(sessionId: s.id, exerciseId: nil, name: "Glute Thrusters", line: "glute thrusters", kind: nil, section: .work)
        XCTAssertEqual(one.items.map(\.exercise.name), ["Glute Thrusters"])
        try await demo.putSets(sessionId: s.id, userId: "u-jo", position: 0, sets: [SetEntry(weight: 95, reps: 10)])
        let done = try await demo.finish(sessionId: s.id)
        let workoutId = try XCTUnwrap(done.workoutId, "logging it saves it as a workout")
        let w = try await demo.workout(id: workoutId)
        XCTAssertEqual(w.title, "Thursday, Dec 10")
        XCTAssertEqual(w.items.map(\.exercise.name), ["Glute Thrusters"])
        let saved = try await demo.workouts()
        XCTAssertTrue(saved.contains { $0.id == workoutId })
    }
}

final class WorkoutSharingTests: XCTestCase {
    func testAWorkoutIsSeenByItsAuthorAndWhoItsSharedWith() async throws {
        let jo = DemoBackend(today: "2026-12-10", asUser: "jo")
        let mine = try await jo.workouts()
        XCTAssertEqual(mine.first?.sharedWith?.sorted(), ["u-ryan", "u-sam"], "Jo sees who has her workout")

        let ryan = DemoBackend(today: "2026-12-10", asUser: "ryan")
        let theirs = try await ryan.workouts()
        XCTAssertEqual(theirs.map(\.title), ["Leg day A"])
        XCTAssertEqual(theirs.first?.sharedWith, [], "who else has it is Jo's business")
        do {
            _ = try await ryan.shareWorkout(id: "w-legs", with: ["u-jo"])
            XCTFail("only its author shares it")
        } catch let e as BackendError { XCTAssertEqual(e.status, 403) }

        // Taken out of Ryan's Workouts, it's still Jo's.
        _ = try await ryan.setSaved(workoutId: "w-legs", saved: false)
        let left = try await ryan.workouts()
        XCTAssertTrue(left.isEmpty)
    }

    func testOnlyLinkedPeopleCanBeSharedWith() async throws {
        let jo = DemoBackend(today: "2026-12-10", asUser: "jo")
        let w = try await jo.shareWorkout(id: "w-legs", with: ["u-sam", "u-stranger"])
        XCTAssertEqual(w.sharedWith, ["u-sam"])
    }
}

/// Apple Health gets a workout's start and end, from Start workout to Log it.
final class HealthSpanTests: XCTestCase {
    func testStartAndEnd() throws {
        let span = try XCTUnwrap(HealthSpan.of(startedAt: "2026-12-30T18:16:27.483Z", finishedAt: "2026-12-30T19:03:15.438Z"))
        XCTAssertEqual(span.end.timeIntervalSince(span.start), 2807.955, accuracy: 0.01)
        XCTAssertNotNil(HealthSpan.of(startedAt: "2026-12-30T18:00:00Z", finishedAt: "2026-12-30T19:00:00Z"), "no fraction of a second")
    }

    func testNotSentWithoutItsOwnTimes() {
        XCTAssertNil(HealthSpan.of(startedAt: "2026-12-30T18:00:00Z", finishedAt: nil), "not logged yet")
        XCTAssertNil(HealthSpan.of(startedAt: "2026-12-22T15:22:31Z", finishedAt: "2026-12-28T13:55:23Z"), "left open for days")
        XCTAssertNil(HealthSpan.of(startedAt: "2026-12-30T18:00:00Z", finishedAt: "2026-12-30T18:00:30Z"), "under a minute")
        XCTAssertNil(HealthSpan.of(startedAt: "not a time", finishedAt: "2026-12-30T19:00:00Z"))
    }

    func testSameWorkoutFromAnotherSource() throws {
        func span(_ a: String, _ b: String) throws -> (start: Date, end: Date) {
            try XCTUnwrap(HealthSpan.of(startedAt: "2026-12-30T\(a):00Z", finishedAt: "2026-12-30T\(b):00Z"))
        }
        let dadbod = try span("18:16", "19:03")
        let watch = try span("18:20", "19:00"), oura = try span("18:10", "19:05")
        let runAfter = try span("19:10", "19:40"), mostlyAfter = try span("18:50", "19:30")
        XCTAssertTrue(HealthSpan.isSameWorkout(dadbod, watch), "a Watch workout inside it")
        XCTAssertTrue(HealthSpan.isSameWorkout(dadbod, oura), "Oura's, a bit wider")
        XCTAssertFalse(HealthSpan.isSameWorkout(dadbod, runAfter), "a run after")
        XCTAssertFalse(HealthSpan.isSameWorkout(dadbod, mostlyAfter), "mostly after: something else")
    }
}
