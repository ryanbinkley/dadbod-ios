import DadBodCore
import SwiftUI

/// Write (or paste) a workout, let the server read it, fix anything, then start it or save it.
struct WriteWorkoutView: View {
    /// Called with the new session's ID when a workout starts, or nil when cancelled or only saved.
    var done: (String?) -> Void

    @Environment(AppModel.self) private var model
    @State private var warmup = ""
    @State private var text = ""
    @State private var items: [InterpretedItem] = []
    @State private var reading = false
    @State private var step = Step.write
    @State private var error: String?
    @State private var askingAI = false
    /// Whether workouts may be sent to Claude to read: "" not asked yet, "on" or "off" (People › Settings).
    @AppStorage(AIReading.key) private var aiReading = ""
    @FocusState private var focus: Box?

    enum Box { case warmup, work }

    enum Step { case write, review }

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .write: writeStep
                case .review: ReviewWorkoutView(text: fullText, items: $items, done: done)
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
        .interactiveDismissDisabled(!text.isEmpty || !warmup.isEmpty)
    }

    private var writeStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("One exercise per line, however you'd normally write it. Sets and reps are optional.")
                    .font(.subheadline).foregroundStyle(.secondary)

                box(.warmup, text: $warmup, placeholder: "Banded walks\n90/90\nBear pose tabata", minHeight: 110,
                    id: "Warm-up text")
                box(.work, text: $text, placeholder: "Smith squat 3x10\nRDL\nLunges\ncopenhagens 30s\nHam curl", minHeight: 220,
                    id: "Workout text")
            }
            .padding()
        }
        .scrollDismissesKeyboard(.interactively)
        // Pinned, so it stays reachable above the keyboard.
        .safeAreaInset(edge: .bottom) {
            Button {
                if aiReading.isEmpty { askingAI = true } else { Task { await read() } }
            } label: {
                HStack {
                    if reading { ProgressView().tint(.black) }
                    Text(reading ? "Reading…" : "Read it")
                }
            }
            .buttonStyle(GoldButtonStyle())
            .accessibilityIdentifier("Read it")
            .disabled(reading || (isBlank(text) && isBlank(warmup)))
            .padding(.horizontal).padding(.vertical, 8)
            .background(.bar)
        }
        .navigationTitle("New workout")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if focus == nil { focus = .work } }
        .alert(AIReading.question, isPresented: $askingAI) {
            Button("Allow") { aiReading = "on"; Task { await read() } }
            Button("Don't allow") { aiReading = "off"; Task { await read() } }
        } message: {
            Text(AIReading.explanation)
        }
    }

    private func box(_ which: Box, text: Binding<String>, placeholder: String, minHeight: CGFloat, id: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ScoreboardHeader(title: which == .warmup ? "Warm-up" : "Workout")
                if which == .warmup { Text("optional").font(.caption).foregroundStyle(.secondary) }
            }
            ZStack(alignment: .topLeading) {
                if text.wrappedValue.isEmpty {
                    Text(placeholder)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 8).padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                TextEditor(text: text)
                    .focused($focus, equals: which)
                    .scrollContentBackground(.hidden)
                    .autocorrectionDisabled()
                    .frame(minHeight: minHeight)
                    .accessibilityIdentifier(id)
            }
            .padding(8)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(focus == which ? Theme.gold.opacity(0.6) : .clear, lineWidth: 1))
        }
    }

    private func isBlank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// What's kept as the workout's text: both parts, labelled.
    private var fullText: String {
        isBlank(warmup) ? text : "Warm-up:\n\(warmup.trimmingCharacters(in: .whitespacesAndNewlines))\n\nWorkout:\n\(text.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    private func readBox(_ s: String) async throws -> [InterpretedItem] {
        isBlank(s) ? [] : try await model.backend.interpret(text: s, useAI: aiReading != "off")
    }

    private func read() async {
        reading = true
        defer { reading = false }
        do {
            // Both boxes are read at the same time.
            async let warm = readBox(warmup)
            async let work = readBox(text)
            let warmItems = try await warm.map { item in var item = item; item.section = .warmup; return item }
            let workItems = try await work.map { item in var item = item; item.section = .work; return item }
            items = warmItems + workItems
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
    /// Named for the day it's written; change it to anything.
    @State private var title = ReviewWorkoutView.dateTitle(Date())
    @State private var date = Date()
    @State private var people: Set<String> = []
    @State private var editing: InterpretedItem?
    @State private var working = false
    @State private var error: String?

    var body: some View {
        Form {
            ForEach(WorkoutSection.allCases, id: \.self) { part in
                let these = items.filter { ($0.section ?? .work) == part }
                if !these.isEmpty || part == .work {
                    Section {
                        ForEach(these) { item in
                            Button { editing = item } label: { ItemRow(item: item) }
                                .tint(.primary)
                                .swipeActions(edge: .leading) {
                                    let other: WorkoutSection = part == .warmup ? .work : .warmup
                                    Button { move(item, to: other) } label: {
                                        Label("Move to \(other.label)", systemImage: other == .warmup ? "arrow.up" : "arrow.down")
                                    }
                                    .tint(Theme.goldDeep)
                                }
                        }
                        .onDelete { offsets in
                            let ids = Set(offsets.map { these[$0].id })
                            items.removeAll { ids.contains($0.id) }
                        }
                        .onMove { from, to in reorder(part, from: from, to: to) }
                    } header: {
                        ScoreboardHeader(title: "\(part.label) · \(these.count)")
                    } footer: {
                        if part == .work {
                            Text("Tap one to fix the name, how it's logged or which part it's in; swipe right to move it to the other part. New exercises are added to the list when the workout is saved.")
                        }
                    }
                }
            }

            Section {
                TextField("Name (e.g. Leg day A)", text: $title)
                    .accessibilityIdentifier("Workout name")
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
                Button("Just save it for later") { Task { await save(start: false) } }
                    .frame(maxWidth: .infinity)
                    .disabled(working || items.isEmpty)
            } footer: {
                Text("Every workout is kept in Workouts, ready to do again.")
            }
        }
        // Pinned below the list so it's always one tap away, however long the workout is.
        .safeAreaInset(edge: .bottom) {
            Button {
                Task { await save(start: true) }
            } label: {
                Text(working ? "Starting…" : "Start workout")
            }
            .buttonStyle(GoldButtonStyle())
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
        // Logging an earlier day: a name that's still the default follows the date.
        .onChange(of: date) { old, new in
            if title == Self.dateTitle(old) { title = Self.dateTitle(new) }
        }
        .errorAlert($error)
    }

    /// "Sunday, Dec 13"
    static func dateTitle(_ d: Date) -> String {
        d.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    private func move(_ item: InterpretedItem, to part: WorkoutSection) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[i].section = part
    }

    /// Reorders within one part; the other part keeps its own order.
    private func reorder(_ part: WorkoutSection, from: IndexSet, to: Int) {
        var these = items.filter { ($0.section ?? .work) == part }
        these.move(fromOffsets: from, toOffset: to)
        let others = items.filter { ($0.section ?? .work) != part }
        items = part == .warmup ? these + others : others + these
    }

    private func save(start: Bool) async {
        working = true
        defer { working = false }
        do {
            let workout = try await model.backend.saveWorkout(title: title, text: text, saved: true, items: items)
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
                Section("Part of the workout") {
                    Picker("Part", selection: Binding(get: { item.section ?? .work }, set: { item.section = $0 })) {
                        ForEach(WorkoutSection.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section("How it's logged") {
                    Picker("Kind", selection: $item.kind) {
                        ForEach(ExerciseKind.allCases, id: \.self) { k in Label(k.label, systemImage: k.systemImage).tag(k) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    if !item.isNew {
                        Text("Changes how this line is logged in this workout. The exercise's usual kind is changed in the Exercise list.")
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

/// Asking once before a written workout is sent to Claude to read (Apple asks apps to get permission
/// before sharing what people type with an outside AI). The answer can be changed in People.
enum AIReading {
    static let key = "aiReading"
    static let question = "Read workouts with AI?"
    static let explanation = "DadBod uses Claude, an AI from Anthropic, to read the workouts you write. Only the lines you type are sent to Anthropic, not your name or account. Without it, DadBod reads them with simple rules, which get more wrong. You can change this in People."
}
