import DadBodCore
import SwiftUI

/// Workouts you wrote, and ones your trainer or clients shared with you, to do again.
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
                    Text("Every workout you write shows up here, ready to do again, and so do ones your trainer shares with you.")
                        .foregroundStyle(.secondary)
                }
                ForEach(workouts) { w in
                    NavigationLink(value: Route.workout(w.id)) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(w.title).font(.headline)
                            HStack(spacing: 6) {
                                Text("\(w.exercises) exercises")
                                if w.author.id != model.me?.user.id { Text("· by \(w.author.displayName)") }
                                if let shared = sharedLabel(w) { Text("· \(shared)") }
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
                    if let sessionId { model.openWorkout(sessionId) }
                }
            }
            .errorAlert($error)
        }
    }

    private func load() async {
        do { workouts = try await model.backend.workouts(); loaded = true }
        catch { self.error = model.handle(error) }
    }

    /// On my own workouts: who else has it ("shared with Ryan", "shared with 3").
    private func sharedLabel(_ w: WorkoutSummary) -> String? {
        guard let ids = w.sharedWith, !ids.isEmpty, let me = model.me, w.author.id == me.user.id else { return nil }
        let names = ids.compactMap { (id: String) in me.linked.first { $0.id == id }?.displayName }
        return names.count == ids.count && ids.count <= 2 ? "shared with " + names.joined(separator: " and ") : "shared with \(ids.count)"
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
    /// Who else sees it, for a workout I wrote.
    @State private var shared: Set<String> = []

    var body: some View {
        Form {
            if let w = workout {
                Section {
                    Text(w.author.id == model.me?.user.id ? "Written by you" : "Shared with you by \(w.author.displayName)")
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
                if let me = model.me, w.author.id == me.user.id, !me.linked.isEmpty {
                    shareSection(me)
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
                } footer: {
                    if w.author.id != model.me?.user.id {
                        Text("Takes it out of your Workouts. \(w.author.displayName) still has it.")
                    } else if !shared.isEmpty {
                        Text("Removes it for the people you shared it with too.")
                    }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(workout?.title ?? "")
        .navigationDestination(item: $startedId) { SessionView(sessionId: $0) }
        .task {
            do {
                let w = try await model.backend.workout(id: workoutId)
                workout = w
                shared = Set(w.sharedWith ?? [])
            } catch { self.error = model.handle(error) }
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

    /// Tick who else sees it: they find it in their Workouts and can do it on their own.
    private func shareSection(_ me: Me) -> some View {
        Section {
            ForEach(me.linked) { (p: Person) in
                Button { Task { await toggleShare(p.id) } } label: {
                    HStack {
                        Text(p.displayName)
                        Spacer()
                        if shared.contains(p.id) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
                .tint(.primary)
                .accessibilityIdentifier("Share with \(p.displayName)")
            }
        } header: {
            Text("Shared with")
        } footer: {
            Text(shared.isEmpty
                 ? "Only you see this workout. Tick who should have it in their Workouts."
                 : "They have it in their Workouts and can do it on their own. People you do it with get it too.")
        }
    }

    private func toggleShare(_ id: String) async {
        let before = shared
        if shared.contains(id) { shared.remove(id) } else { shared.insert(id) }
        do {
            let w = try await model.backend.shareWorkout(id: workoutId, with: Array(shared))
            workout = w
            shared = Set(w.sharedWith ?? [])
            model.changes += 1
        } catch {
            shared = before
            self.error = model.handle(error)
        }
    }

    private func unsave() async {
        do {
            _ = try await model.backend.setSaved(workoutId: workoutId, saved: false)
            model.changes += 1
            dismiss()
        } catch { self.error = model.handle(error) }
    }
}
