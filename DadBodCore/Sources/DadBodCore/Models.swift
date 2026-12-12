import Foundation

// The server's JSON, as Swift types. Field names match server/src/index.ts.

public enum ExerciseKind: String, Codable, CaseIterable, Sendable, Hashable {
    case weight, bodyweight, timed, checkoff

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
    public init(id: String, name: String, kind: ExerciseKind) { self.id = id; self.name = name; self.kind = kind }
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

    enum CodingKeys: String, CodingKey { case line, prescription, exerciseId, name, kind, source }

    public init(line: String, prescription: String? = nil, exerciseId: String? = nil, name: String, kind: ExerciseKind, source: String = "guess") {
        self.line = line; self.prescription = prescription; self.exerciseId = exerciseId
        self.name = name; self.kind = kind; self.source = source
    }

    public var isNew: Bool { exerciseId == nil }
}

public struct WorkoutItem: Codable, Hashable, Sendable {
    public var position: Int
    public var line: String
    public var prescription: String?
    public var exercise: Exercise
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
}

public struct WorkoutSummary: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var updatedAt: String
    public var author: Person
    public var exercises: Int
    public var lastDone: String?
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

    public init(_ item: InterpretedItem) {
        line = item.line; prescription = item.prescription; exerciseId = item.exerciseId
        name = item.name; kind = item.kind
    }
}
