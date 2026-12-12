import DadBodCore
import SwiftUI

/// Write (or paste) a workout, let the server read it, fix anything, then start it or save it.
struct WriteWorkoutView: View {
    /// Called with the new session's ID when a workout starts, or nil when cancelled or only saved.
    var done: (String?) -> Void

    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var items: [InterpretedItem] = []
    @State private var reading = false
    @State private var step = Step.write
    @State private var error: String?
    @FocusState private var editorFocused: Bool

    enum Step { case write, review }

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .write: writeStep
                case .review: ReviewWorkoutView(text: text, items: $items, done: done)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if step == .write {
                        Button("Cancel") { done(nil) }
                    } else {
                        Button { step = .write } label: { Label("Edit text", systemImage: "chevron.left") }
                    }
                }
            }
            .errorAlert($error)
        }
        .interactiveDismissDisabled(!text.isEmpty)
    }

    private var writeStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("One exercise per line, however you'd normally write it. Sets and reps are optional.")
                .font(.subheadline).foregroundStyle(.secondary)
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Wall squat warmup\nSmith squat 3x10\nRDL\nLunges\ncopenhagens 30s\nHam curl")
                        .foregroundStyle(.tertiary)
                        .padding(.top, 8).padding(.leading, 5)
                }
                TextEditor(text: $text)
                    .focused($editorFocused)
                    .scrollContentBackground(.hidden)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("Workout text")
            }
            .padding(8)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))

            Button {
                Task { await read() }
            } label: {
                HStack {
                    if reading { ProgressView().tint(.black) }
                    Text(reading ? "Reading…" : "Read it")
                }
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.borderedProminent)
            .disabled(reading || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding()
        .navigationTitle("New workout")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { editorFocused = true }
    }

    private func read() async {
        reading = true
        defer { reading = false }
        do {
            items = try await model.backend.interpret(text: text)
            if items.isEmpty { error = "There weren't any exercises in that." } else { step = .review }
        } catch {
            self.error = model.handle(error)
        }
    }
}

/// The exercises as read: rename, change the kind, remove lines, then start or save.
struct ReviewWorkoutView: View {
    let text: String
    @Binding var items: [InterpretedItem]
    var done: (String?) -> Void

    @Environment(AppModel.self) private var model
    @State private var title = ""
    @State private var saveToLibrary = false
    @State private var date = Date()
    @State private var people: Set<String> = []
    @State private var editing: InterpretedItem?
    @State private var working = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                ForEach($items) { $item in
                    Button { editing = item } label: { ItemRow(item: item) }
                        .tint(.primary)
                }
                .onDelete { items.remove(atOffsets: $0) }
                .onMove { items.move(fromOffsets: $0, toOffset: $1) }
            } header: {
                Text("\(items.count) exercises")
            } footer: {
                Text("Tap one to fix the name or how it's logged. New exercises are added to the list when the workout is saved.")
            }

            Section {
                TextField("Name (e.g. Leg day A)", text: $title)
                Toggle("Save to Workouts to reuse", isOn: $saveToLibrary)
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

            if saveToLibrary {
                Section {
                    Button("Just save it for later") { Task { await save(start: false) } }
                        .frame(maxWidth: .infinity)
                        .disabled(working || items.isEmpty)
                }
            }
        }
        // Pinned below the list so it's always one tap away, however long the workout is.
        .safeAreaInset(edge: .bottom) {
            Button {
                Task { await save(start: true) }
            } label: {
                Text(working ? "Starting…" : "Start workout")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.borderedProminent)
            .disabled(working || items.isEmpty || people.isEmpty)
            .accessibilityIdentifier("Start workout")
            .padding(.horizontal).padding(.vertical, 8)
            .background(.bar)
        }
        .navigationTitle("Check it")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        .sheet(item: $editing) { item in
            ExerciseEditor(item: item) { updated in
                if let i = items.firstIndex(where: { $0.id == item.id }) { items[i] = updated }
                editing = nil
            }
        }
        .onAppear { if people.isEmpty, let id = model.me?.user.id { people = [id] } }
        .errorAlert($error)
    }

    private func save(start: Bool) async {
        working = true
        defer { working = false }
        do {
            let workout = try await model.backend.saveWorkout(title: title, text: text, saved: saveToLibrary, items: items)
            model.changes += 1
            guard start, let me = model.me else { done(nil); return }
            let order = me.people.map(\.id).filter { people.contains($0) }
            let session = try await model.backend.startSession(workoutId: workout.id, date: Day.string(date), people: order)
            done(session.id)
        } catch {
            self.error = model.handle(error)
        }
    }
}

private struct ItemRow: View {
    let item: InterpretedItem

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.kind.systemImage)
                .foregroundStyle(.tint)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name).font(.body.weight(.medium))
                    if item.isNew {
                        Text("NEW").font(.caption2.weight(.bold))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(.tint.opacity(0.25), in: Capsule())
                    }
                }
                HStack(spacing: 6) {
                    Text(item.kind.label)
                    if let p = item.prescription { Text("· \(p)") }
                    if item.line.caseInsensitiveCompare(item.name) != .orderedSame {
                        Text("· “\(item.line)”").lineLimit(1)
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

/// Change which exercise a line means (pick an existing one or name a new one) and how it's logged.
struct ExerciseEditor: View {
    @State var item: InterpretedItem
    var done: (InterpretedItem) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var all: [Exercise] = []
    @State private var search = ""

    var body: some View {
        NavigationStack {
            List {
                Section("How it's logged") {
                    Picker("Kind", selection: $item.kind) {
                        ForEach(ExerciseKind.allCases, id: \.self) { k in Label(k.label, systemImage: k.systemImage).tag(k) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .disabled(!item.isNew)
                    if !item.isNew {
                        Text("This is an existing exercise; its kind is shared by every workout. Choose “New exercise” below to log it differently.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("Which exercise") {
                    TextField("Search or type a new name", text: $search)
                        .autocorrectionDisabled()
                    let name = search.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty, !all.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                        Button {
                            item.exerciseId = nil
                            item.name = name
                        } label: { Label("New exercise “\(name)”", systemImage: "plus.circle") }
                    }
                    ForEach(matches) { ex in
                        Button {
                            item.exerciseId = ex.id
                            item.name = ex.name
                            item.kind = ex.kind
                        } label: {
                            HStack {
                                Label(ex.name, systemImage: ex.kind.systemImage)
                                Spacer()
                                if item.exerciseId == ex.id { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                        }
                        .tint(.primary)
                    }
                }
            }
            .navigationTitle(item.line)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { done(item) } }
            }
            .task {
                all = (try? await model.backend.exercises()) ?? []
                if search.isEmpty { search = item.isNew ? item.name : "" }
            }
        }
    }

    private var matches: [Exercise] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let words = q.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return all }
        return all.filter { ex in words.allSatisfy { ex.name.lowercased().contains($0) } }
    }
}
