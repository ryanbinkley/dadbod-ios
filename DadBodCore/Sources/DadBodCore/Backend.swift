import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Everything the app asks of the server. `APIClient` talks to the real one; `DemoBackend`
/// keeps sample data in memory for screenshots and previews.
public protocol Backend: Sendable {
    func signInWithApple(identityToken: String, name: String?) async throws -> SignInResult
    func me() async throws -> Me
    func updateName(_ name: String) async throws -> Me
    func signOut() async throws
    func deleteAccount() async throws

    func createInvite(kind: String) async throws -> Invite
    func acceptInvite(code: String) async throws -> Me
    func unlink(personId: String) async throws -> Me

    func exercises() async throws -> [Exercise]
    func updateExercise(id: String, name: String?, kind: ExerciseKind?) async throws -> Exercise
    /// The exercise list with tags, nicknames and use counts.
    func exerciseList() async throws -> [ExerciseListing]
    func updateTags(exerciseId: String, tags: ExerciseTags) async throws -> Exercise
    /// Folds one exercise into another: its sets and workouts move over, and it's deleted.
    func mergeExercise(id: String, into: String) async throws -> Exercise
    /// Reads a written workout. `useAI` false: only simple rules, nothing is sent to Claude.
    func interpret(text: String, useAI: Bool) async throws -> [InterpretedItem]

    func workouts() async throws -> [WorkoutSummary]
    func workout(id: String) async throws -> Workout
    func saveWorkout(title: String, text: String, saved: Bool, items: [InterpretedItem]) async throws -> Workout
    /// For a workout I wrote: false hides it from everyone. For one shared with me: takes it out of my Workouts.
    func setSaved(workoutId: String, saved: Bool) async throws -> Workout
    /// For a workout I wrote: who else sees it (any of my trainers and clients). Replaces the list.
    func shareWorkout(id: String, with people: [String]) async throws -> Workout

    func sessions(userId: String) async throws -> [SessionSummary]
    func session(id: String) async throws -> Session
    func startSession(workoutId: String, date: String, people: [String]) async throws -> Session
    /// Does a past workout again on `date`, with the same people unless others are given.
    func repeatSession(sessionId: String, date: String, people: [String]?) async throws -> Session
    func putSets(sessionId: String, userId: String, position: Int, sets: [SetEntry]) async throws
    /// A workout with nothing in it yet, built as it goes. Logging it saves it as a workout.
    func startEmptySession(title: String, date: String, people: [String]) async throws -> Session
    /// Adds an exercise to a session. `line` is what was typed when it differs from the exercise's name
    /// (remembered as a nickname); a nil kind lets the server guess one for a new exercise.
    func addItem(sessionId: String, exerciseId: String?, name: String, line: String?, kind: ExerciseKind?, section: WorkoutSection) async throws -> Session
    /// Switches how one line of a session is logged; nil goes back to the exercise's usual kind.
    func setLineKind(sessionId: String, position: Int, kind: ExerciseKind?) async throws -> Session
    /// Logs the workout as done: exercises nobody did and sets left unticked are dropped.
    func finish(sessionId: String) async throws -> Session
    /// Takes an exercise off a session, with everyone's sets for it.
    func deleteItem(sessionId: String, position: Int) async throws -> Session
    func reopen(sessionId: String) async throws -> Session
    func changeDate(sessionId: String, date: String) async throws -> Session
    func deleteSession(id: String) async throws

    func progress(userId: String) async throws -> [ProgressEntry]
    func history(userId: String, exerciseId: String) async throws -> ExerciseHistory
}

public struct BackendError: LocalizedError, Sendable {
    public var status: Int
    public var message: String
    public var errorDescription: String? { message }
    public var isSignedOut: Bool { status == 401 }
    public init(status: Int, message: String) { self.status = status; self.message = message }
}

/// Talks JSON to DadBod's server (server/ in this repo).
public final class APIClient: Backend, @unchecked Sendable {
    public let baseURL: URL
    private let lock = NSLock()
    private var _token: String?
    private let session: URLSession

    public var token: String? {
        get { lock.lock(); defer { lock.unlock() }; return _token }
        set { lock.lock(); _token = newValue; lock.unlock() }
    }

    public init(baseURL: URL, token: String?, session: URLSession = .shared) {
        self.baseURL = baseURL
        self._token = token
        self.session = session
    }

    private struct Empty: Codable {}
    private struct ErrorBody: Decodable { var error: String }

    private func send<T: Decodable>(_ method: String, _ path: String, query: [String: String] = [:]) async throws -> T {
        try await send(method, path, query: query, body: Optional<Empty>.none)
    }

    private func send<T: Decodable, B: Encodable>(_ method: String, _ path: String, query: [String: String] = [:], body: B?) async throws -> T {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var req = URLRequest(url: components.url!)
        req.httpMethod = method
        req.timeoutInterval = 60
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(body)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw BackendError(status: 0, message: "Couldn't reach DadBod's server. Check the connection and try again.")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let message = (try? JSONDecoder().decode(ErrorBody.self, from: data).error) ?? "The server answered \(status)."
            throw BackendError(status: status, message: message)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private struct OK: Decodable {}

    public func signInWithApple(identityToken: String, name: String?) async throws -> SignInResult {
        struct B: Encodable { var identityToken: String; var name: String? }
        let r: SignInResult = try await send("POST", "auth/apple", body: B(identityToken: identityToken, name: name))
        token = r.token
        return r
    }
    /// Test-only sign-in by name; works only on a local server started with DEV_AUTH=1.
    public func signInForDevelopment(name: String) async throws -> SignInResult {
        struct B: Encodable { var name: String }
        let r: SignInResult = try await send("POST", "auth/dev", body: B(name: name))
        token = r.token
        return r
    }
    public func me() async throws -> Me { try await send("GET", "me") }
    public func updateName(_ name: String) async throws -> Me {
        struct B: Encodable { var name: String }
        return try await send("PATCH", "me", body: B(name: name))
    }
    public func signOut() async throws { let _: OK = try await send("POST", "auth/signout"); token = nil }
    public func deleteAccount() async throws { let _: OK = try await send("DELETE", "me"); token = nil }

    public func createInvite(kind: String) async throws -> Invite {
        struct B: Encodable { var kind: String }
        return try await send("POST", "invites", body: B(kind: kind))
    }
    public func acceptInvite(code: String) async throws -> Me {
        struct B: Encodable { var code: String }
        return try await send("POST", "invites/accept", body: B(code: code))
    }
    public func unlink(personId: String) async throws -> Me { try await send("DELETE", "people/\(personId)") }

    public func exercises() async throws -> [Exercise] { try await send("GET", "exercises") }
    public func updateExercise(id: String, name: String?, kind: ExerciseKind?) async throws -> Exercise {
        struct B: Encodable { var name: String?; var kind: ExerciseKind? }
        return try await send("PATCH", "exercises/\(id)", body: B(name: name, kind: kind))
    }
    public func exerciseList() async throws -> [ExerciseListing] { try await send("GET", "exercises") }
    public func updateTags(exerciseId: String, tags: ExerciseTags) async throws -> Exercise {
        struct B: Encodable { var tags: ExerciseTags }
        return try await send("PATCH", "exercises/\(exerciseId)", body: B(tags: tags))
    }
    public func mergeExercise(id: String, into: String) async throws -> Exercise {
        struct B: Encodable { var into: String }
        return try await send("POST", "exercises/\(id)/merge", body: B(into: into))
    }
    public func setLineKind(sessionId: String, position: Int, kind: ExerciseKind?) async throws -> Session {
        struct B: Encodable {
            var kind: ExerciseKind?
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(kind, forKey: .kind) // null on purpose: back to the usual kind
            }
            enum CodingKeys: String, CodingKey { case kind }
        }
        return try await send("PATCH", "sessions/\(sessionId)/items/\(position)", body: B(kind: kind))
    }
    public func interpret(text: String, useAI: Bool) async throws -> [InterpretedItem] {
        struct B: Encodable { var text: String; var ai: Bool }
        struct R: Decodable { var items: [InterpretedItem] }
        let r: R = try await send("POST", "interpret", body: B(text: text, ai: useAI))
        return r.items
    }

    public func workouts() async throws -> [WorkoutSummary] { try await send("GET", "workouts") }
    public func workout(id: String) async throws -> Workout { try await send("GET", "workouts/\(id)") }
    public func saveWorkout(title: String, text: String, saved: Bool, items: [InterpretedItem]) async throws -> Workout {
        struct B: Encodable { var title: String; var text: String; var saved: Bool; var items: [WorkoutItemUpload] }
        return try await send("POST", "workouts", body: B(title: title, text: text, saved: saved, items: items.map(WorkoutItemUpload.init)))
    }
    public func setSaved(workoutId: String, saved: Bool) async throws -> Workout {
        struct B: Encodable { var saved: Bool }
        return try await send("PATCH", "workouts/\(workoutId)", body: B(saved: saved))
    }
    public func shareWorkout(id: String, with people: [String]) async throws -> Workout {
        struct B: Encodable { var people: [String] }
        return try await send("PUT", "workouts/\(id)/shares", body: B(people: people))
    }

    public func sessions(userId: String) async throws -> [SessionSummary] { try await send("GET", "sessions", query: ["user": userId]) }
    public func session(id: String) async throws -> Session { try await send("GET", "sessions/\(id)") }
    public func startSession(workoutId: String, date: String, people: [String]) async throws -> Session {
        struct B: Encodable { var workoutId: String; var date: String; var people: [String] }
        return try await send("POST", "sessions", body: B(workoutId: workoutId, date: date, people: people))
    }
    public func repeatSession(sessionId: String, date: String, people: [String]?) async throws -> Session {
        struct B: Encodable { var date: String; var people: [String]? }
        return try await send("POST", "sessions/\(sessionId)/repeat", body: B(date: date, people: people))
    }
    public func putSets(sessionId: String, userId: String, position: Int, sets: [SetEntry]) async throws {
        struct B: Encodable { var userId: String; var position: Int; var sets: [SetUpload] }
        let _: OK = try await send("PUT", "sessions/\(sessionId)/sets", body: B(userId: userId, position: position, sets: sets.map(\.upload)))
    }
    public func startEmptySession(title: String, date: String, people: [String]) async throws -> Session {
        struct B: Encodable { var title: String; var date: String; var people: [String] }
        return try await send("POST", "sessions", body: B(title: title, date: date, people: people))
    }
    public func addItem(sessionId: String, exerciseId: String?, name: String, line: String?, kind: ExerciseKind?, section: WorkoutSection) async throws -> Session {
        struct B: Encodable { var exerciseId: String?; var name: String; var line: String?; var kind: ExerciseKind?; var section: WorkoutSection }
        return try await send("POST", "sessions/\(sessionId)/items", body: B(exerciseId: exerciseId, name: name, line: line, kind: kind, section: section))
    }
    public func finish(sessionId: String) async throws -> Session { try await send("POST", "sessions/\(sessionId)/finish") }
    public func deleteItem(sessionId: String, position: Int) async throws -> Session {
        try await send("DELETE", "sessions/\(sessionId)/items/\(position)")
    }
    public func reopen(sessionId: String) async throws -> Session {
        struct B: Encodable { var finished = false }
        return try await send("PATCH", "sessions/\(sessionId)", body: B())
    }
    public func changeDate(sessionId: String, date: String) async throws -> Session {
        struct B: Encodable { var date: String }
        return try await send("PATCH", "sessions/\(sessionId)", body: B(date: date))
    }
    public func deleteSession(id: String) async throws { let _: OK = try await send("DELETE", "sessions/\(id)") }

    public func progress(userId: String) async throws -> [ProgressEntry] { try await send("GET", "progress", query: ["user": userId]) }
    public func history(userId: String, exerciseId: String) async throws -> ExerciseHistory {
        try await send("GET", "progress/\(exerciseId)", query: ["user": userId])
    }
}

public extension Backend {
    func interpret(text: String) async throws -> [InterpretedItem] {
        try await interpret(text: text, useAI: true)
    }

    /// Adds an exercise as written in a workout: no nickname to remember, a known kind.
    func addItem(sessionId: String, exerciseId: String?, name: String, kind: ExerciseKind, section: WorkoutSection) async throws -> Session {
        try await addItem(sessionId: sessionId, exerciseId: exerciseId, name: name, line: nil, kind: kind, section: section)
    }
}
