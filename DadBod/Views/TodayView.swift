import DadBodCore
import SwiftUI

/// Home: the championship poster, the big buttons, then workouts in progress and recent results.
struct TodayView: View {
    @Environment(AppModel.self) private var model
    @State private var path = NavigationPath()
    @State private var sessions: [SessionSummary] = []
    @State private var personId: String?
    @State private var writing = false
    @State private var choosingPeople = false
    @State private var starting = false
    @State private var loading = false
    @State private var error: String?

    private var me: Me? { model.me }
    private var person: String { personId ?? me?.user.id ?? "" }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 0) {
                    poster
                    VStack(spacing: 12) {
                        Button { writing = true } label: {
                            Label("Write a workout", systemImage: "square.and.pencil").font(.poster(24))
                        }
                        .buttonStyle(GoldButtonStyle(height: 62))
                        .accessibilityIdentifier("Home start")

                        Button { startEmpty() } label: {
                            Label {
                                Text(starting ? "Starting…" : "Start an empty workout")
                            } icon: {
                                Image(systemName: "plus.circle").foregroundStyle(Theme.gold)
                            }
                        }
                        .buttonStyle(DarkGoldButtonStyle(height: 58))
                        .disabled(starting)
                        .accessibilityIdentifier("Start empty workout")

                        Button { model.tab = .workouts } label: {
                            Label {
                                Text("Saved workouts")
                            } icon: {
                                Image(systemName: "list.bullet.rectangle").foregroundStyle(Theme.gold)
                            }
                        }
                        .buttonStyle(DarkGoldButtonStyle(height: 58))
                        .accessibilityIdentifier("Saved workouts")

                        Button { model.tab = .progress } label: {
                            Label {
                                Text("Progress")
                            } icon: {
                                Image(systemName: "chart.line.uptrend.xyaxis").foregroundStyle(Theme.gold)
                            }
                        }
                        .buttonStyle(DarkGoldButtonStyle(height: 58))
                    }
                    .padding(.horizontal, 20)
                    // Tuck the buttons up into the poster's fade, as on the original.
                    .padding(.top, -34)

                    history
                        .padding(.horizontal, 20)
                        .padding(.top, 28)
                        .padding(.bottom, 24)
                }
            }
            .background(Color.black)
            .ignoresSafeArea(edges: .top)
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await load() }
            .task(id: "\(person)|\(model.changes)") { await load() }
            .onChange(of: model.goHome) { path = NavigationPath() }
            .onChange(of: model.resume, initial: true) { _, id in
                guard let id else { return }
                model.resume = nil
                var p = NavigationPath()
                p.append(Route.session(id))
                path = p
            }
            .dadbodDestinations()
            .sheet(isPresented: $writing) {
                WriteWorkoutView { sessionId in
                    writing = false
                    if let sessionId { path.append(Route.session(sessionId)) }
                }
            }
            .sheet(isPresented: $choosingPeople) {
                StartEmptySheet { (people: [String], date: Date) in
                    choosingPeople = false
                    Task { await startEmpty(people: people, date: date) }
                } cancel: {
                    choosingPeople = false
                }
                .presentationDetents([.medium, .large])
            }
            .errorAlert($error)
        }
    }

    /// The DadBod World Championships poster, fading into black where the buttons sit.
    private var poster: some View {
        Image("Poster")
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity)
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: 90)
            }
            .overlay(alignment: .topLeading) {
                Text(greeting)
                    .font(.poster(15, weight: .heavy))
                    .textCase(.uppercase)
                    .kerning(1.2)
                    .foregroundStyle(Theme.gold)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(.black.opacity(0.55), in: Capsule())
                    .padding(.leading, 16)
                    .padding(.top, 58)
                    .opacity(greeting.isEmpty ? 0 : 1)
            }
            .accessibilityLabel("DadBod World Championships")
    }

    @ViewBuilder
    private var history: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let me, me.isTrainer {
                PersonChips(me: me, selection: Binding(get: { person }, set: { personId = $0 }))
            }

            let open = sessions.filter { $0.finishedAt == nil }
            if !open.isEmpty {
                ScoreboardHeader(title: "In progress").padding(.top, 8)
                ForEach(open) { s in row(s, live: true) }
            }

            ScoreboardHeader(title: "Recent results").padding(.top, 8)
            let done = sessions.filter { $0.finishedAt != nil }
            if done.isEmpty && !loading {
                Text("Finished workouts show up here.").foregroundStyle(.secondary)
            }
            ForEach(done) { s in
                row(s, live: false)
                    .contextMenu {
                        Button { Task { await repeatWorkout(s.id) } } label: { Label("Repeat this workout", systemImage: "arrow.clockwise") }
                    }
            }
        }
    }

    private var greeting: String {
        guard let name = me?.user.name, !name.isEmpty else { return "" }
        return "Welcome back, \(name.split(separator: " ").first.map(String.init) ?? name)"
    }

    private func row(_ s: SessionSummary, live: Bool) -> some View {
        NavigationLink(value: Route.session(s.id)) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.title).font(.headline).foregroundStyle(.white).multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        Text("\(s.exercises) exercises · \(s.sets) sets")
                        if let people = s.people, people.contains(",") { Text("· \(people)") }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(Day.friendly(s.date))
                    .font(.poster(15, weight: .heavy))
                    .foregroundStyle(live ? .black : Theme.gold)
                    .padding(.horizontal, live ? 8 : 0).padding(.vertical, live ? 3 : 0)
                    .background(live ? AnyShapeStyle(Theme.goldGradient) : AnyShapeStyle(.clear), in: Capsule())
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.gold.opacity(live ? 0.6 : 0.18), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func repeatWorkout(_ id: String) async {
        do {
            let s = try await model.backend.repeatSession(sessionId: id, date: Day.string(Date()), people: nil)
            model.changes += 1
            path.append(Route.session(s.id))
        } catch { self.error = model.handle(error) }
    }

    /// An empty workout to build as it goes. Just me: straight in. A trainer: say who first.
    private func startEmpty() {
        guard let me else { return }
        if me.people.count > 1 {
            choosingPeople = true
        } else {
            Task { await startEmpty(people: [me.user.id], date: Date()) }
        }
    }

    private func startEmpty(people: [String], date: Date) async {
        starting = true
        defer { starting = false }
        do {
            let s = try await model.backend.startEmptySession(title: ReviewWorkoutView.dateTitle(date), date: Day.string(date), people: people)
            model.changes += 1
            path.append(Route.session(s.id))
        } catch { self.error = model.handle(error) }
    }

    private func load() async {
        guard !person.isEmpty else { return }
        loading = true
        defer { loading = false }
        do {
            sessions = try await model.backend.sessions(userId: person)
            noteLiveWorkout()
        } catch { self.error = model.handle(error) }
    }

    /// Keep the Resume bar right: pick up my open workout (say after the app restarts),
    /// and drop one that's been finished.
    private func noteLiveWorkout() {
        guard person == me?.user.id else { return }
        if let live = model.live, sessions.contains(where: { $0.id == live.id && $0.finishedAt != nil }) {
            model.live = nil
        }
        if model.live == nil, let open = sessions.first(where: { $0.finishedAt == nil }) {
            model.live = .init(id: open.id, title: open.title)
        }
    }
}

/// Who's in an empty workout, and which day: for a trainer starting one.
struct StartEmptySheet: View {
    var done: (_ people: [String], _ date: Date) -> Void
    var cancel: () -> Void

    @Environment(AppModel.self) private var model
    @State private var people: Set<String> = []
    @State private var date = Date()

    var body: some View {
        NavigationStack {
            Form {
                if let me = model.me {
                    Section("Who") {
                        ForEach(me.people) { (p: Person) in
                            personRow(p, me: me)
                        }
                    }
                    Section {
                        DatePicker("Date", selection: $date, in: ...Date().addingTimeInterval(86400), displayedComponents: .date)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button("Start workout") { done(order, date) }
                    .buttonStyle(GoldButtonStyle())
                    .disabled(people.isEmpty)
                    .accessibilityIdentifier("Start empty")
                    .padding(.horizontal).padding(.vertical, 8)
                    .background(.bar)
            }
            .navigationTitle("Empty workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { cancel() } }
            }
            .onAppear { if people.isEmpty, let id = model.me?.user.id { people = [id] } }
        }
    }

    /// In the same order as everywhere else: me first, then clients.
    private var order: [String] { (model.me?.people ?? []).map(\.id).filter { people.contains($0) } }

    private func personRow(_ p: Person, me: Me) -> some View {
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
}
