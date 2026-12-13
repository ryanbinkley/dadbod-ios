import DadBodCore
import SwiftUI

/// After Finish workout: what was actually done, ready to check over before it's logged.
/// Exercises nobody did are left off (and dropped when it's logged). Anything can still be
/// fixed, added or deleted; Log it saves it and goes back to Home.
struct WorkoutSummaryView: View {
    @Binding var session: Session
    var onSets: (_ userId: String, _ position: Int, _ sets: [SetEntry]) -> Void
    var onDelete: (_ position: Int) async -> Void
    var onAdd: (_ item: InterpretedItem) async -> Void
    var onLog: () async -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Int?
    @State private var adding = false
    @State private var logging = false
    @State private var confirmDelete: SessionItem?

    /// In the order they were done: warm-up first.
    private var ordered: [SessionItem] { session.items.filter(\.isWarmup) + session.items.filter { !$0.isWarmup } }
    private var performed: [SessionItem] { ordered.filter(Self.wasDone) }
    private var skipped: [SessionItem] { ordered.filter { !Self.wasDone($0) } }

    /// Someone ticked at least one set (or ticked off the warm-up).
    static func wasDone(_ item: SessionItem) -> Bool {
        item.people.contains { $0.sets.contains(where: \.done) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(session.title).font(.poster(28)).foregroundStyle(Theme.gold)
                        Text(Day.friendly(session.date) + (session.people.count > 1 ? " · " + session.people.map(\.displayName).joined(separator: ", ") : ""))
                            .font(.subheadline).foregroundStyle(.secondary)
                        HStack(spacing: 18) {
                            stat("\(performed.count)", "exercises")
                            stat("\(doneSets)", "sets")
                            if bests > 0 { stat("\(bests)", bests == 1 ? "new best" : "new bests", trophy: true) }
                        }
                        .padding(.top, 6)
                    }
                    .padding(.vertical, 4)
                }
                .listRowBackground(Color.clear)

                Section {
                    if performed.isEmpty {
                        Text("Nothing ticked yet. Tick the sets you did, or add an exercise.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(performed, id: \.position) { item in
                        Button { editing = item.position } label: { row(item) }
                            .tint(.primary)
                            .swipeActions {
                                Button(role: .destructive) { confirmDelete = item } label: { Label("Delete", systemImage: "trash") }
                            }
                    }
                    Button { adding = true } label: { Label("Add an exercise", systemImage: "plus.circle") }
                        .accessibilityIdentifier("Summary add exercise")
                } header: {
                    ScoreboardHeader(title: "Results")
                } footer: {
                    if !skipped.isEmpty {
                        Text("Not done, left off: \(skipped.map(\.exercise.name).joined(separator: ", ")). Tap Back to workout to log them.")
                    } else {
                        Text("Tap an exercise to fix its sets. Swipe left to delete it.")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    Task {
                        logging = true
                        await onLog()
                        logging = false
                    }
                } label: {
                    Label(logging ? "Logging…" : "Log it", systemImage: "checkmark.seal.fill")
                }
                .buttonStyle(GoldButtonStyle(height: 58))
                .disabled(logging || performed.isEmpty)
                .accessibilityIdentifier("Log it")
                .padding(.horizontal).padding(.vertical, 8)
                .background(.bar)
            }
            .navigationTitle("Workout summary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Label("Back to workout", systemImage: "chevron.left") }
                        .labelStyle(.titleAndIcon)
                }
            }
            .navigationDestination(item: $editing) { position in
                SummaryItemEditor(session: $session, position: position, onSets: onSets)
            }
            .sheet(isPresented: $adding) {
                AddExerciseSheet { item in
                    adding = false
                    guard let item else { return }
                    Task {
                        let before = Set(session.items.map(\.position))
                        await onAdd(item)
                        // Open the new one straight away to fill in its sets.
                        editing = session.items.map(\.position).first { !before.contains($0) }
                    }
                }
            }
            .confirmationDialog("Delete \(confirmDelete?.exercise.name ?? "this exercise") and its sets?",
                                isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                                titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let item = confirmDelete { Task { await onDelete(item.position) } }
                }
            }
        }
        .interactiveDismissDisabled(logging)
    }

    private var doneSets: Int {
        performed.reduce(0) { n, item in
            n + (item.logKind == .checkoff ? 0 : item.people.reduce(0) { $0 + $1.sets.filter(\.done).count })
        }
    }

    private var bests: Int {
        performed.reduce(0) { n, item in
            n + item.people.filter { Strength.isNewBest(kind: item.logKind, sets: $0.sets, before: $0) }.count
        }
    }

    private func stat(_ value: String, _ label: String, trophy: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if trophy { Image(systemName: "trophy.fill").foregroundStyle(.yellow) }
                Text(value).font(.poster(26)).monospacedDigit()
            }
            Text(label).font(.caption).textCase(.uppercase).foregroundStyle(.secondary)
        }
    }

    private func row(_ item: SessionItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: item.logKind.systemImage).foregroundStyle(Theme.gold).frame(width: 22)
                Text(item.exercise.name).font(.headline)
                if item.isWarmup {
                    Text("WARM-UP").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                }
                Spacer()
                if item.people.contains(where: { Strength.isNewBest(kind: item.logKind, sets: $0.sets, before: $0) }) {
                    Image(systemName: "trophy.fill").foregroundStyle(.yellow)
                }
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
            }
            ForEach(session.people) { p in
                let done = item.sets(for: p.id).sets.filter(\.done)
                if !done.isEmpty {
                    Text((session.people.count > 1 ? "\(p.displayName): " : "") + Strength.describe(done, kind: item.logKind))
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        .padding(.leading, 30)
                }
            }
        }
        .contentShape(Rectangle())
    }
}

/// Fix one exercise's sets from the summary, for each person in the workout.
private struct SummaryItemEditor: View {
    @Binding var session: Session
    let position: Int
    var onSets: (_ userId: String, _ position: Int, _ sets: [SetEntry]) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let item = session.items.first(where: { $0.position == position }) {
                    ForEach(session.people) { p in
                        if session.people.count > 1 { ScoreboardHeader(title: p.displayName) }
                        ExerciseCard(item: item, personSets: item.sets(for: p.id), finished: false,
                                     onChange: { sets in onSets(p.id, position, sets) },
                                     onComplete: { if session.people.count == 1 { dismiss() } })
                    }
                }
            }
            .padding()
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(session.items.first { $0.position == position }?.exercise.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { hideKeyboard() }
            }
        }
    }
}
