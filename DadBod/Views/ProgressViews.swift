import Charts
import DadBodCore
import SwiftUI

/// Every exercise's best numbers, biggest gains first to catch the eye.
struct ProgressTab: View {
    @Environment(AppModel.self) private var model
    @State private var entries: [ProgressEntry] = []
    @State private var personId: String?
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
                }
                ForEach(entries) { e in
                    NavigationLink(value: Route.exercise(userId: person, exerciseId: e.exercise.id, name: e.exercise.name)) {
                        ProgressRow(entry: e)
                    }
                }
            }
            .navigationTitle("Progress")
            .refreshable { await load() }
            .task(id: "\(person)|\(model.changes)") { await load() }
            .dadbodDestinations()
            .errorAlert($error)
        }
    }

    private func load() async {
        guard !person.isEmpty else { return }
        do { entries = try await model.backend.progress(userId: person); loaded = true }
        catch { self.error = model.handle(error) }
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
