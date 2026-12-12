import DadBodCore
import SwiftUI

@main
struct DadBodApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .task { await model.start() }
        }
    }
}

/// Places a screen can open, shared by every tab's navigation stack.
enum Route: Hashable {
    case session(String)
    case workout(String)
    case exercise(userId: String, exerciseId: String, name: String)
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
            // Solid tab bar: long workouts scroll under it, and see-through text clashed.
            TabView {
                TodayView()
                    .tabItem { Label("Today", systemImage: "figure.strengthtraining.traditional") }
                    .toolbarBackground(.visible, for: .tabBar)
                LibraryView()
                    .tabItem { Label("Workouts", systemImage: "list.bullet.rectangle") }
                    .toolbarBackground(.visible, for: .tabBar)
                ProgressTab()
                    .tabItem { Label("Progress", systemImage: "chart.line.uptrend.xyaxis") }
                    .toolbarBackground(.visible, for: .tabBar)
                PeopleView()
                    .tabItem { Label("People", systemImage: "person.2.fill") }
                    .toolbarBackground(.visible, for: .tabBar)
            }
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
