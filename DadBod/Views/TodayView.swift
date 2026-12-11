import DadBodCore
import SwiftUI

/// Home: write a workout, carry on with one in progress, and recent workouts.
struct TodayView: View {
    @Environment(AppModel.self) private var model
    @State private var path = NavigationPath()
    @State private var sessions: [SessionSummary] = []
    @State private var personId: String?
    @State private var writing = false
    @State private var loading = false
    @State private var error: String?

    private var me: Me? { model.me }
    private var person: String { personId ?? me?.user.id ?? "" }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    Button {
                        writing = true
                    } label: {
                        Label("Write a workout", systemImage: "square.and.pencil")
                            .font(.title3.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 52)
                    }
                    .buttonStyle(.borderedProminent)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("Write a workout")
                }

                if let me, me.isTrainer {
                    Section {
                        Picker("Showing", selection: Binding(get: { person }, set: { personId = $0 })) {
                            ForEach(me.people) { p in Text(p.id == me.user.id ? "Me" : p.displayName).tag(p.id) }
                        }
                    }
                }

                let open = sessions.filter { $0.finishedAt == nil }
                if !open.isEmpty {
                    Section("In progress") {
                        ForEach(open) { s in row(s) }
                    }
                }
                Section("Recent") {
                    let done = sessions.filter { $0.finishedAt != nil }
                    if done.isEmpty && !loading {
                        Text("Finished workouts show up here.").foregroundStyle(.secondary)
                    }
                    ForEach(done) { s in row(s) }
                }
            }
            .navigationTitle(greeting)
            .refreshable { await load() }
            .task(id: "\(person)|\(model.changes)") { await load() }
            .dadbodDestinations()
            .sheet(isPresented: $writing) {
                WriteWorkoutView { sessionId in
                    writing = false
                    if let sessionId { path.append(Route.session(sessionId)) }
                }
            }
            .errorAlert($error)
        }
    }

    private var greeting: String {
        guard let name = me?.user.name, !name.isEmpty else { return "DadBod" }
        return "Hi, \(name.split(separator: " ").first.map(String.init) ?? name)"
    }

    private func row(_ s: SessionSummary) -> some View {
        NavigationLink(value: Route.session(s.id)) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(s.title).font(.headline)
                    Spacer()
                    Text(Day.friendly(s.date)).font(.subheadline).foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Text("\(s.exercises) exercises · \(s.sets) sets")
                    if let people = s.people, people.contains(",") { Text("· \(people)") }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func load() async {
        guard !person.isEmpty else { return }
        loading = true
        defer { loading = false }
        do { sessions = try await model.backend.sessions(userId: person) }
        catch { self.error = model.handle(error) }
    }
}
