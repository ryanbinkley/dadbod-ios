import DadBodCore
import SwiftUI

/// A workout. In progress: each exercise with last time, current max and the sets being logged;
/// every change is saved a moment after it's made. Finished: its summary.
struct SessionView: View {
    let sessionId: String

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTab) private var tab
    @State private var session: Session?
    @State private var personId: String?
    @State private var saving: [String: Task<Void, Never>] = [:]
    @State private var error: String?
    @State private var confirmDelete = false
    @State private var editingDate = false
    @State private var repeating = false
    @State private var summarizing = false
    /// The number box with the keyboard.
    @FocusState private var field: SetField?
    /// Where to scroll next: a set's row, or past an exercise to the one after it.
    @State private var jump: Jump?
    /// "person|position" of exercises whose sets were all removed: they don't fill in from last time again.
    @State private var cleared: Set<String> = []
    /// The "Add an exercise" box has the keyboard: room is made under it for its suggestions.
    @State private var addFocused = false
    /// What happened after "Save to Apple Health".
    @State private var healthMessage: String?

    private enum Jump: Equatable { case row(SetField), past(Int) }

    private var person: String { personId ?? session?.people.first?.id ?? "" }

    var body: some View {
        Group {
            if let session {
                screen(session)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(session.map { $0.isFinished ? "Workout summary" : "Workout in progress" } ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.onScreen[tab] = sessionId }
        .onDisappear { if model.onScreen[tab] == sessionId { model.onScreen[tab] = nil } }
        .task { await load() }
        .errorAlert($error)
        .sheet(isPresented: $summarizing) { summary }
    }

    @ViewBuilder
    private var summary: some View {
        if let binding = Binding($session) {
            WorkoutSummaryView(session: binding,
                               cleared: cleared,
                               onSets: { (userId: String, position: Int, sets: [SetEntry]) in update(userId: userId, position: position, sets: sets) },
                               onDelete: { (position: Int) in await deleteItem(position) },
                               onAdd: { (pick: ExercisePick) in await addFromSummary(pick) },
                               onLog: { await logIt() })
                .errorAlert($error)
        }
    }

    @ViewBuilder
    private func content(_ s: Session) -> some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(spacing: 14) {
                header(s)
                ForEach(ordered(s), id: \.position) { (item: SessionItem) in
                    row(item, in: s, proxy: proxy)
                }
                if !s.isFinished {
                    addField(s, proxy: proxy)
                }
                footer(s)
                    .id(Self.footerId)
                if addFocused {
                    // Room to scroll the box up to the top, so it and its suggestions sit above the keyboard.
                    Color.clear.frame(height: 360)
                }
            }
            .padding()
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: jump) { (_: Jump?, to: Jump?) in
            guard let to else { return }
            jump = nil
            switch to {
            case .row(let f):
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(f.row, anchor: .center) }
            case .past(let position):
                scrollToNext(after: position, in: s, proxy: proxy)
            }
        }
        }
    }

    /// In progress: the exercises to log. Finished: the summary.
    @ViewBuilder
    private func screen(_ s: Session) -> some View {
        Group {
            if s.isFinished { past(s) } else { content(s) }
        }
        .toolbar { toolbar(s) }
        .sheet(isPresented: $editingDate) {
            DateSheet(date: Day.date(s.date) ?? Date()) { date in
                editingDate = false
                if let date { Task { await changeDate(date) } }
            }
            .presentationDetents([.medium])
        }
        .confirmationDialog("Delete this workout and everyone's sets in it?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await delete() } }
        }
        .alert(healthMessage ?? "", isPresented: Binding(get: { healthMessage != nil }, set: { if !$0 { healthMessage = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    /// A finished workout: what was done, and a way to do it again.
    private func past(_ s: Session) -> some View {
        List {
            Section {
                SummaryHeading(session: s)
            }
            .listRowBackground(Color.clear)
            Section {
                let done = WorkoutSummaryView.performed(s)
                if done.isEmpty {
                    Text("Nothing was logged in this one.").foregroundStyle(.secondary)
                }
                ForEach(done, id: \.position) { (item: SessionItem) in
                    SummaryRow(item: item, session: s)
                }
            } header: {
                ScoreboardHeader(title: "Results")
            } footer: {
                Text("To change it, use ⋯ > Edit this workout.")
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button { Task { await repeatWorkout() } } label: {
                Label(repeating ? "Starting…" : "Repeat this workout", systemImage: "arrow.clockwise")
            }
            .buttonStyle(GoldButtonStyle())
            .disabled(repeating)
            .accessibilityIdentifier("Repeat this workout")
            .padding(.horizontal).padding(.vertical, 8)
            .background(.bar)
        }
    }

    @ToolbarContentBuilder
    private func toolbar(_ s: Session) -> some ToolbarContent {
        ToolbarItemGroup(placement: .keyboard) {
            Button { field = nil; hideKeyboard() } label: { Image(systemName: "keyboard.chevron.compact.down") }
                .accessibilityLabel("Hide keyboard")
            Spacer()
            if let f = field {
                // Next box (reps after weight, then the next set); after the last one, on to the next exercise.
                Button(nextField(after: f, in: s) == nil ? "Done" : "Next") { advance(from: f, in: s) }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("Next box")
            } else {
                Button("Done") { hideKeyboard() }
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button { Task { await repeatWorkout() } } label: { Label("Repeat this workout", systemImage: "arrow.clockwise") }
                Button { editingDate = true } label: { Label("Change date", systemImage: "calendar") }
                if s.isFinished {
                    Button { Task { await reopen() } } label: { Label("Edit this workout", systemImage: "pencil") }
                    if AppleHealth.shared.isAvailable, AppleHealth.shared.isMine(s, me: model.me?.user.id),
                       !AppleHealth.shared.wasSent(s.id) {
                        Button { Task { await saveToHealth(s) } } label: { Label("Save to Apple Health", systemImage: "heart") }
                    }
                }
                Button(role: .destructive) { confirmDelete = true } label: { Label("Delete workout", systemImage: "trash") }
            } label: { Image(systemName: "ellipsis.circle") }
        }
    }

    /// Warm-up first, then the working sets.
    private func ordered(_ s: Session) -> [SessionItem] {
        s.items.filter(\.isWarmup) + s.items.filter { !$0.isWarmup }
    }

    /// A heading above the first warm-up line, and above the first working line when there's a warm-up.
    private func startsSection(_ item: SessionItem, in s: Session) -> Bool {
        if item.isWarmup { return item.position == firstOf(s, warmup: true) }
        return item.position == firstOf(s, warmup: false) && s.items.contains(where: \.isWarmup)
    }

    @ViewBuilder
    private func row(_ item: SessionItem, in s: Session, proxy: ScrollViewProxy) -> some View {
        if startsSection(item, in: s) {
            ScoreboardHeader(title: item.isWarmup ? "Warm-up" : "Workout")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
        }
        card(item, in: s, proxy: proxy)
    }

    private func card(_ item: SessionItem, in s: Session, proxy: ScrollViewProxy) -> some View {
        let position = item.position
        return ExerciseCard(
            item: item,
            personSets: item.sets(for: person),
            finished: s.isFinished,
            planned: !cleared.contains(Self.key(person, position)),
            onChange: { (sets: [SetEntry]) in update(position: position, sets: sets) },
            onKind: { (kind: ExerciseKind) in Task { await setKind(position: position, kind: kind) } },
            onComplete: { scrollToNext(after: position, in: s, proxy: proxy) },
            onDelete: { Task { await deleteItem(position) } },
            focus: $field,
            card: position,
            ticks: true
        )
        .id(position)
    }

    /// The sets an exercise shows for whoever's being logged.
    private func shownSets(_ item: SessionItem, for userId: String, ticked: Bool = false) -> [SetEntry] {
        ExerciseCard.shownSets(item: item, personSets: item.sets(for: userId),
                               planned: !cleared.contains(Self.key(userId, item.position)), ticked: ticked)
    }

    private func nextField(after f: SetField, in s: Session) -> SetField? {
        guard let item = s.items.first(where: { $0.position == f.card }) else { return nil }
        let count = shownSets(item, for: person).count
        guard let next = Strength.nextBox(set: f.set, box: f.box, of: count, kind: item.logKind) else { return nil }
        return SetField(card: f.card, set: next.set, box: next.box)
    }

    /// The keyboard's Next: on to the next box, scrolled into view; after an exercise's last box,
    /// put the keyboard away and bring up the next exercise.
    private func advance(from f: SetField, in s: Session) {
        let next = nextField(after: f, in: s)
        // Leaving a set's last box ticks it off: its numbers were used, typed in or as filled in.
        if next?.set != f.set { tick(f) }
        if let next {
            field = next
            jump = .row(next)
        } else {
            field = nil
            hideKeyboard()
            jump = .past(f.card)
        }
    }

    /// Tick off a set that has its numbers in it.
    private func tick(_ f: SetField) {
        guard let s = session, let item = s.items.first(where: { $0.position == f.card }) else { return }
        var sets = shownSets(item, for: person, ticked: true)
        guard sets.indices.contains(f.set), sets[f.set].hasNumber, !sets[f.set].done else { return }
        sets[f.set].done = true
        update(position: f.card, sets: sets)
    }

    private func header(_ s: Session) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(s.title).font(.poster(26)).foregroundStyle(Theme.gold)
                Text(Day.friendly(s.date)).font(.subheadline).foregroundStyle(.secondary)
            }
            if s.people.count > 1 {
                Picker("Who's logging", selection: Binding(get: { person }, set: { personId = $0 })) {
                    ForEach(s.people) { p in Text(p.id == model.me?.user.id ? "Me" : p.displayName).tag(p.id) }
                }
                .pickerStyle(.segmented)
            } else if let p = s.people.first, p.id != model.me?.user.id {
                Text("Logging for \(p.displayName)").font(.headline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func footer(_ s: Session) -> some View {
        Button {
            Task { await finish() }
        } label: {
            Text("Finish workout")
        }
        .buttonStyle(GoldButtonStyle())
        .padding(.top, 8)
        .accessibilityIdentifier("Finish workout")
    }

    // MARK: - Saving

    private func update(position: Int, sets: [SetEntry]) {
        update(userId: person, position: position, sets: sets)
    }

    private func update(userId: String, position: Int, sets: [SetEntry]) {
        guard var s = session, let i = s.items.firstIndex(where: { $0.position == position }) else { return }
        if let j = s.items[i].people.firstIndex(where: { $0.userId == userId }) {
            s.items[i].people[j].sets = sets
        } else {
            s.items[i].people.append(PersonSets(userId: userId, sets: sets))
        }
        session = s
        let key = Self.key(userId, position)
        // Removing every set means it wasn't done today: don't fill it back in from last time.
        if sets.isEmpty { cleared.insert(key) } else { cleared.remove(key) }
        // Typing again restarts the wait, but a save already on its way is never cancelled
        // (that used to show up as "Couldn't reach DadBod's server"). Saves for the same
        // exercise go one after another, so the newest numbers always land last.
        let previous = saving[key]
        previous?.cancel()
        let backend = model.backend
        saving[key] = Task {
            await previous?.value
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            let send = Task { try await backend.putSets(sessionId: sessionId, userId: userId, position: position, sets: sets) }
            do {
                try await send.value
            } catch {
                self.error = model.handle(error)
            }
        }
    }

    private func flush() async {
        for task in saving.values { await task.value }
    }

    private func load() async {
        do {
            session = try await model.backend.session(id: sessionId)
            noteLive()
        } catch { self.error = model.handle(error) }
    }

    /// Keep the Resume bar pointing at this workout while it's going.
    private func noteLive() {
        guard let s = session else { return }
        if !s.isFinished {
            model.live = .init(id: s.id, title: s.title)
        } else if model.live?.id == s.id {
            model.live = nil
        }
    }

    private static func key(_ userId: String, _ position: Int) -> String { "\(userId)|\(position)" }

    /// ⋯ › Save to Apple Health, on a logged workout.
    private func saveToHealth(_ s: Session) async {
        do {
            let outcome = try await AppleHealth.shared.save(s, me: model.me?.user.id)
            healthMessage = AppleHealth.message(outcome)
        } catch {
            healthMessage = "Couldn't save to Apple Health: \(error.localizedDescription)"
        }
    }

    /// Finish workout: save what's typed, then show the summary to check over before logging.
    private func finish() async {
        field = nil
        hideKeyboard()
        settle()
        await flush()
        summarizing = true
    }

    /// A set counts as done once it has a number in it, typed in or filled in from last time. So
    /// exercises left as they were filled in are saved now, to show in the summary and be logged.
    /// (To leave one out, delete it, or remove its sets.)
    private func settle() {
        guard let s = session, !s.isFinished else { return }
        for item in s.items where item.logKind != .checkoff {
            for p in s.people {
                let settled = Strength.settled(shownSets(item, for: p.id))
                if settled.contains(where: \.done), settled != item.sets(for: p.id).sets {
                    update(userId: p.id, position: item.position, sets: settled)
                }
            }
        }
    }

    /// An exercise added from the summary is saved filled in, like the rest.
    private func addFromSummary(_ pick: ExercisePick) async -> Bool {
        let ok = await add(pick)
        if ok { settle() }
        return ok
    }

    /// Log it, from the summary: anything not done is dropped, then back to Home.
    private func logIt() async {
        hideKeyboard()
        await flush()
        do {
            let done = try await model.backend.finish(sessionId: sessionId)
            session = done
            // People › Save workouts to Apple Health: in the background, so going Home isn't held up.
            if AppleHealth.shared.autoSave {
                let me = model.me?.user.id
                Task { _ = try? await AppleHealth.shared.save(done, me: me) }
            }
            noteLive()
            summarizing = false
            model.changes += 1
            model.tab = .home
            model.goHome += 1
        } catch { self.error = model.handle(error) }
    }

    private func deleteItem(_ position: Int) async {
        await flush()
        do { session = try await model.backend.deleteItem(sessionId: sessionId, position: position) }
        catch { self.error = model.handle(error) }
    }

    /// The same exercises again, today, with the same people; sets open filled in from this time.
    private func repeatWorkout() async {
        repeating = true
        defer { repeating = false }
        await flush()
        do {
            let s = try await model.backend.repeatSession(sessionId: sessionId, date: Day.string(Date()), people: nil)
            model.changes += 1
            model.openWorkout(s.id)
        } catch { self.error = model.handle(error) }
    }

    private func reopen() async {
        do {
            session = try await model.backend.reopen(sessionId: sessionId)
            noteLive()
            model.changes += 1
        }
        catch { self.error = model.handle(error) }
    }

    private func changeDate(_ date: Date) async {
        await flush()
        do {
            session = try await model.backend.changeDate(sessionId: sessionId, date: Day.string(date))
            model.changes += 1
        } catch { self.error = model.handle(error) }
    }

    private static let footerId = -1
    private static let addId = -2

    /// Brings the next exercise (or, after the last, the Finish button) to the top of the screen.
    private func scrollToNext(after position: Int, in s: Session, proxy: ScrollViewProxy) {
        let order = (s.items.filter(\.isWarmup) + s.items.filter { !$0.isWarmup }).map(\.position)
        guard let i = order.firstIndex(of: position) else { return }
        let target = i + 1 < order.count ? order[i + 1] : Self.footerId
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000) // let the card settle first
            withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(target, anchor: target == Self.footerId ? .bottom : .top) }
        }
    }

    /// The first line of the warm-up or of the working sets, to put a heading above it.
    private func firstOf(_ s: Session, warmup: Bool) -> Int? {
        s.items.first { $0.isWarmup == warmup }?.position
    }

    private func setKind(position: Int, kind: ExerciseKind) async {
        await flush()
        do { session = try await model.backend.setLineKind(sessionId: sessionId, position: position, kind: kind) }
        catch { self.error = model.handle(error) }
    }

    /// The "Add an exercise" box: type a name and press return. An empty workout starts here.
    @ViewBuilder
    private func addField(_ s: Session, proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if s.items.isEmpty {
                Text("Type an exercise and press return. Add the next one whenever you're ready.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            AddExerciseField(autoFocus: s.items.isEmpty,
                             add: { (pick: ExercisePick) async -> Bool in
                                 let ok = await add(pick)
                                 if ok { scrollToNewest(proxy: proxy) }
                                 return ok
                             },
                             onFocus: { (focused: Bool) in
                                 addFocused = focused
                                 // An empty workout's box is already near the top.
                                 if focused, !s.items.isEmpty { scrollToAddField(proxy: proxy) }
                             })
        }
        .id(Self.addId)
    }

    /// Typing in the "Add an exercise" box: bring it up to the top of the screen, above the
    /// keyboard, with the suggestions showing under it.
    private func scrollToAddField(proxy: ScrollViewProxy) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000) // once the keyboard is up
            withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(Self.addId, anchor: .top) }
        }
    }

    /// After adding an exercise: bring its card to the top to log it.
    private func scrollToNewest(proxy: ScrollViewProxy) {
        guard let last = session?.items.map(\.position).max() else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(last, anchor: .top) }
        }
    }

    /// Adds an exercise as it was picked in the box, to the working sets.
    @discardableResult
    private func add(_ pick: ExercisePick) async -> Bool {
        await flush()
        do {
            session = try await model.backend.addItem(sessionId: sessionId, exerciseId: pick.exerciseId, name: pick.name,
                                                      line: pick.typed, kind: pick.kind, section: .work)
            return true
        } catch {
            self.error = model.handle(error)
            return false
        }
    }

    private func delete() async {
        do {
            try await model.backend.deleteSession(id: sessionId)
            if model.live?.id == sessionId { model.live = nil }
            model.changes += 1
            dismiss()
        } catch { self.error = model.handle(error) }
    }
}

func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

/// A number box in a workout: which card, which set in it, and which box in the set (weight, then reps).
struct SetField: Hashable {
    var card: Int
    var set: Int
    var box: Int
    /// The set's row, to scroll to.
    var row: SetField { SetField(card: card, set: set, box: -1) }
}

/// One exercise in a workout, for one person.
struct ExerciseCard: View {
    let item: SessionItem
    let personSets: PersonSets
    let finished: Bool
    /// Before anything's logged, show the sets it opens with. False once every set was removed.
    var planned = true
    var onChange: ([SetEntry]) -> Void
    var onKind: (ExerciseKind) -> Void = { _ in }
    /// Next: the sets are saved as they stand; time to move on to the next exercise.
    var onComplete: () -> Void = {}
    /// Take this exercise out of the workout (shows a trash button when set).
    var onDelete: (() -> Void)? = nil
    /// The number box with the keyboard, shared by the cards on screen, and this card's number in it.
    var focus: FocusState<SetField?>.Binding? = nil
    var card = 0
    /// In a workout: a green tick on each set to keep track of what's done so far. It ticks itself
    /// when a number is typed in or Next goes past the set. Finish still logs every set with numbers
    /// in it, ticked or not; the red button is for a set that wasn't done.
    var ticks = false

    @State private var selected: Int?
    @State private var confirmingDelete = false
    /// The set whose reps keys show in place of the weight keys: after one of its weight keys, or
    /// while its reps box has the cursor.
    @State private var repsFor: Int?

    private var kind: ExerciseKind { item.logKind }
    /// Which of a set's boxes is its reps (weight first, then reps); none for timed.
    private var repsBox: Int? { kind == .weight ? 1 : (kind == .bodyweight ? 0 : nil) }
    /// The set the quick keys are for: the one being filled in, else the last.
    private var keysFor: Int? {
        guard !finished, !sets.isEmpty else { return nil }
        if let selected, sets.indices.contains(selected) { return selected }
        return sets.count - 1
    }
    private var sets: [SetEntry] { Self.shownSets(item: item, personSets: personSets, finished: finished, planned: planned, ticked: ticks) }

    /// What's logged so far; before anything is, the sets it opens with (last time's, or what the
    /// workout said). With ticks they start unticked; without, they already count as done.
    static func shownSets(item: SessionItem, personSets: PersonSets, finished: Bool = false, planned: Bool = true,
                          ticked: Bool = false) -> [SetEntry] {
        if !personSets.sets.isEmpty || finished || !planned { return personSets.sets }
        let plan = Strength.plannedSets(lastTime: personSets.lastTime?.sets, prescription: item.prescription, kind: item.logKind)
        return ticked ? plan : Strength.settled(plan)
    }

    /// Every change to the sets goes through here. With ticks, a set is ticked only if it has a
    /// number; without, done means it has a number in it.
    private func save(_ next: [SetEntry]) {
        guard ticks else { onChange(Strength.settled(next)); return }
        onChange(next.map { (set: SetEntry) -> SetEntry in
            var set = set
            set.done = set.done && set.hasNumber
            return set
        })
    }

    /// The green tick, tapped: done, or not yet.
    private func toggleTick(_ i: Int) {
        var next = sets
        guard next.indices.contains(i), next[i].hasNumber else { return }
        next[i].done.toggle()
        selected = i
        save(next)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: kind.systemImage).foregroundStyle(.tint)
                Text(item.exercise.name).font(.headline)
                if let p = item.prescription {
                    Text(p).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                }
                Spacer()
                if Strength.isNewBest(kind: kind, sets: sets, before: personSets) {
                    Label("New best", systemImage: "trophy.fill")
                        .font(.caption.weight(.bold)).foregroundStyle(.yellow)
                }
                if !finished {
                    // Log this line another way today (a Copenhagen for time instead of weight).
                    Menu {
                        Picker("Log as", selection: Binding(get: { kind }, set: { onKind($0) })) {
                            ForEach(ExerciseKind.allCases, id: \.self) { k in Label(k.label, systemImage: k.systemImage).tag(k) }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle").foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Log \(item.exercise.name) as")
                }
                if !finished, onDelete != nil {
                    Button { confirmingDelete = true } label: {
                        Image(systemName: "trash").foregroundStyle(.red.opacity(0.85))
                    }
                    .buttonStyle(.borderless)
                    .padding(.leading, 6)
                    .accessibilityLabel("Delete \(item.exercise.name)")
                    .accessibilityIdentifier("Delete \(item.exercise.name)")
                    .confirmationDialog("Delete \(item.exercise.name) from this workout?", isPresented: $confirmingDelete,
                                        titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { onDelete?() }
                    } message: {
                        Text("Any sets logged for it today are deleted too.")
                    }
                }
            }

            if kind == .checkoff {
                checkoff
            } else {
                history
                ForEach(Array(sets.enumerated()), id: \.offset) { i, _ in
                    SetRow(number: i + 1, kind: kind, set: binding(i), selected: selected == i, disabled: finished,
                           name: item.exercise.name, focus: focus, field: SetField(card: card, set: i, box: 0),
                           onRemove: finished ? nil : { remove(i) },
                           onTick: finished || !ticks ? nil : { toggleTick(i) })
                        .id(SetField(card: card, set: i, box: -1))
                        .onTapGesture {
                            selected = i
                            if repsFor != i { repsFor = nil }
                        }
                        .contextMenu {
                            if !finished {
                                Button(role: .destructive) { remove(i) } label: { Label("Remove set", systemImage: "trash") }
                            }
                        }
                }
                // One row of quick keys, under all the sets, for the set being filled in: weights while
                // its weight box has the cursor, reps once the cursor's in reps (or a weight's picked).
                if let i = keysFor {
                    if repsFor == i, repsBox != nil {
                        quickReps(for: i)
                    } else if kind == .weight {
                        quickWeights(for: i)
                    }
                }
                if sets.isEmpty, !finished {
                    Text("No sets today. Add one, or delete the exercise.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !finished {
                    HStack {
                        Button {
                            var next = sets
                            var added = Strength.nextSet(current: sets, lastTime: personSets.lastTime?.sets)
                            if ticks { added.done = false } // not done yet: ticked once it's done
                            next.append(added)
                            selected = next.count - 1
                            save(next)
                        } label: {
                            Label("Add set", systemImage: "plus.circle.fill")
                        }
                        .accessibilityIdentifier("Add set \(item.exercise.name)")
                        Spacer()
                        // Tick the sets as they stand (empty ones dropped) and move on.
                        Button {
                            if let focus { focus.wrappedValue = nil }
                            hideKeyboard()
                            var next = sets.filter(\.hasNumber)
                            if ticks { for j in next.indices { next[j].done = true } }
                            if !next.isEmpty, next != personSets.sets { save(next) }
                            onComplete()
                        } label: {
                            Label("Next", systemImage: "arrow.down.circle.fill")
                                .font(.subheadline.weight(.bold))
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(Theme.goldGradient, in: Capsule())
                                .foregroundStyle(.black)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("Next \(item.exercise.name)")
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
        // The quick weights follow the set being typed into.
        .onChange(of: focus?.wrappedValue) { (_: SetField?, f: SetField?) in
            guard let f, f.card == card else { return }
            selected = f.set
            repsFor = f.box == repsBox ? f.set : nil // the keys follow the cursor
        }
    }

    private var checkoff: some View {
        let isDone = sets.contains { $0.done }
        return Button {
            onChange(isDone ? [] : [SetEntry(setNo: 1, done: true)])
            if !isDone { onComplete() }
        } label: {
            Label(isDone ? "Done" : "Mark done", systemImage: isDone ? "checkmark.circle.fill" : "circle")
                .font(.body.weight(.medium))
        }
        .disabled(finished)
    }

    @ViewBuilder
    private var history: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let last = personSets.lastTime, !last.sets.isEmpty {
                Text("Last time (\(Day.friendly(last.date))): \(Strength.describe(last.sets, kind: kind))")
            } else {
                Text("First time logging this")
            }
            switch kind {
            case .weight:
                if let maxW = personSets.maxWeight {
                    let reps = personSets.maxWeightReps.map { "×\($0)" } ?? ""
                    let est = personSets.bestE1rm.map { " · Est. 1-rep max \(Strength.pounds($0)) lb" } ?? ""
                    Text("Max \(Strength.pounds(maxW)) lb\(reps)\(est)")
                }
            case .bodyweight:
                if let r = personSets.bestReps { Text("Best \(r) reps") }
            case .timed:
                if let t = personSets.bestSeconds { Text("Best \(Strength.duration(t))") }
            case .checkoff:
                EmptyView()
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func quickWeights(for i: Int) -> some View {
        let lt = personSets.lastTime?.sets ?? []
        let lastTimeWeight = lt.isEmpty ? nil : lt[min(i, lt.count - 1)].weight
        let picks = Strength.quickWeights(current: sets.indices.contains(i) ? sets[i].weight : nil, lastTime: lastTimeWeight, max: personSets.maxWeight)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Text("Set \(i + 1) lb").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(picks, id: \.self) { w in
                    Button {
                        var next = sets
                        guard next.indices.contains(i) else { return }
                        let old = next[i]
                        next[i].weight = w
                        if ticks { next[i].done = true }
                        save(Strength.carryDown(next, from: i, old: old))
                        selected = i
                        repsFor = i // the reps keys take their place
                        // With the keyboard up, the cursor goes on to the reps box too.
                        if let focus, let f = focus.wrappedValue, f.card == card, f.set == i,
                           let r = repsBox, f.box != r {
                            focus.wrappedValue = SetField(card: card, set: i, box: r)
                        }
                    } label: {
                        Text(Strength.pounds(w))
                            .font(.subheadline.weight(sets.indices.contains(i) && sets[i].weight == w ? .bold : .regular))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(sets.indices.contains(i) && sets[i].weight == w ? Color.accentColor.opacity(0.35) : Color.secondary.opacity(0.18),
                                        in: Capsule())
                            .overlay(alignment: .topTrailing) {
                                if w == personSets.maxWeight {
                                    Text("MAX").font(.system(size: 8, weight: .heavy)).foregroundStyle(.yellow).offset(x: 4, y: -6)
                                }
                            }
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("Weight \(Strength.pounds(w)) \(item.exercise.name)")
                }
            }
            // Room for the MAX tag over the corner of a key.
            .padding(.top, 8).padding(.bottom, 4).padding(.trailing, 6)
        }
    }

    private func quickReps(for i: Int) -> some View {
        let lt = personSets.lastTime?.sets ?? []
        let lastTimeReps = lt.isEmpty ? nil : lt[min(i, lt.count - 1)].reps
        let current = sets.indices.contains(i) ? sets[i].reps : nil
        let picks = Strength.quickReps(current: current, lastTime: lastTimeReps)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Text("Set \(i + 1) reps").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(picks, id: \.self) { (r: Int) in
                    Button {
                        var next = sets
                        guard next.indices.contains(i) else { return }
                        let old = next[i]
                        next[i].reps = r
                        if ticks { next[i].done = true }
                        save(Strength.carryDown(next, from: i, old: old))
                    } label: {
                        Text("\(r)")
                            .font(.subheadline.weight(current == r ? .bold : .regular))
                            .padding(.horizontal, 14).padding(.vertical, 6)
                            .background(current == r ? Color.accentColor.opacity(0.35) : Color.secondary.opacity(0.18), in: Capsule())
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("Reps \(r) \(item.exercise.name)")
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func binding(_ i: Int) -> Binding<SetEntry> {
        Binding(
            get: { sets.indices.contains(i) ? sets[i] : SetEntry() },
            set: { (new: SetEntry) in
                var next = sets
                guard next.indices.contains(i) else { return }
                let old = next[i]
                guard old.weight != new.weight || old.reps != new.reps || old.seconds != new.seconds else { return }
                next[i] = new
                if ticks { next[i].done = true } // typing a number in ticks it off
                // Filling in the first set fills in the rest (where they had the same number).
                save(Strength.carryDown(next, from: i, old: old))
            })
    }

    /// A set that wasn't done comes out. Removing them all leaves the exercise with none.
    private func remove(_ i: Int) {
        var next = sets
        guard next.indices.contains(i) else { return }
        if let focus { focus.wrappedValue = nil }
        next.remove(at: i)
        selected = nil
        repsFor = nil
        save(next)
    }
}

/// One set: weight and reps, reps, or seconds. At the end, the red button removes a set that
/// wasn't done, and (in a workout) the green tick shows it's done.
struct SetRow: View {
    let number: Int
    let kind: ExerciseKind
    @Binding var set: SetEntry
    let selected: Bool
    let disabled: Bool
    var name = ""
    var focus: FocusState<SetField?>.Binding? = nil
    /// This set's first box; the reps box after a weight is the next one.
    var field = SetField(card: 0, set: 0, box: 0)
    var onRemove: (() -> Void)? = nil
    var onTick: (() -> Void)? = nil

    private var weight: Binding<Double?> { Binding(get: { set.weight }, set: { set.weight = $0 }) }
    private var reps: Binding<Double?> { Binding(get: { set.reps.map(Double.init) }, set: { set.reps = $0.map { Int($0) } }) }
    private var seconds: Binding<Double?> { Binding(get: { set.seconds.map(Double.init) }, set: { set.seconds = $0.map { Int($0) } }) }

    private func box(_ n: Int) -> SetField { SetField(card: field.card, set: field.set, box: n) }

    var body: some View {
        HStack(spacing: 8) {
            Text("\(number)")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .frame(width: 24, height: 24)
                .background(selected ? Color.accentColor.opacity(0.35) : Color.secondary.opacity(0.18), in: Circle())
            switch kind {
            case .weight:
                NumberField(value: weight, unit: "lb", decimals: true, focus: focus, key: box(0))
                Text("×").foregroundStyle(.secondary)
                NumberField(value: reps, unit: "reps", decimals: false, focus: focus, key: box(1))
            case .bodyweight:
                NumberField(value: reps, unit: "reps", decimals: false, focus: focus, key: box(0))
            case .timed:
                NumberField(value: seconds, unit: "sec", decimals: false, focus: focus, key: box(0))
            case .checkoff:
                EmptyView()
            }
            // The green tick sits right by the numbers; the red remove keeps to the far end, apart
            // from it, so it isn't hit by mistake. (Both fit on a 4.7-inch iPhone.)
            if let onTick {
                Button(action: onTick) {
                    Image(systemName: set.done ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(set.done ? Color.green : Color.secondary)
                        .frame(width: 30, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!set.hasNumber)
                .accessibilityLabel(set.done ? "Set \(number) done" : "Set \(number) not done")
                .accessibilityIdentifier("Tick set \(number) \(name)")
            }
            HStack(spacing: 0) {
                if let onRemove {
                    Button(action: onRemove) {
                        Image(systemName: "minus.circle")
                            .font(.title3)
                            .foregroundStyle(Color.red.opacity(0.8))
                            .frame(width: 30, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove set \(number)")
                    .accessibilityIdentifier("Remove set \(number) \(name)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .layoutPriority(-1) // only the room the number boxes don't need, so "lb" isn't squeezed
        }
        .disabled(disabled)
    }
}

/// A compact number box with a unit after it. Empty means not entered.
struct NumberField: View {
    @Binding var value: Double?
    let unit: String
    let decimals: Bool
    /// The screen's shared keyboard focus, so Next can move to the next box; without it, its own.
    var focus: FocusState<SetField?>.Binding? = nil
    var key = SetField(card: 0, set: 0, box: 0)
    @State private var text = ""
    /// The number that was there before tapping in, shown faintly and put back if nothing is typed.
    @State private var before: Double?
    @FocusState private var own: SetField?

    private var focusing: FocusState<SetField?>.Binding { focus ?? $own }
    private var focused: Bool { focusing.wrappedValue == key }

    var body: some View {
        HStack(spacing: 4) {
            TextField(focused ? format(before) : "–", text: $text)
                .keyboardType(decimals ? .decimalPad : .numberPad)
                .multilineTextAlignment(.trailing)
                .font(.body.monospacedDigit().weight(.semibold))
                .frame(width: decimals ? 62 : 44)
                .padding(.vertical, 6).padding(.horizontal, 8)
                .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                .focused(focusing, equals: key)
                .onChange(of: text) { _, new in
                    if new.isEmpty && focused { return } // cleared to type a new number
                    let parsed = Double(new.replacingOccurrences(of: ",", with: "."))
                    if parsed != value { value = new.isEmpty ? nil : parsed ?? value }
                }
            Text(unit).font(.caption).foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
        .onAppear { text = format(value) }
        .onChange(of: focused) { _, isFocused in
            if isFocused {
                // Tapping in clears the box so a new number can be typed straight away.
                before = value
                text = ""
            } else if text.isEmpty {
                text = format(before)
                if value != before { value = before }
            }
        }
        .onChange(of: value) { _, new in
            if focused && text.isEmpty {
                // Set from outside (a quick key) while the box was cleared to type: keep it, and show it.
                if new != before { before = new; text = format(new) }
                return
            }
            if !focused || Double(text) != new { text = format(new) }
        }
    }

    private func format(_ v: Double?) -> String {
        guard let v else { return "" }
        return decimals ? Strength.pounds(v) : String(Int(v))
    }
}

struct DateSheet: View {
    @State var date: Date
    var done: (Date?) -> Void

    var body: some View {
        NavigationStack {
            DatePicker("Date", selection: $date, in: ...Date().addingTimeInterval(86400), displayedComponents: .date)
                .datePickerStyle(.graphical)
                .padding()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { done(nil) } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save") { done(date) } }
                }
        }
    }
}

