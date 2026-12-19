import Foundation

/// Sample data kept in memory: Jo training Ryan and Sam, with three months of leg days.
/// Used for screenshots (launch with -demo) and SwiftUI previews. Reads workouts with simple rules.
public actor DemoBackend: Backend {
    struct StoredSet { var sessionId: String; var userId: String; var position: Int; var exerciseId: String; var date: String; var set: SetEntry }

    public let ryan = Person(id: "u-ryan", name: "Ryan")
    public let jo = Person(id: "u-jo", name: "Jo")
    public let sam = Person(id: "u-sam", name: "Sam")

    private var meId: String
    private var people: [String: Person] = [:]
    private var coaching: [(trainer: String, client: String)] = []
    private var exerciseList: [Exercise] = []
    private var workoutStore: [String: Workout] = [:]
    private var sessionStore: [String: Session] = [:]
    private var sets: [StoredSet] = []
    /// Lines logged differently from their exercise's usual kind, by session and position.
    private var lineKinds: [String: [Int: ExerciseKind]] = [:]
    private var counter = 0
    private let today: String

    /// `today` is the demo's current day (YYYY-MM-DD); `asUser` is "jo", "ryan" or "sam".
    public init(today: String = Day.string(Date()), asUser: String = "jo") {
        self.today = today
        meId = "u-\(asUser)"
        for p in [ryan, jo, sam] { people[p.id] = p }
        coaching = [(jo.id, ryan.id), (jo.id, sam.id)]
        let ex: [(String, ExerciseKind, ExerciseTags)] = [
            ("Wall Squat Warm-Up", .checkoff, ExerciseTags(bodyPart: "legs", movement: "squat", role: "warmup", equipment: "bodyweight")),
            ("Wall Mobility", .checkoff, ExerciseTags(bodyPart: "full_body", movement: "other", role: "warmup", equipment: "bodyweight")),
            ("Smith Squat", .weight, ExerciseTags(bodyPart: "legs", movement: "squat", role: "main", equipment: "smith")),
            ("RDL", .weight, ExerciseTags(bodyPart: "legs", movement: "hinge", role: "main", equipment: "barbell")),
            ("Lunge", .bodyweight, ExerciseTags(bodyPart: "legs", movement: "lunge", role: "accessory", equipment: "bodyweight")),
            ("Box Jump", .bodyweight, ExerciseTags(bodyPart: "legs", movement: "other", role: "conditioning", equipment: "bodyweight")),
            ("Copenhagen Plank", .timed, ExerciseTags(bodyPart: "core", movement: "other", role: "accessory", equipment: "bodyweight")),
            ("Cable Leg Pull", .weight, ExerciseTags(bodyPart: "glutes", movement: "pull", role: "accessory", equipment: "cable")),
            ("Curtsy Step-Up", .bodyweight, ExerciseTags(bodyPart: "glutes", movement: "lunge", role: "accessory", equipment: "bodyweight")),
            ("Ham Curl", .weight, ExerciseTags(bodyPart: "legs", movement: "hinge", role: "accessory", equipment: "machine")),
        ]
        exerciseList = ex.enumerated().map { Exercise(id: "e\($0.offset)", name: $0.element.0, kind: $0.element.1, tags: $0.element.2) }
        let w = Workout(
            id: "w-legs", title: "Leg day A",
            text: "Wall squat warmup\nwall mobility\nSmith Squat 3x10\nRDL 3x8\nLunges\nbox jumps\ncopenhagens 3x30s\ncable leg pulls\ncourtsey step ups\nHam curl",
            saved: true, author: jo, createdAt: "2026-09-01T16:00:00Z", updatedAt: "2026-09-01T16:00:00Z",
            items: exerciseList.enumerated().map { i, e in
                WorkoutItem(position: i, line: e.name, prescription: [2: "3x10", 3: "3x8", 6: "3x30s"][i], exercise: e,
                            section: i < 2 ? .warmup : .work)
            },
            sharedWith: [ryan.id, sam.id])
        workoutStore[w.id] = w
        // Twelve weekly sessions for Ryan and Sam, getting a little stronger each time.
        guard let end = Day.date(today) else { return }
        for week in stride(from: 12, through: 1, by: -1) {
            let date = Day.string(Calendar(identifier: .gregorian).date(byAdding: .day, value: -7 * week, to: end)!)
            let id = "s-past-\(week)"
            sessionStore[id] = Session(id: id, workoutId: w.id, title: w.title, date: date, createdBy: jo.id,
                                       createdAt: date + "T17:00:00Z", finishedAt: date + "T18:00:00Z",
                                       people: [ryan, sam], items: [])
            let k = Double(12 - week)
            let plan: [(String, Int, [SetEntry])] = [
                (ryan.id, 2, [SetEntry(weight: 135 + k * 2.5, reps: 10), SetEntry(weight: 155 + k * 2.5, reps: 8), SetEntry(weight: 155 + k * 2.5, reps: 8)]),
                (ryan.id, 3, [SetEntry(weight: 95 + k * 5, reps: 8), SetEntry(weight: 95 + k * 5, reps: 8), SetEntry(weight: 95 + k * 5, reps: 8)]),
                (ryan.id, 9, [SetEntry(weight: 50 + k * 1.25, reps: 12), SetEntry(weight: 50 + k * 1.25, reps: 10)]),
                (ryan.id, 5, [SetEntry(reps: 8 + Int(k / 3)), SetEntry(reps: 8 + Int(k / 3))]),
                (ryan.id, 6, [SetEntry(seconds: 25 + Int(k) * 2), SetEntry(seconds: 25 + Int(k) * 2)]),
                (sam.id, 2, [SetEntry(weight: 75 + k * 2.5, reps: 10), SetEntry(weight: 85 + k * 2.5, reps: 8)]),
                (sam.id, 3, [SetEntry(weight: 65 + k * 2.5, reps: 10), SetEntry(weight: 65 + k * 2.5, reps: 10)]),
            ]
            for (user, position, entries) in plan {
                for (n, var s) in entries.enumerated() {
                    s.setNo = n + 1
                    sets.append(StoredSet(sessionId: id, userId: user, position: position, exerciseId: exerciseList[position].id, date: date, set: s))
                }
            }
        }
        }

    private func nextId(_ prefix: String) -> String { counter += 1; return "\(prefix)-\(counter)" }

    private var me: Me {
        Me(user: people[meId]!,
           trainers: coaching.filter { $0.client == meId }.compactMap { people[$0.trainer] },
           clients: coaching.filter { $0.trainer == meId }.compactMap { people[$0.client] })
    }

    public func signInWithApple(identityToken: String, name: String?) async throws -> SignInResult {
        let m = me
        return SignInResult(token: "demo", user: m.user, trainers: m.trainers, clients: m.clients)
    }
    public func me() async throws -> Me { me }
    public func updateName(_ name: String) async throws -> Me { people[meId]?.name = name; return me }
    public func signOut() async throws {}
    public func deleteAccount() async throws {}

    public func createInvite(kind: String) async throws -> Invite { Invite(code: "K7M2QP", kind: kind, expiresAt: "2026-12-31T00:00:00Z") }
    public func acceptInvite(code: String) async throws -> Me { me }
    public func unlink(personId: String) async throws -> Me {
        coaching.removeAll { ($0.trainer == meId && $0.client == personId) || ($0.client == meId && $0.trainer == personId) }
        return me
    }

    public func exercises() async throws -> [Exercise] { exerciseList.sorted { $0.name < $1.name } }
    public func updateExercise(id: String, name: String?, kind: ExerciseKind?) async throws -> Exercise {
        guard let i = exerciseList.firstIndex(where: { $0.id == id }) else { throw BackendError(status: 404, message: "No such exercise") }
        if let name { exerciseList[i].name = name }
        if let kind { exerciseList[i].kind = kind }
        return exerciseList[i]
    }

    public func exerciseList() async throws -> [ExerciseListing] {
        exerciseList.sorted { $0.name < $1.name }.map { e in
            let mine = sets.filter { $0.exerciseId == e.id }
            return ExerciseListing(id: e.id, name: e.name, kind: e.kind, tags: e.tags ?? ExerciseTags(),
                                   aliases: [e.name.lowercased()], uses: mine.count,
                                   lastDone: mine.filter { $0.userId == meId }.map(\.date).max())
        }
    }
    public func updateTags(exerciseId: String, tags: ExerciseTags) async throws -> Exercise {
        guard let i = exerciseList.firstIndex(where: { $0.id == exerciseId }) else { throw BackendError(status: 404, message: "No such exercise") }
        exerciseList[i].tags = tags
        return exerciseList[i]
    }
    public func mergeExercise(id: String, into: String) async throws -> Exercise {
        guard id != into, let target = exerciseList.first(where: { $0.id == into }), exerciseList.contains(where: { $0.id == id })
        else { throw BackendError(status: 404, message: "No such exercise") }
        for i in sets.indices where sets[i].exerciseId == id { sets[i].exerciseId = into }
        for (wid, w) in workoutStore {
            workoutStore[wid]?.items = w.items.map { var item = $0; if item.exercise.id == id { item.exercise = target }; return item }
        }
        for (sid, s) in sessionStore {
            sessionStore[sid]?.items = s.items.map { var item = $0; if item.exercise.id == id { item.exercise = target }; return item }
        }
        exerciseList.removeAll { $0.id == id }
        return target
    }
    public func setLineKind(sessionId: String, position: Int, kind: ExerciseKind?) async throws -> Session {
        lineKinds[sessionId, default: [:]][position] = kind
        return try await session(id: sessionId)
    }

    public func interpret(text: String, useAI: Bool) async throws -> [InterpretedItem] {
        try await Task.sleep(nanoseconds: 400_000_000)
        return text.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { line in
            let key = line.lowercased().replacingOccurrences(of: "s ", with: " ")
            if let e = exerciseList.first(where: { key.hasPrefix($0.name.lowercased().prefix(5)) }) {
                return InterpretedItem(line: line, exerciseId: e.id, name: e.name, kind: e.kind, source: "alias")
            }
            return InterpretedItem(line: line, name: line.capitalized, kind: .weight, source: "ai")
        }
    }

    /// Workouts I wrote, and ones shared with me.
    public func workouts() async throws -> [WorkoutSummary] {
        workoutStore.values.filter { $0.saved && canUse($0) }.map { w in
            WorkoutSummary(id: w.id, title: w.title, updatedAt: w.updatedAt, author: w.author, exercises: w.items.count,
                           lastDone: sessionStore.values.filter { $0.workoutId == w.id }.map(\.date).max(),
                           sharedWith: w.author.id == meId ? w.sharedWith ?? [] : [])
        }.sorted { $0.updatedAt > $1.updatedAt }
    }
    private func canUse(_ w: Workout) -> Bool { w.author.id == meId || (w.sharedWith ?? []).contains(meId) }
    public func workout(id: String) async throws -> Workout {
        guard var w = workoutStore[id], canUse(w) else { throw BackendError(status: 404, message: "No such workout") }
        if w.author.id != meId { w.sharedWith = [] }
        return w
    }
    public func shareWorkout(id: String, with ids: [String]) async throws -> Workout {
        guard let w = workoutStore[id], w.author.id == meId else { throw BackendError(status: 403, message: "Only the person who wrote this workout can share it") }
        let linked = Set((me.clients + me.trainers).map(\.id))
        let keep = ids.filter { linked.contains($0) }
        workoutStore[id]?.sharedWith = keep
        return try await workout(id: w.id)
    }
    public func saveWorkout(title: String, text: String, saved: Bool, items written: [InterpretedItem]) async throws -> Workout {
        let items = written.filter(\.isWarmup) + written.filter { !$0.isWarmup }
        let wi: [WorkoutItem] = items.enumerated().map { i, item in
            let ex = item.exerciseId.flatMap { id in exerciseList.first { $0.id == id } } ?? {
                let e = Exercise(id: nextId("e"), name: item.name, kind: item.kind)
                exerciseList.append(e)
                return e
            }()
            return WorkoutItem(position: i, line: item.line, prescription: item.prescription, exercise: ex,
                               kind: item.kind != ex.kind ? item.kind : nil, section: item.section ?? .work)
        }
        let w = Workout(id: nextId("w"), title: title.isEmpty ? "Workout" : title, text: text, saved: true, author: people[meId]!,
                        createdAt: today, updatedAt: today + "T23:59:00Z", items: wi)
        workoutStore[w.id] = w
        return w
    }
    public func setSaved(workoutId: String, saved: Bool) async throws -> Workout {
        let w = try await workout(id: workoutId)
        if w.author.id == meId {
            workoutStore[workoutId]?.saved = saved
        } else if !saved {
            let me = meId
            let left = (workoutStore[workoutId]?.sharedWith ?? []).filter { $0 != me }
            workoutStore[workoutId]?.sharedWith = left
        }
        return w
    }

    public func sessions(userId: String) async throws -> [SessionSummary] {
        sessionStore.values.filter { $0.people.contains { $0.id == userId } }
            .sorted { ($0.date, $0.createdAt) > ($1.date, $1.createdAt) }
            .map { s in
                SessionSummary(id: s.id, title: s.title, date: s.date, finishedAt: s.finishedAt,
                               exercises: workoutStore[s.workoutId ?? ""]?.items.count ?? s.items.count,
                               sets: sets.filter { $0.sessionId == s.id && $0.userId == userId }.count,
                               people: s.people.map(\.name).sorted().joined(separator: ", "))
            }
    }

    public func session(id: String) async throws -> Session {
        guard var s = sessionStore[id] else { throw BackendError(status: 404, message: "No such session") }
        if s.items.isEmpty, id.hasPrefix("s-past-"), let w = workoutStore[s.workoutId ?? ""] {
            s.items = w.items.map { SessionItem(position: $0.position, line: $0.line, prescription: $0.prescription, exercise: $0.exercise, people: [], kind: $0.kind, section: $0.section) }
        }
        s.items = s.items.map { item in
            var item = item
            if let k = lineKinds[id]?[item.position] { item.kind = k != item.exercise.kind ? k : nil }
            item.people = s.people.map { p in personSets(session: s, item: item, userId: p.id) }
            return item
        }
        return s
    }

    private func personSets(session s: Session, item: SessionItem, userId: String) -> PersonSets {
        let mine = sets.filter { $0.sessionId == s.id && $0.userId == userId && $0.position == item.position }.map(\.set)
        let other = sets.filter { $0.sessionId != s.id && $0.userId == userId && $0.exerciseId == item.exercise.id && $0.date <= s.date }
        let lastDate = other.map(\.date).max()
        let last = lastDate.map { d in LastTime(date: d, sets: other.filter { $0.date == d }.map(\.set)) }
        let weights = other.compactMap { $0.set.weight }
        let maxW = weights.max()
        return PersonSets(userId: userId, sets: mine, lastTime: last, maxWeight: maxW,
                          maxWeightReps: other.filter { $0.set.weight == maxW }.compactMap { $0.set.reps }.max(),
                          bestE1rm: Strength.bestEstimate(other.map(\.set)),
                          bestReps: other.compactMap { $0.set.reps }.max(), bestSeconds: other.compactMap { $0.set.seconds }.max())
    }

    public func startSession(workoutId: String, date: String, people ids: [String]) async throws -> Session {
        let w = try await workout(id: workoutId)
        // Its author doing it with people shares it with them.
        if w.author.id == meId {
            let had = w.sharedWith ?? []
            let me = meId
            let all = had + ids.filter { $0 != me && !had.contains($0) }
            workoutStore[w.id]?.sharedWith = all
        }
        let s = Session(id: nextId("s"), workoutId: w.id, title: w.title, date: date, createdBy: meId, createdAt: date + "T20:00:00Z",
                        finishedAt: nil, people: ids.compactMap { people[$0] },
                        items: w.items.map { SessionItem(position: $0.position, line: $0.line, prescription: $0.prescription, exercise: $0.exercise, people: [], kind: $0.kind, section: $0.section) })
        sessionStore[s.id] = s
        return try await session(id: s.id)
    }
    public func repeatSession(sessionId: String, date: String, people ids: [String]?) async throws -> Session {
        let src = try await session(id: sessionId)
        let who = ids.map { $0.compactMap { people[$0] } } ?? src.people
        let s = Session(id: nextId("s"), workoutId: src.workoutId, title: src.title, date: date, createdBy: meId,
                        createdAt: date + "T20:00:00Z", finishedAt: nil, people: who,
                        items: src.items.map { SessionItem(position: $0.position, line: $0.line, prescription: $0.prescription,
                                                           exercise: $0.exercise, people: [], kind: $0.kind, section: $0.section) })
        sessionStore[s.id] = s
        if let kinds = lineKinds[sessionId] { lineKinds[s.id] = kinds }
        return try await session(id: s.id)
    }
    public func putSets(sessionId: String, userId: String, position: Int, sets new: [SetEntry]) async throws {
        guard let s = try? await session(id: sessionId), let item = s.items.first(where: { $0.position == position }) else { return }
        sets.removeAll { $0.sessionId == sessionId && $0.userId == userId && $0.position == position }
        for (n, var e) in new.enumerated() {
            e.setNo = n + 1
            sets.append(StoredSet(sessionId: sessionId, userId: userId, position: position, exerciseId: item.exercise.id, date: s.date, set: e))
        }
    }
    public func startEmptySession(title: String, date: String, people ids: [String]) async throws -> Session {
        let s = Session(id: nextId("s"), workoutId: nil, title: title.isEmpty ? "Workout" : title, date: date, createdBy: meId,
                        createdAt: date + "T20:00:00Z", finishedAt: nil, people: ids.compactMap { people[$0] }, items: [])
        sessionStore[s.id] = s
        return try await session(id: s.id)
    }
    public func addItem(sessionId: String, exerciseId: String?, name: String, line: String?, kind wanted: ExerciseKind?, section: WorkoutSection) async throws -> Session {
        var s = try await session(id: sessionId)
        let known = exerciseId.flatMap { id in exerciseList.first { $0.id == id } }
            ?? exerciseList.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        let kind = wanted ?? known?.kind ?? .weight
        let ex = known ?? Exercise(id: nextId("e"), name: name, kind: kind)
        if !exerciseList.contains(ex) { exerciseList.append(ex) }
        s.items.append(SessionItem(position: (s.items.map(\.position).max() ?? -1) + 1, line: ex.name, prescription: nil, exercise: ex, people: [],
                                   kind: kind != ex.kind ? kind : nil, section: section))
        sessionStore[sessionId] = s
        return try await session(id: sessionId)
    }
    public func finish(sessionId: String) async throws -> Session {
        var s = try await session(id: sessionId)
        sets.removeAll { $0.sessionId == sessionId && !$0.set.done }
        let kept = Set(sets.filter { $0.sessionId == sessionId }.map(\.position))
        s.items = s.items.filter { kept.contains($0.position) }.map { var i = $0; i.people = []; return i }
        s.finishedAt = today + "T21:00:00Z"
        // Built as it went: logging it saves it as a workout, to do again.
        if s.workoutId == nil, !s.items.isEmpty {
            let order = s.items.filter(\.isWarmup) + s.items.filter { !$0.isWarmup }
            let w = Workout(id: nextId("w"), title: s.title, text: order.map(\.line).joined(separator: "\n"), saved: true,
                            author: people[meId]!, createdAt: today, updatedAt: today + "T23:59:00Z",
                            items: order.enumerated().map { n, i in
                                WorkoutItem(position: n, line: i.line, prescription: i.prescription, exercise: i.exercise, kind: i.kind, section: i.section)
                            })
            workoutStore[w.id] = w
            s.workoutId = w.id
        }
        sessionStore[sessionId] = s
        return try await session(id: sessionId)
    }
    public func deleteItem(sessionId: String, position: Int) async throws -> Session {
        var s = try await session(id: sessionId)
        sets.removeAll { $0.sessionId == sessionId && $0.position == position }
        s.items = s.items.filter { $0.position != position }.map { var i = $0; i.people = []; return i }
        sessionStore[sessionId] = s
        return try await session(id: sessionId)
    }
    public func reopen(sessionId: String) async throws -> Session {
        sessionStore[sessionId]?.finishedAt = nil
        return try await session(id: sessionId)
    }
    public func changeDate(sessionId: String, date: String) async throws -> Session {
        sessionStore[sessionId]?.date = date
        for i in sets.indices where sets[i].sessionId == sessionId { sets[i].date = date }
        return try await session(id: sessionId)
    }
    public func deleteSession(id: String) async throws {
        sessionStore[id] = nil
        sets.removeAll { $0.sessionId == id }
    }

    public func progress(userId: String) async throws -> [ProgressEntry] {
        let mine = sets.filter { $0.userId == userId }
        return Set(mine.map(\.exerciseId)).compactMap { exId -> ProgressEntry? in
            guard let ex = exerciseList.first(where: { $0.id == exId }), ex.kind != .checkoff else { return nil }
            let h = makeHistory(ex, mine.filter { $0.exerciseId == exId })
            let s = h.summary
            return ProgressEntry(exercise: ex, maxWeight: s.maxWeight, maxWeightReps: s.maxWeightReps, bestE1rm: s.bestE1rm,
                                 bestE1rmDate: s.bestE1rmDate, e1rmThen: s.e1rmThen, bestReps: s.bestReps, bestSeconds: s.bestSeconds,
                                 lastDate: s.lastDate, days: s.days,
                                 e1rmChange: s.bestE1rm.flatMap { b in s.e1rmThen.map { ((b - $0) * 10).rounded() / 10 } },
                                 recent: h.points.suffix(12).map { RecentPoint(date: $0.date, e1rm: $0.e1rm, bestReps: $0.bestReps, bestSeconds: $0.bestSeconds) })
        }.sorted { ($0.lastDate ?? "", $0.exercise.name) > ($1.lastDate ?? "", $1.exercise.name) }
    }

    public func history(userId: String, exerciseId: String) async throws -> ExerciseHistory {
        guard let ex = exerciseList.first(where: { $0.id == exerciseId }) else { throw BackendError(status: 404, message: "No such exercise") }
        return makeHistory(ex, sets.filter { $0.userId == userId && $0.exerciseId == exerciseId })
    }

    private func makeHistory(_ ex: Exercise, _ rows: [StoredSet]) -> ExerciseHistory {
        let days = Set(rows.map(\.date)).sorted()
        let points: [DayPoint] = days.map { d in
            let s = rows.filter { $0.date == d }.map(\.set)
            let top = s.compactMap(\.weight).max()
            return DayPoint(date: d, e1rm: Strength.bestEstimate(s), topWeight: top,
                            topWeightReps: s.filter { $0.weight == top }.compactMap(\.reps).max(),
                            bestReps: s.compactMap(\.reps).max(), bestSeconds: s.compactMap(\.seconds).max(),
                            volume: s.reduce(0) { $0 + ($1.weight ?? 0) * Double($1.reps ?? 0) }, sets: s.count)
        }
        let best = points.compactMap(\.e1rm).max()
        let then = points.first?.e1rm
        let maxW = points.compactMap(\.topWeight).max()
        let summary = ProgressSummary(maxWeight: maxW, maxWeightReps: points.filter { $0.topWeight == maxW }.compactMap(\.topWeightReps).max(),
                                      bestE1rm: best, bestE1rmDate: points.last { $0.e1rm == best }?.date, e1rmThen: then,
                                      bestReps: points.compactMap(\.bestReps).max(), bestSeconds: points.compactMap(\.bestSeconds).max(),
                                      lastDate: points.last?.date, days: points.count)
        let sessions = Dictionary(grouping: rows, by: \.sessionId).map { id, r in
            HistorySession(sessionId: id, date: r[0].date, sets: r.map(\.set).sorted { $0.setNo < $1.setNo })
        }.sorted { $0.date > $1.date }
        return ExerciseHistory(exercise: ex, summary: summary, points: points, sessions: sessions)
    }
}
