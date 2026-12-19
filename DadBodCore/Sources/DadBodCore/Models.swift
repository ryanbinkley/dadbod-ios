import Foundation

// The server's JSON, as Swift types. Field names match server/src/index.ts.

public enum ExerciseKind: String, Codable, CaseIterable, Sendable, Hashable {
    case weight, bodyweight, timed, checkoff

    /// How many numbers a set has: weight and reps, reps, seconds, or none for a warm-up ticked off.
    public var numberBoxes: Int {
        switch self {
        case .weight: 2
        case .bodyweight, .timed: 1
        case .checkoff: 0
        }
    }

    public var label: String {
        switch self {
        case .weight: "Weights"
        case .bodyweight: "Bodyweight"
        case .timed: "Timed"
        case .checkoff: "Warm-up"
        }
    }

    public var systemImage: String {
        switch self {
        case .weight: "dumbbell.fill"
        case .bodyweight: "figure.strengthtraining.functional"
        case .timed: "stopwatch.fill"
        case .checkoff: "checkmark.circle.fill"
        }
    }
}

/// The part of a workout a line is in.
public enum WorkoutSection: String, Codable, CaseIterable, Sendable, Hashable {
    case warmup, work

    public var label: String {
        switch self {
        case .warmup: "Warm-up"
        case .work: "Workout"
        }
    }
}

public struct Person: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
    public var displayName: String { name.isEmpty ? "No name yet" : name }
}

public struct Me: Codable, Hashable, Sendable {
    public var user: Person
    public var trainers: [Person]
    public var clients: [Person]
    public init(user: Person, trainers: [Person], clients: [Person]) {
        self.user = user; self.trainers = trainers; self.clients = clients
    }
    /// Me first, then my clients: the people I can start workouts for and see progress of.
    public var people: [Person] { [user] + clients }
    public var isTrainer: Bool { !clients.isEmpty }
    /// My clients, then my trainers: who I can share a workout with.
    public var linked: [Person] {
        var seen = Set<String>()
        return (clients + trainers).filter { $0.id != user.id && seen.insert($0.id).inserted }
    }
}

public struct SignInResult: Codable, Sendable {
    public var token: String
    public var user: Person
    public var trainers: [Person]
    public var clients: [Person]
    public var me: Me { Me(user: user, trainers: trainers, clients: clients) }
}

public struct Exercise: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var kind: ExerciseKind
    /// Sent with the exercise list; nil inside workouts and sessions.
    public var tags: ExerciseTags?
    public init(id: String, name: String, kind: ExerciseKind, tags: ExerciseTags? = nil) {
        self.id = id; self.name = name; self.kind = kind; self.tags = tags
    }
}

/// The four ways an exercise is filed, for sorting and filtering the exercise list.
public enum TagGroup: String, CaseIterable, Identifiable, Sendable {
    case bodyPart, movement, role, equipment

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .bodyPart: "Body part"
        case .movement: "Movement"
        case .role: "Role"
        case .equipment: "Equipment"
        }
    }

    /// The allowed words, as the server has them (server/src/text.ts).
    public var values: [String] {
        switch self {
        case .bodyPart: ["legs", "glutes", "chest", "back", "shoulders", "arms", "core", "full_body"]
        case .movement: ["push", "pull", "squat", "hinge", "lunge", "carry", "rotation", "other"]
        case .role: ["warmup", "main", "accessory", "conditioning"]
        case .equipment: ["barbell", "dumbbell", "kettlebell", "cable", "machine", "smith", "landmine", "band", "bodyweight", "other"]
        }
    }

    public static func label(_ value: String) -> String {
        switch value {
        case "full_body": "Full body"
        case "glutes": "Glutes & hips"
        case "warmup": "Warm-up & mobility"
        case "main": "Main lift"
        case "conditioning": "Conditioning"
        case "rotation": "Rotation"
        case "smith": "Smith machine"
        default: value.prefix(1).uppercased() + value.dropFirst()
        }
    }
}

public struct ExerciseTags: Codable, Hashable, Sendable {
    public var bodyPart: String?
    public var movement: String?
    public var role: String?
    public var equipment: String?

    public init(bodyPart: String? = nil, movement: String? = nil, role: String? = nil, equipment: String? = nil) {
        self.bodyPart = bodyPart; self.movement = movement; self.role = role; self.equipment = equipment
    }

    public subscript(group: TagGroup) -> String? {
        get {
            switch group {
            case .bodyPart: bodyPart
            case .movement: movement
            case .role: role
            case .equipment: equipment
            }
        }
        set {
            switch group {
            case .bodyPart: bodyPart = newValue
            case .movement: movement = newValue
            case .role: role = newValue
            case .equipment: equipment = newValue
            }
        }
    }

    /// Sends every tag, unset ones as null, so clearing a tag reaches the server.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(bodyPart, forKey: .bodyPart)
        try c.encode(movement, forKey: .movement)
        try c.encode(role, forKey: .role)
        try c.encode(equipment, forKey: .equipment)
    }
}

/// One exercise in the exercise list: its nicknames (for search) and how much it's used.
public struct ExerciseListing: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var kind: ExerciseKind
    public var tags: ExerciseTags
    public var aliases: [String]
    /// Sets logged by anyone.
    public var uses: Int
    /// When I last did it.
    public var lastDone: String?

    public init(id: String, name: String, kind: ExerciseKind, tags: ExerciseTags, aliases: [String] = [], uses: Int = 0, lastDone: String? = nil) {
        self.id = id; self.name = name; self.kind = kind; self.tags = tags; self.aliases = aliases; self.uses = uses; self.lastDone = lastDone
    }

    public var exercise: Exercise { Exercise(id: id, name: name, kind: kind, tags: tags) }

    /// Every word of the search appears in the name or one nickname ("bp", "hex dl").
    public func matches(_ search: String) -> Bool {
        let words = search.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard !words.isEmpty else { return true }
        let texts = [name.lowercased()] + aliases
        return texts.contains { t in words.allSatisfy { t.contains($0) } }
    }
}

/// One line of a written workout, as read by the server.
public struct InterpretedItem: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var line: String
    public var prescription: String?
    /// An existing exercise, or nil for a new one called `name`.
    public var exerciseId: String?
    public var name: String
    public var kind: ExerciseKind
    /// "alias" (seen before), "ai" (read by Claude) or "guess" (simple rules).
    public var source: String
    /// For a new exercise, Claude's suggested tags.
    public var tags: ExerciseTags?
    /// Which box it was written in; nil means the working sets.
    public var section: WorkoutSection?

    enum CodingKeys: String, CodingKey { case line, prescription, exerciseId, name, kind, source, tags, section }

    public init(line: String, prescription: String? = nil, exerciseId: String? = nil, name: String, kind: ExerciseKind,
                source: String = "guess", tags: ExerciseTags? = nil, section: WorkoutSection? = nil) {
        self.line = line; self.prescription = prescription; self.exerciseId = exerciseId
        self.name = name; self.kind = kind; self.source = source; self.tags = tags; self.section = section
    }

    public var isWarmup: Bool { section == .warmup }

    public var isNew: Bool { exerciseId == nil }
}

public struct WorkoutItem: Codable, Hashable, Sendable {
    public var position: Int
    public var line: String
    public var prescription: String?
    public var exercise: Exercise
    /// How this line is logged, when it differs from the exercise's usual kind.
    public var kind: ExerciseKind? = nil
    public var section: WorkoutSection? = nil

    public var logKind: ExerciseKind { kind ?? exercise.kind }
    public var isWarmup: Bool { section == .warmup }
}

public struct Workout: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var text: String
    public var saved: Bool
    public var author: Person
    public var createdAt: String
    public var updatedAt: String
    public var items: [WorkoutItem]
    /// Who it's shared with besides its author (ids). Only its author is told; empty for anyone else.
    public var sharedWith: [String]?
}

public struct WorkoutSummary: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var updatedAt: String
    public var author: Person
    public var exercises: Int
    public var lastDone: String?
    /// Who it's shared with besides its author (ids). Only its author is told; empty for anyone else.
    public var sharedWith: [String]?
}

public struct SetEntry: Codable, Hashable, Sendable {
    public var setNo: Int
    public var weight: Double?
    public var reps: Int?
    public var seconds: Int?
    public var done: Bool

    public init(setNo: Int = 0, weight: Double? = nil, reps: Int? = nil, seconds: Int? = nil, done: Bool = true) {
        self.setNo = setNo; self.weight = weight; self.reps = reps; self.seconds = seconds; self.done = done
    }

    /// What to send back: the server numbers sets itself.
    public var upload: SetUpload { SetUpload(weight: weight, reps: reps, seconds: seconds, done: done) }

    /// Anything typed or filled in: a weight, reps or seconds.
    public var hasNumber: Bool { weight != nil || reps != nil || seconds != nil }
}

public struct SetUpload: Codable, Hashable, Sendable {
    public var weight: Double?
    public var reps: Int?
    public var seconds: Int?
    public var done: Bool
}

public struct LastTime: Codable, Hashable, Sendable {
    public var date: String
    public var sets: [SetEntry]
}

/// One person's part of one exercise in a session.
public struct PersonSets: Codable, Hashable, Sendable {
    public var userId: String
    public var sets: [SetEntry]
    public var lastTime: LastTime?
    public var maxWeight: Double?
    public var maxWeightReps: Int?
    public var bestE1rm: Double?
    public var bestReps: Int?
    public var bestSeconds: Int?

    public init(userId: String, sets: [SetEntry] = [], lastTime: LastTime? = nil, maxWeight: Double? = nil,
                maxWeightReps: Int? = nil, bestE1rm: Double? = nil, bestReps: Int? = nil, bestSeconds: Int? = nil) {
        self.userId = userId; self.sets = sets; self.lastTime = lastTime; self.maxWeight = maxWeight
        self.maxWeightReps = maxWeightReps; self.bestE1rm = bestE1rm; self.bestReps = bestReps; self.bestSeconds = bestSeconds
    }
}

public struct SessionItem: Codable, Hashable, Sendable {
    public var position: Int
    public var line: String
    public var prescription: String?
    public var exercise: Exercise
    public var people: [PersonSets]
    /// How this line is logged (weighted, timed...), which can differ from the exercise's usual kind.
    public var kind: ExerciseKind? = nil
    public var section: WorkoutSection? = nil

    public var logKind: ExerciseKind { kind ?? exercise.kind }
    public var isWarmup: Bool { section == .warmup }

    public func sets(for userId: String) -> PersonSets {
        people.first { $0.userId == userId } ?? PersonSets(userId: userId)
    }
}

public struct Session: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var workoutId: String?
    public var title: String
    public var date: String
    public var createdBy: String?
    public var createdAt: String
    public var finishedAt: String?
    public var people: [Person]
    public var items: [SessionItem]

    public var isFinished: Bool { finishedAt != nil }
}

public struct SessionSummary: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var date: String
    public var finishedAt: String?
    public var exercises: Int
    public var sets: Int
    public var people: String?
}

public struct RecentPoint: Codable, Hashable, Sendable {
    public var date: String
    public var e1rm: Double?
    public var bestReps: Int?
    public var bestSeconds: Int?
}

/// One exercise's bests for one person, for the Progress list.
public struct ProgressEntry: Codable, Hashable, Identifiable, Sendable {
    public var exercise: Exercise
    public var maxWeight: Double?
    public var maxWeightReps: Int?
    public var bestE1rm: Double?
    public var bestE1rmDate: String?
    public var e1rmThen: Double?
    public var bestReps: Int?
    public var bestSeconds: Int?
    public var lastDate: String?
    public var days: Int
    public var e1rmChange: Double?
    public var recent: [RecentPoint]
    public var id: String { exercise.id }
}

public struct DayPoint: Codable, Hashable, Sendable {
    public var date: String
    public var e1rm: Double?
    public var topWeight: Double?
    public var topWeightReps: Int?
    public var bestReps: Int?
    public var bestSeconds: Int?
    public var volume: Double
    public var sets: Int
}

public struct ProgressSummary: Codable, Hashable, Sendable {
    public var maxWeight: Double?
    public var maxWeightReps: Int?
    public var bestE1rm: Double?
    public var bestE1rmDate: String?
    public var e1rmThen: Double?
    public var bestReps: Int?
    public var bestSeconds: Int?
    public var lastDate: String?
    public var days: Int
}

public struct HistorySession: Codable, Hashable, Sendable {
    public var sessionId: String
    public var date: String
    public var sets: [SetEntry]
}

public struct ExerciseHistory: Codable, Hashable, Sendable {
    public var exercise: Exercise
    public var summary: ProgressSummary
    public var points: [DayPoint]
    public var sessions: [HistorySession]
}

public struct Invite: Codable, Hashable, Sendable, Identifiable {
    public var code: String
    public var kind: String
    public var expiresAt: String
    public var id: String { code }
}

/// What to send when saving a workout: an existing exercise, or the name and kind of a new one.
public struct WorkoutItemUpload: Codable, Hashable, Sendable {
    public var line: String
    public var prescription: String?
    public var exerciseId: String?
    public var name: String
    public var kind: ExerciseKind
    public var tags: ExerciseTags?
    public var section: WorkoutSection?

    public init(_ item: InterpretedItem) {
        line = item.line; prescription = item.prescription; exerciseId = item.exerciseId
        name = item.name; kind = item.kind; tags = item.tags; section = item.section
    }
}
