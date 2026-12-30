import DadBodCore
import SwiftUI

/// After Finish workout: what was actually done, ready to check over before it's logged.
/// Exercises nobody did are left off (and dropped when it's logged). Anything can still be
/// fixed, added or deleted; Log it saves it and goes back to Home.
struct WorkoutSummaryView: View {
    @Binding var session: Session
    /// "person|position" of exercises whose sets were all removed.
    var cleared: Set<String> = []
    var onSets: (_ userId: String, _ position: Int, _ sets: [SetEntry]) -> Void
    var onDelete: (_ position: Int) async -> Void
    var onAdd: (_ pick: ExercisePick) async -> Bool
    var onLog: () async -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Int?
    @State private var logging = false
    @State private var confirmDelete: SessionItem?

    /// In the order they were done: warm-up first.
    private var performed: [SessionItem] { Self.performed(session) }
    private var skipped: [SessionItem] { Self.ordered(session).filter { !Self.wasDone($0) } }

    /// Warm-up first, then the working sets.
    static func ordered(_ session: Session) -> [SessionItem] {
        session.items.filter(\.isWarmup) + session.items.filter { !$0.isWarmup }
    }

    /// What was actually done, in order.
    static func performed(_ session: Session) -> [SessionItem] { ordered(session).filter(wasDone) }

    /// Someone logged at least one set (or ticked off the warm-up).
    static func wasDone(_ item: SessionItem) -> Bool {
        item.people.contains { $0.sets.contains(where: \.done) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    SummaryHeading(session: session)
                }
                .listRowBackground(Color.clear)

                Section {
                    if performed.isEmpty {
                        Text("Nothing logged yet. Go back to the workout to fill in your sets, or add an exercise.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(performed, id: \.position) { item in
                        Button { editing = item.position } label: { SummaryRow(item: item, session: session, chevron: true) }
                            .tint(.primary)
                            .swipeActions {
                                Button(role: .destructive) { confirmDelete = item } label: { Label("Delete", systemImage: "trash") }
                            }
                    }
                    AddExerciseField { (pick: ExercisePick) async -> Bool in await addThenEdit(pick) }
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .listRowBackground(Color.clear)
                } header: {
                    ScoreboardHeader(title: "Results")
                } footer: {
                    if !skipped.isEmpty {
                        Text("Nothing logged for \(skipped.map(\.exercise.name).joined(separator: ", ")), so Log it leaves them off. To log them after all, tap Back to workout.")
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
                SummaryItemEditor(session: $session, position: position, cleared: cleared, onSets: onSets)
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

    /// Adds an exercise, then opens it straight away to fill in its sets.
    private func addThenEdit(_ pick: ExercisePick) async -> Bool {
        let before = Set(session.items.map(\.position))
        guard await onAdd(pick) else { return false }
        editing = session.items.map(\.position).first { !before.contains($0) }
        return true
    }

}

/// Fix one exercise's sets from the summary, for each person in the workout.
private struct SummaryItemEditor: View {
    @Binding var session: Session
    let position: Int
    var cleared: Set<String> = []
    var onSets: (_ userId: String, _ position: Int, _ sets: [SetEntry]) -> Void

    @Environment(\.dismiss) private var dismiss
    /// The number box with the keyboard; each person's card is numbered by their place in the list.
    @FocusState private var field: SetField?

    private var item: SessionItem? { session.items.first { $0.position == position } }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let item {
                        ForEach(Array(session.people.enumerated()), id: \.element.id) { n, p in
                            if session.people.count > 1 { ScoreboardHeader(title: p.displayName) }
                            ExerciseCard(item: item, personSets: item.sets(for: p.id), finished: false,
                                         planned: !cleared.contains("\(p.id)|\(position)"),
                                         onChange: { sets in onSets(p.id, position, sets) },
                                         onComplete: { if session.people.count == 1 { dismiss() } },
                                         focus: $field, card: n)
                        }
                    }
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: field) { (_: SetField?, f: SetField?) in
                guard let f else { return }
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(f.row, anchor: .center) }
            }
        }
        .navigationTitle(item?.exercise.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Button { field = nil; hideKeyboard() } label: { Image(systemName: "keyboard.chevron.compact.down") }
                    .accessibilityLabel("Hide keyboard")
                Spacer()
                if let f = field, let next = next(after: f) {
                    Button("Next") { field = next }.fontWeight(.semibold)
                } else {
                    Button("Done") { field = nil; hideKeyboard() }
                }
            }
        }
    }

    /// The box after this one: reps after weight, then the next set.
    private func next(after f: SetField) -> SetField? {
        guard let item, session.people.indices.contains(f.card) else { return nil }
        let p = session.people[f.card]
        let count = ExerciseCard.shownSets(item: item, personSets: item.sets(for: p.id),
                                           planned: !cleared.contains("\(p.id)|\(position)")).count
        guard let n = Strength.nextBox(set: f.set, box: f.box, of: count, kind: item.logKind) else { return nil }
        return SetField(card: f.card, set: n.set, box: n.box)
    }
}

/// The top of a workout summary: name, date, who, and the totals.
struct SummaryHeading: View {
    let session: Session

    private var performed: [SessionItem] { WorkoutSummaryView.performed(session) }

    var body: some View {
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .listRowBackground(Color.clear)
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
}

/// One exercise in a summary, with what each person did.
struct SummaryRow: View {
    let item: SessionItem
    let session: Session
    var chevron = false

    var body: some View {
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
                if chevron {
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                }
            }
            ForEach(session.people) { (p: Person) in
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

/// Shown at the bottom of every tab while a workout is going and not on screen: tap to get back to it.
struct ResumeBar: View {
    let tab: AppTab
    @Environment(AppModel.self) private var model

    var body: some View {
        if let live = model.live, model.onScreen[tab] != live.id {
            Button { model.openWorkout(live.id) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "figure.strengthtraining.traditional").font(.title3)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Workout in progress").font(.poster(15, weight: .heavy)).textCase(.uppercase)
                        Text(live.title).font(.caption.weight(.semibold)).lineLimit(1).opacity(0.75)
                    }
                    Spacer(minLength: 8)
                    Text("Resume").font(.headline)
                    Image(systemName: "chevron.right").font(.subheadline.weight(.bold))
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Theme.goldGradient, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12).padding(.bottom, 6)
            .accessibilityIdentifier("Resume workout")
        }
    }
}
