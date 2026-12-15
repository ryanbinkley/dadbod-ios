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
                               onSets: { (userId: String, position: Int, sets: [SetEntry]) in update(userId: userId, position: position, sets: sets) },
                               onDelete: { (position: Int) in await deleteItem(position) },
                               onAdd: { (pick: ExercisePick) in await add(pick) },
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
            }
            .padding()
        }
        .scrollDismissesKeyboard(.interactively)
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
            Spacer()
            Button("Done") { hideKeyboard() }
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button { Task { await repeatWorkout() } } label: { Label("Repeat this workout", systemImage: "arrow.clockwise") }
                Button { editingDate = true } label: { Label("Change date", systemImage: "calendar") }
                if s.isFinished {
                    Button { Task { await reopen() } } label: { Label("Edit this workout", systemImage: "pencil") }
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
            onChange: { (sets: [SetEntry]) in update(position: position, sets: sets) },
            onKind: { (kind: ExerciseKind) in Task { await setKind(position: position, kind: kind) } },
            onComplete: { scrollToNext(after: position, in: s, proxy: proxy) },
            onDelete: { Task { await deleteItem(position) } }
        )
        .id(position)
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
        let key = "\(userId)|\(position)"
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

    /// Finish workout: save what's typed, then show the summary to check over before logging.
    private func finish() async {
        hideKeyboard()
        await flush()
        summarizing = true
    }

    /// Log it, from the summary: anything not done is dropped, then back to Home.
    private func logIt() async {
        hideKeyboard()
        await flush()
        do {
            session = try await model.backend.finish(sessionId: sessionId)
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
            AddExerciseField(autoFocus: s.items.isEmpty) { (pick: ExercisePick) async -> Bool in
                let ok = await add(pick)
                if ok { scrollToNewest(proxy: proxy) }
                return ok
            }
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

/// One exercise in a workout, for one person.
struct ExerciseCard: View {
    let item: SessionItem
    let personSets: PersonSets
    let finished: Bool
    var onChange: ([SetEntry]) -> Void
    var onKind: (ExerciseKind) -> Void = { _ in }
    /// Every set is ticked: time to move on to the next exercise.
    var onComplete: () -> Void = {}
    /// Take this exercise out of the workout (shows a trash button when set).
    var onDelete: (() -> Void)? = nil

    @State private var selected: Int?
    @State private var confirmingDelete = false

    private var kind: ExerciseKind { item.logKind }
    /// What's logged so far; before anything is, the sets it opens with (last time's, unticked).
    private var sets: [SetEntry] {
        if !personSets.sets.isEmpty || finished { return personSets.sets }
        return Strength.plannedSets(lastTime: personSets.lastTime?.sets, prescription: item.prescription, kind: kind)
    }
    private var isComplete: Bool { !sets.isEmpty && sets.allSatisfy(\.done) }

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
                ForEach(Array(sets.enumerated()), id: \.offset) { i, set in
                    SetRow(number: i + 1, kind: kind, set: binding(i), selected: selected == i, disabled: finished)
                        .onTapGesture { selected = i }
                        .contextMenu {
                            if !finished {
                                Button(role: .destructive) { remove(i) } label: { Label("Remove set", systemImage: "trash") }
                            }
                        }
                }
                if kind == .weight, !finished, let i = selected ?? (sets.isEmpty ? nil : sets.count - 1) {
                    quickWeights(for: i)
                }
                if !finished {
                    HStack {
                        Button {
                            var next = sets
                            var added = Strength.nextSet(current: sets, lastTime: personSets.lastTime?.sets)
                            added.done = false
                            next.append(added)
                            selected = next.count - 1
                            onChange(next)
                        } label: {
                            Label("Add set", systemImage: "plus.circle.fill")
                        }
                        .accessibilityIdentifier("Add set \(item.exercise.name)")
                        Spacer()
                        // Tick every set as it stands and move on.
                        Button {
                            hideKeyboard()
                            var next = sets.filter { $0.weight != nil || $0.reps != nil || $0.seconds != nil }
                            for i in next.indices { next[i].done = true }
                            guard !next.isEmpty else { return }
                            onChange(next)
                            onComplete()
                        } label: {
                            Label(isComplete ? "Next" : "Done", systemImage: isComplete ? "arrow.down.circle.fill" : "checkmark.circle.fill")
                                .font(.subheadline.weight(.bold))
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(Theme.goldGradient, in: Capsule())
                                .foregroundStyle(.black)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("Done \(item.exercise.name)")
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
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
                ForEach(picks, id: \.self) { w in
                    Button {
                        var next = sets
                        guard next.indices.contains(i) else { return }
                        next[i].weight = w
                        next[i].done = true
                        for j in next.indices where j > i && !next[j].done { next[j].weight = w }
                        onChange(next)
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
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func binding(_ i: Int) -> Binding<SetEntry> {
        Binding(
            get: { sets.indices.contains(i) ? sets[i] : SetEntry() },
            set: { new in
                var next = sets
                guard next.indices.contains(i) else { return }
                let old = next[i]
                next[i] = new
                // Changing a number means that set was done (just differently from the plan).
                let edited = old.weight != new.weight || old.reps != new.reps || old.seconds != new.seconds
                if edited { next[i].done = true }
                // A number typed into one set carries down to the sets after it that aren't done yet,
                // so filling in the first set fills in the rest; change a later one if it was different.
                if edited {
                    for j in next.indices where j > i && !next[j].done {
                        if old.weight != new.weight { next[j].weight = new.weight }
                        if old.reps != new.reps { next[j].reps = new.reps }
                        if old.seconds != new.seconds { next[j].seconds = new.seconds }
                    }
                }
                onChange(next)
                // Ticking the last open set moves on; typing doesn't, so the box stays put mid-number.
                let ticked = !edited && !old.done && new.done
                if ticked, next.allSatisfy(\.done) { onComplete() }
            })
    }

    private func remove(_ i: Int) {
        var next = sets
        guard next.indices.contains(i) else { return }
        next.remove(at: i)
        selected = nil
        onChange(next)
    }
}

/// One set: weight and reps, reps, or seconds, with a done tick.
struct SetRow: View {
    let number: Int
    let kind: ExerciseKind
    @Binding var set: SetEntry
    let selected: Bool
    let disabled: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text("\(number)")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .frame(width: 24, height: 24)
                .background(selected ? Color.accentColor.opacity(0.35) : Color.secondary.opacity(0.18), in: Circle())
            switch kind {
            case .weight:
                NumberField(value: Binding(get: { set.weight }, set: { set.weight = $0 }), unit: "lb", decimals: true)
                Text("×").foregroundStyle(.secondary)
                NumberField(value: Binding(get: { set.reps.map(Double.init) }, set: { set.reps = $0.map { Int($0) } }), unit: "reps", decimals: false)
            case .bodyweight:
                NumberField(value: Binding(get: { set.reps.map(Double.init) }, set: { set.reps = $0.map { Int($0) } }), unit: "reps", decimals: false)
            case .timed:
                NumberField(value: Binding(get: { set.seconds.map(Double.init) }, set: { set.seconds = $0.map { Int($0) } }), unit: "sec", decimals: false)
            case .checkoff:
                EmptyView()
            }
            Spacer(minLength: 0)
            Button {
                set.done.toggle()
            } label: {
                Image(systemName: set.done ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(set.done ? Color.green : Color.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(set.done ? "Done" : "Not done")
        }
        .disabled(disabled)
        .opacity(set.done ? 1 : 0.6)
    }
}

/// A compact number box with a unit after it. Empty means not entered.
struct NumberField: View {
    @Binding var value: Double?
    let unit: String
    let decimals: Bool
    @State private var text = ""
    /// The number that was there before tapping in, shown faintly and put back if nothing is typed.
    @State private var before: Double?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 4) {
            TextField(focused ? format(before) : "–", text: $text)
                .keyboardType(decimals ? .decimalPad : .numberPad)
                .multilineTextAlignment(.trailing)
                .font(.body.monospacedDigit().weight(.semibold))
                .frame(width: decimals ? 62 : 44)
                .padding(.vertical, 6).padding(.horizontal, 8)
                .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                .focused($focused)
                .onChange(of: text) { _, new in
                    if new.isEmpty && focused { return } // cleared to type a new number
                    let parsed = Double(new.replacingOccurrences(of: ",", with: "."))
                    if parsed != value { value = new.isEmpty ? nil : parsed ?? value }
                }
            Text(unit).font(.caption).foregroundStyle(.secondary)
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
            if focused && text.isEmpty { return }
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

