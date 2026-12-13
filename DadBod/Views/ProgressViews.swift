import Charts
import DadBodCore
import SwiftUI

/// Every exercise's best numbers: search, group by body part, movement and so on, and sort.
struct ProgressTab: View {
    enum Sort: String, CaseIterable, Identifiable {
        case recent, gain, days, name
        var id: String { rawValue }
        var title: String {
            switch self {
            case .recent: "Recently done"
            case .gain: "Biggest gain (90 days)"
            case .days: "Most workouts"
            case .name: "A to Z"
            }
        }
    }

    @Environment(AppModel.self) private var model
    @AppStorage("progress.grouping") private var grouping: ExerciseGrouping = .bodyPart
    @AppStorage("progress.sort") private var sort: Sort = .recent
    @State private var entries: [ProgressEntry] = []
    /// Tags and nicknames, from the exercise list.
    @State private var listings: [String: ExerciseListing] = [:]
    @State private var personId: String?
    @State private var search = ""
    @State private var only: String?
    @State private var loaded = false
    @State private var error: String?

    private var person: String { personId ?? model.me?.user.id ?? "" }

    var body: some View {
        NavigationStack {
            List {
                if let me = model.me, me.isTrainer {
                    Section {
                        PersonChips(me: me, selection: Binding(get: { person }, set: { personId = $0 }))
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                if loaded && entries.isEmpty {
                    Text("Log a workout and your lifts show up here: max weight, estimated 1-rep max and how they're trending.")
                        .foregroundStyle(.secondary)
                } else if !entries.isEmpty {
                    GroupChips(grouping: grouping, only: $only, total: entries.count)
                    if filtered.isEmpty {
                        Text(search.isEmpty ? "Nothing logged in this group yet." : "No lift matches “\(search)”.")
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(sections, id: \.key) { section in
                    Section {
                        ForEach(section.items) { e in
                            NavigationLink(value: Route.exercise(userId: person, exerciseId: e.exercise.id, name: e.exercise.name)) {
                                ProgressRow(entry: e)
                            }
                        }
                    } header: {
                        if grouping != .none { ScoreboardHeader(title: "\(section.title) · \(section.items.count)") }
                    }
                }
            }
            .navigationTitle("Progress")
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search lifts and nicknames")
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker("Group by", selection: $grouping) {
                            ForEach(ExerciseGrouping.allCases) { g in Text(g.title).tag(g) }
                        }
                        Picker("Sort", selection: $sort) {
                            ForEach(Sort.allCases) { s in Text(s.title).tag(s) }
                        }
                    } label: {
                        Label("Group and sort", systemImage: "line.3.horizontal.decrease.circle")
                    }
                }
            }
            .onChange(of: grouping) { only = nil }
            .refreshable { await load() }
            .task(id: "\(person)|\(model.changes)") { await load() }
            .dadbodDestinations()
            .errorAlert($error)
        }
    }

    private func value(of e: ProgressEntry) -> String {
        grouping.value(kind: e.exercise.kind, tags: listings[e.exercise.id]?.tags)
    }

    private var filtered: [ProgressEntry] {
        entries.filter { e in
            let found = listings[e.exercise.id]?.matches(search)
                ?? ExerciseListing(id: e.exercise.id, name: e.exercise.name, kind: e.exercise.kind, tags: ExerciseTags()).matches(search)
            return found && (only == nil || value(of: e) == only)
        }
    }

    private var sections: [ExerciseGrouping.Section<ProgressEntry>] {
        grouping.sections(sorted(filtered)) { value(of: $0) }
    }

    private func sorted(_ list: [ProgressEntry]) -> [ProgressEntry] {
        let byName: (ProgressEntry, ProgressEntry) -> Bool = { $0.exercise.name.localizedCaseInsensitiveCompare($1.exercise.name) == .orderedAscending }
        switch sort {
        case .name: return list.sorted(by: byName)
        case .recent: return list.sorted { ($0.lastDate ?? "", $1.exercise.name) > ($1.lastDate ?? "", $0.exercise.name) }
        case .days: return list.sorted { ($0.days, $1.exercise.name) > ($1.days, $0.exercise.name) }
        case .gain:
            // Lifts that went up most first; ones with no change to compare come last.
            return list.sorted { a, b in
                switch (a.e1rmChange, b.e1rmChange) {
                case let (x?, y?): x != y ? x > y : byName(a, b)
                case (.some, nil): true
                case (nil, .some): false
                case (nil, nil): byName(a, b)
                }
            }
        }
    }

    private func load() async {
        guard !person.isEmpty else { return }
        do {
            async let progress = model.backend.progress(userId: person)
            async let list = model.backend.exerciseList()
            entries = try await progress
            // Tags only help sort and search; the list still shows without them.
            if let l = try? await list { listings = Dictionary(l.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
            loaded = true
        } catch { self.error = model.handle(error) }
    }
}

struct ProgressRow: View {
    let entry: ProgressEntry

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.exercise.name).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Sparkline(values: sparkValues)
                .frame(width: 60, height: 26)
            VStack(alignment: .trailing, spacing: 2) {
                Text(headline).font(.title3.weight(.bold).monospacedDigit())
                if let c = entry.e1rmChange, c != 0 {
                    Text("\(c > 0 ? "+" : "")\(Strength.pounds(c)) lb")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(c > 0 ? .green : .orange)
                }
            }
        }
    }

    private var headline: String {
        switch entry.exercise.kind {
        case .weight: entry.bestE1rm.map { Strength.pounds($0) } ?? entry.maxWeight.map { Strength.pounds($0) } ?? "–"
        case .bodyweight: entry.bestReps.map { "\($0)" } ?? "–"
        case .timed: entry.bestSeconds.map(Strength.duration) ?? "–"
        case .checkoff: ""
        }
    }

    private var detail: String {
        switch entry.exercise.kind {
        case .weight:
            let maxW = entry.maxWeight.map { "Max \(Strength.pounds($0))\(entry.maxWeightReps.map { "×\($0)" } ?? "")" } ?? ""
            return [maxW, "est. 1-rep max"].filter { !$0.isEmpty }.joined(separator: " · ")
        case .bodyweight: return "Most reps in a set"
        case .timed: return "Longest set"
        case .checkoff: return ""
        }
    }

    private var sparkValues: [Double] {
        entry.recent.compactMap { p in
            switch entry.exercise.kind {
            case .weight: p.e1rm
            case .bodyweight: p.bestReps.map(Double.init)
            case .timed: p.bestSeconds.map(Double.init)
            case .checkoff: nil
            }
        }
    }
}

struct Sparkline: View {
    let values: [Double]
    var body: some View {
        if values.count > 1 {
            Chart(Array(values.enumerated()), id: \.offset) { pair in
                LineMark(x: .value("i", pair.offset), y: .value("v", pair.element)).interpolationMethod(.monotone)
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartYScale(domain: (values.min()! * 0.97)...(values.max()! * 1.01))
        } else {
            Color.clear
        }
    }
}

/// One exercise over time: the trend chart, bests, and every session.
struct ExerciseProgressView: View {
    let userId: String
    let exerciseId: String
    let name: String
    @Environment(AppModel.self) private var model
    @State private var history: ExerciseHistory?
    @State private var error: String?

    var body: some View {
        List {
            if let h = history {
                Section { chart(h).frame(height: 220).padding(.vertical, 8) }
                Section("Bests") { bests(h) }
                Section("Sessions") {
                    ForEach(h.sessions, id: \.sessionId) { s in
                        NavigationLink(value: Route.session(s.sessionId)) {
                            HStack {
                                Text(Day.friendly(s.date))
                                Spacer()
                                Text(Strength.describe(s.sets, kind: h.exercise.kind))
                                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(name)
        .task {
            do { history = try await model.backend.history(userId: userId, exerciseId: exerciseId) }
            catch { self.error = model.handle(error) }
        }
        .errorAlert($error)
    }

    private struct Point: Identifiable { let id: String; let date: Date; let value: Double }

    private func points(_ h: ExerciseHistory) -> [Point] {
        h.points.compactMap { p in
            let v: Double? = switch h.exercise.kind {
            case .weight: p.e1rm ?? p.topWeight
            case .bodyweight: p.bestReps.map(Double.init)
            case .timed: p.bestSeconds.map(Double.init)
            case .checkoff: nil
            }
            guard let v, let d = Day.date(p.date) else { return nil }
            return Point(id: p.date, date: d, value: v)
        }
    }

    @ViewBuilder
    private func chart(_ h: ExerciseHistory) -> some View {
        let pts = points(h)
        let label = switch h.exercise.kind {
        case .weight: "Estimated 1-rep max (lb)"
        case .bodyweight: "Most reps"
        case .timed: "Longest (seconds)"
        case .checkoff: ""
        }
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            if pts.count < 2 {
                Text("The chart starts after two workouts with this exercise.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let lo = pts.map(\.value).min()!, hi = pts.map(\.value).max()!
                Chart(pts) { p in
                    LineMark(x: .value("Date", p.date), y: .value(label, p.value)).interpolationMethod(.monotone)
                    PointMark(x: .value("Date", p.date), y: .value(label, p.value)).symbolSize(30)
                }
                .chartYScale(domain: (lo - max((hi - lo) * 0.15, 1))...(hi + max((hi - lo) * 0.15, 1)))
            }
        }
    }

    @ViewBuilder
    private func bests(_ h: ExerciseHistory) -> some View {
        let s = h.summary
        switch h.exercise.kind {
        case .weight:
            if let m = s.maxWeight { stat("Max weight", "\(Strength.pounds(m)) lb\(s.maxWeightReps.map { " × \($0)" } ?? "")") }
            if let e = s.bestE1rm { stat("Best est. 1-rep max", "\(Strength.pounds(e)) lb\(s.bestE1rmDate.map { " · \(Day.friendly($0))" } ?? "")") }
            if let then = s.e1rmThen, let e = s.bestE1rm { stat("3 months ago", "\(Strength.pounds(then)) lb (\(e >= then ? "+" : "")\(Strength.pounds(e - then)))") }
        case .bodyweight:
            if let r = s.bestReps { stat("Most reps", "\(r)") }
        case .timed:
            if let t = s.bestSeconds { stat("Longest", Strength.duration(t)) }
        case .checkoff:
            EmptyView()
        }
        stat("Workouts", "\(s.days)")
    }

    private func stat(_ label: String, _ value: String) -> some View {
        HStack { Text(label); Spacer(); Text(value).foregroundStyle(.secondary).monospacedDigit() }
    }
}
