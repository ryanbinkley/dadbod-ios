import DadBodCore
import Foundation
import Observation

/// Who's signed in, and the backend everyone talks to.
@MainActor
@Observable
final class AppModel {
    enum State: Equatable { case starting, signedOut, signedIn }

    let backend: Backend
    let isDemo: Bool
    /// False when Config/DadBod.xcconfig has no server host yet.
    let hasServer: Bool
    /// The privacy policy, served by DadBod's server.
    static var privacyURL: URL {
        let host = (Bundle.main.object(forInfoDictionaryKey: "DadBodServerHost") as? String ?? "")
            .trimmingCharacters(in: .whitespaces)
        let base = host.isEmpty ? "https://dadbod.ryanbinkley.workers.dev" : (host.hasPrefix("http") ? host : "https://\(host)")
        return URL(string: base + "/privacy")!
    }
    var state: State = .starting
    var me: Me?
    /// Bumped after a workout is saved or finished, so lists reload.
    var changes = 0
    /// The selected tab, so the home screen's buttons can jump to another one.
    var tab: AppTab = .home
    /// Bumped to pop every tab's navigation back to its first screen (after logging a workout).
    var goHome = 0

    /// The workout being done right now, so it can be got back to from any tab.
    struct LiveWorkout: Equatable { var id: String; var title: String }
    var live: LiveWorkout?
    /// A workout for Home to open (Home pushes it and clears this).
    var resume: String?
    /// The workout each tab is showing, so the Resume bar stays out of its way there.
    var onScreen: [AppTab: String] = [:]

    /// Go to a workout in progress: it always opens on Home, wherever it was started.
    func openWorkout(_ id: String) {
        tab = .home
        resume = id
    }

    init() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-demo") {
            let today = args.firstIndex(of: "-today").flatMap { i in args.indices.contains(i + 1) ? args[i + 1] : nil } ?? Day.string(Date())
            let who = args.firstIndex(of: "-as").flatMap { i in args.indices.contains(i + 1) ? args[i + 1] : nil } ?? "jo"
            backend = DemoBackend(today: today, asUser: who)
            isDemo = true
            hasServer = true
        } else {
            let host = (Bundle.main.object(forInfoDictionaryKey: "DadBodServerHost") as? String ?? "")
                .trimmingCharacters(in: .whitespaces)
            hasServer = !host.isEmpty
            let base = host.hasPrefix("http") ? host : "https://\(host.isEmpty ? "localhost" : host)"
            backend = APIClient(baseURL: URL(string: base)!, token: Keychain.token)
            isDemo = false
        }
    }

    func start() async {
        if isDemo {
            me = try? await backend.me()
            state = .signedIn
            return
        }
        guard Keychain.token != nil else { state = .signedOut; return }
        do {
            me = try await backend.me()
            state = .signedIn
        } catch let error as BackendError where error.isSignedOut {
            signedOutLocally()
        } catch {
            // Offline: stay on the sign-in screen's retry rather than signing out.
            state = me == nil ? .signedOut : .signedIn
        }
    }

    func signIn(identityToken: String, name: String?) async throws {
        let result = try await backend.signInWithApple(identityToken: identityToken, name: name)
        Keychain.token = result.token
        me = result.me
        state = .signedIn
    }

    func refreshMe() async {
        if let m = try? await backend.me() { me = m }
    }

    func signOut() async {
        try? await backend.signOut()
        signedOutLocally()
    }

    func deleteAccount() async throws {
        try await backend.deleteAccount()
        signedOutLocally()
    }

    private func signedOutLocally() {
        live = nil
        Keychain.token = nil
        (backend as? APIClient)?.token = nil
        me = nil
        state = .signedOut
    }

    /// Handles an error from a screen: a signed-out answer sends everyone back to sign in.
    /// The message to show for an error, or nil for one not worth showing (a cancelled request).
    func handle(_ error: Error) -> String? {
        if error is CancellationError { return nil }
        if let e = error as? BackendError, e.isSignedOut { signedOutLocally() }
        return error.localizedDescription
    }

    func name(of userId: String) -> String {
        me?.people.first { $0.id == userId }?.displayName ?? me?.trainers.first { $0.id == userId }?.displayName ?? "Someone"
    }
}
