import DadBodCore
import SwiftUI

/// What to add to a workout from the "Add an exercise" box.
struct ExercisePick: Equatable {
    /// An exercise already in the list, or nil for a new one called `name`.
    var exerciseId: String?
    var name: String
    /// What was typed, when it was matched by hand to a differently named exercise: remembered as
    /// its nickname, so it's recognized straight away next time.
    var typed: String?
    /// nil for a new exercise: the server guesses from the name (change it on the card's ⋯ menu).
    var kind: ExerciseKind?
}

/// "Add an exercise" as a box to type straight into. Matching exercises show while typing; Return
/// (or Add) adds what's typed. A name already in the list is used as is. One that's close to others
/// asks first whether it's one of them or a new exercise ("glute thrusters": Hip Thrust? Glute
/// Bridge? Or new?), so the same exercise doesn't end up in the list twice.
struct AddExerciseField: View {
    var autoFocus = false
    /// Adds it; true if that worked (the box is cleared).
    var add: (ExercisePick) async -> Bool
    /// Told when the box gets or loses the keyboard (a workout scrolls it up above the keyboard).
    var onFocus: (Bool) -> Void = { _ in }

    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var list: [ExerciseListing] = []
    @State private var question: Question?
    @State private var adding = false
    @FocusState private var focused: Bool

    struct Question: Identifiable {
        let id = UUID()
        let typed: String
        let options: [ExerciseListing]
    }

    private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            field
            if focused && !typed.isEmpty {
                suggestions
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(focused ? Theme.gold.opacity(0.7) : Color.white.opacity(0.1), lineWidth: 1))
        .onChange(of: focused) { (_: Bool, isFocused: Bool) in onFocus(isFocused) }
        .task { await loadList() }
        .task {
            guard autoFocus else { return }
            try? await Task.sleep(nanoseconds: 500_000_000)
            focused = true
        }
        .confirmationDialog(Text(question.map { "Is “\($0.typed)” one of these?" } ?? ""),
                            isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }),
                            titleVisibility: .visible, presenting: question) { q in
            dialogButtons(q)
        } message: { _ in
            Text("Pick the same one so its history stays together, or add a new exercise.")
        }
    }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus.circle.fill")
                .font(.title3)
                .foregroundStyle(Theme.gold)
            TextField("Add an exercise", text: $text)
                .focused($focused)
                .submitLabel(.done)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit { submit() }
                .accessibilityIdentifier("Add exercise field")
            if adding {
                ProgressView()
            } else if !typed.isEmpty {
                Button { submit() } label: {
                    Text("Add")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(Theme.gold, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("Add exercise")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }

    @ViewBuilder
    private var suggestions: some View {
        let options = ExerciseMatcher.suggestions(for: typed, in: list, limit: 4)
        if !options.isEmpty {
            Divider().overlay(Color.white.opacity(0.1))
            ForEach(options) { (ex: ExerciseListing) in
                suggestionRow(ex)
            }
        }
    }

    private func suggestionRow(_ ex: ExerciseListing) -> some View {
        Button {
            Task { await pick(ExercisePick(exerciseId: ex.id, name: ex.name, typed: nil, kind: ex.kind)) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: ex.kind.systemImage)
                    .foregroundStyle(Theme.gold)
                    .frame(width: 24)
                Text(ex.name).foregroundStyle(.primary)
                Spacer()
                Image(systemName: "plus").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("Suggestion \(ex.name)")
    }

    @ViewBuilder
    private func dialogButtons(_ q: Question) -> some View {
        ForEach(q.options) { (ex: ExerciseListing) in
            Button("Same as \(ex.name)") {
                Task { await pick(ExercisePick(exerciseId: ex.id, name: ex.name, typed: q.typed, kind: ex.kind)) }
            }
        }
        Button("No, add “\(q.typed)” as new") {
            Task { await pick(ExercisePick(exerciseId: nil, name: q.typed, typed: nil, kind: nil)) }
        }
        Button("Cancel", role: .cancel) {}
    }

    /// Return or Add: the same exercise if it's already in the list, a question if it's close to
    /// some, or a new one.
    private func submit() {
        let t = typed
        guard !t.isEmpty, !adding else { return }
        if let ex = ExerciseMatcher.exact(t, in: list) {
            Task { await pick(ExercisePick(exerciseId: ex.id, name: ex.name, typed: nil, kind: ex.kind)) }
            return
        }
        let close = ExerciseMatcher.close(to: t, in: list)
        if close.isEmpty {
            Task { await pick(ExercisePick(exerciseId: nil, name: t, typed: nil, kind: nil)) }
        } else {
            question = Question(typed: t, options: close)
        }
    }

    private func pick(_ p: ExercisePick) async {
        adding = true
        let ok = await add(p)
        adding = false
        guard ok else { return }
        text = ""
        if p.exerciseId == nil { await loadList() } // the new one is in the list now
    }

    private func loadList() async {
        if let l = try? await model.backend.exerciseList() { list = l }
    }
}
