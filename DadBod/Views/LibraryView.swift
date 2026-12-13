import DadBodCore
import SwiftUI

/// Saved workouts, Jo's and your own, to do again with anyone.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var path = NavigationPath()
    @State private var workouts: [WorkoutSummary] = []
    @State private var loaded = false
    @State private var writing = false
    @State private var error: String?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    NavigationLink(value: Route.exercises) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Exercise list").font(.headline)
                                Text("Search, sort by body part or movement, fix and merge").font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "books.vertical.fill").foregroundStyle(Theme.gold)
                        }
                    }
                    .accessibilityIdentifier("Exercise list")
                }
                if loaded && workouts.isEmpty {
                    Text("Every workout you write shows up here, ready to do again.")
                        .foregroundStyle(.secondary)
                }
                ForEach(workouts) { w in
                    NavigationLink(value: Route.workout(w.id)) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(w.title).font(.headline)
                            HStack(spacing: 6) {
                                Text("\(w.exercises) exercises")
                                if w.author.id != model.me?.user.id { Text("· by \(w.author.displayName)") }
                                if let d = w.lastDone { Text("· last done \(Day.friendly(d))") }
                            }
                            .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Workouts")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { writing = true } label: { Image(systemName: "square.and.pencil") }
                }
            }
            .refreshable { await load() }
            .task(id: model.changes) { await load() }
            .onChange(of: model.goHome) { path = NavigationPath() }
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

    private func load() async {
        do { workouts = try await model.backend.workouts(); loaded = true }
        catch { self.error = model.handle(error) }
    }
}

/// A saved workout: its exercises, and Start for anyone.
struct WorkoutDetailView: View {
    let workoutId: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var workout: Workout?
    @State private var people: Set<String> = []
    @State private var date = Date()
    @State private var startedId: String?
    @State private var working = false
    @State private var error: String?

    var body: some View {
        Form {
            if let w = workout {
                Section {
                    Text(w.author.id == model.me?.user.id ? "Written by you" : "Written by \(w.author.displayName)")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(WorkoutSection.allCases, id: \.self) { part in
                    let these = w.items.filter { ($0.section ?? .work) == part }
                    if !these.isEmpty {
                        Section {
                            ForEach(these, id: \.position) { item in
                                HStack(spacing: 12) {
                                    Image(systemName: item.logKind.systemImage).foregroundStyle(.tint).frame(width: 26)
                                    Text(item.exercise.name)
                                    Spacer()
                                    if let p = item.prescription { Text(p).foregroundStyle(.secondary) }
                                }
                            }
                        } header: {
                            ScoreboardHeader(title: "\(part.label) · \(these.count)")
                        }
                    }
                }
                if let me = model.me {
                    Section("Who") {
                        ForEach(me.people) { p in
                            Button {
                                if people.contains(p.id) { people.remove(p.id) } else { people.insert(p.id) }
                            } label: {
                                HStack {
                                    Text(p.id == me.user.id ? "Me" : p.displayName)
                                    Spacer()
                                    if people.contains(p.id) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                                }
                            }
                            .tint(.primary)
                        }
                        DatePicker("Date", selection: $date, in: ...Date().addingTimeInterval(86400), displayedComponents: .date)
                    }
                }
                Section {
                    Button {
                        Task { await start() }
                    } label: {
                        Text(working ? "Starting…" : "Start this workout")
                    }
                    .buttonStyle(GoldButtonStyle())
                    .accessibilityIdentifier("Start this workout")
                    .disabled(working || people.isEmpty)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
                Section {
                    Button("Remove from Workouts", role: .destructive) { Task { await unsave() } }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(workout?.title ?? "")
        .navigationDestination(item: $startedId) { SessionView(sessionId: $0) }
        .task {
            do { workout = try await model.backend.workout(id: workoutId) } catch { self.error = model.handle(error) }
            if people.isEmpty, let id = model.me?.user.id { people = [id] }
        }
        .errorAlert($error)
    }

    private func start() async {
        guard let me = model.me else { return }
        working = true
        defer { working = false }
        do {
            let s = try await model.backend.startSession(workoutId: workoutId, date: Day.string(date), people: me.people.map(\.id).filter { people.contains($0) })
            model.changes += 1
            startedId = s.id
        } catch { self.error = model.handle(error) }
    }

    private func unsave() async {
        do {
            _ = try await model.backend.setSaved(workoutId: workoutId, saved: false)
            model.changes += 1
            dismiss()
        } catch { self.error = model.handle(error) }
    }
}
