import DadBodCore
import SwiftUI

@main
struct DadBodApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    init() { Theme.applyBarAppearance() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .task { await model.start() }
                .onChange(of: scenePhase) { (_: ScenePhase, phase: ScenePhase) in
                    // A Watch or Oura may have saved a workout DadBod also saved: keep just theirs.
                    if phase == .active { Task.detached { await AppleHealth.shared.tidy() } }
                }
        }
    }
}

enum AppTab: Hashable { case home, workouts, progress, people }

private struct AppTabKey: EnvironmentKey { static let defaultValue: AppTab = .home }
extension EnvironmentValues {
    /// Which tab a screen is in.
    var appTab: AppTab {
        get { self[AppTabKey.self] }
        set { self[AppTabKey.self] = newValue }
    }
}

/// Places a screen can open, shared by every tab's navigation stack.
enum Route: Hashable {
    case session(String)
    case workout(String)
    case exercise(userId: String, exerciseId: String, name: String)
    case exercises
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.state {
        case .starting:
            ProgressView().controlSize(.large)
        case .signedOut:
            SignInView()
        case .signedIn:
            MainTabs()
        }
    }
}

struct MainTabs: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        // Solid tab bar: long workouts scroll under it, and see-through text clashed.
        TabView(selection: $model.tab) {
            TodayView()
                .safeAreaInset(edge: .bottom) { ResumeBar(tab: .home) }
                .environment(\.appTab, .home)
                .tag(AppTab.home)
                .tabItem { Label("Home", systemImage: "trophy.fill") }
                .toolbarBackground(.visible, for: .tabBar)
            LibraryView()
                .safeAreaInset(edge: .bottom) { ResumeBar(tab: .workouts) }
                .environment(\.appTab, .workouts)
                .tag(AppTab.workouts)
                .tabItem { Label("Workouts", systemImage: "list.bullet.rectangle") }
                .toolbarBackground(.visible, for: .tabBar)
            ProgressTab()
                .safeAreaInset(edge: .bottom) { ResumeBar(tab: .progress) }
                .environment(\.appTab, .progress)
                .tag(AppTab.progress)
                .tabItem { Label("Progress", systemImage: "chart.line.uptrend.xyaxis") }
                .toolbarBackground(.visible, for: .tabBar)
            PeopleView()
                .safeAreaInset(edge: .bottom) { ResumeBar(tab: .people) }
                .environment(\.appTab, .people)
                .tag(AppTab.people)
                .tabItem { Label("People", systemImage: "person.2.fill") }
                .toolbarBackground(.visible, for: .tabBar)
        }
    }
}

extension View {
    /// Opens the shared routes.
    func dadbodDestinations() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .session(let id): SessionView(sessionId: id)
            case .workout(let id): WorkoutDetailView(workoutId: id)
            case let .exercise(userId, exerciseId, name): ExerciseProgressView(userId: userId, exerciseId: exerciseId, name: name)
            case .exercises: ExercisesView()
            }
        }
    }

    /// A simple error alert bound to an optional message.
    func errorAlert(_ message: Binding<String?>) -> some View {
        alert("Something went wrong", isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}
