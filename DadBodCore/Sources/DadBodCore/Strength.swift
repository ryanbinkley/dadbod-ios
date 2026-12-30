import Foundation

/// Strength math and number formatting. Matches server/src/strength.ts.
public enum Strength {
    /// Sets above this many reps don't count toward the estimate: the formula gets unreliable.
    public static let e1rmMaxReps = 12

    /// Estimated one-rep max (Epley): weight × (1 + reps ÷ 30). A single is its own weight.
    public static func estimatedOneRepMax(weight: Double?, reps: Int?) -> Double? {
        guard let weight, weight > 0, let reps, reps > 0, reps <= e1rmMaxReps else { return nil }
        if reps == 1 { return weight }
        return (weight * (1 + Double(reps) / 30) * 10).rounded() / 10
    }

    /// Best estimate among sets.
    public static func bestEstimate(_ sets: [SetEntry]) -> Double? {
        sets.filter(\.done).compactMap { estimatedOneRepMax(weight: $0.weight, reps: $0.reps) }.max()
    }

    /// Weights to offer as one-tap choices for the next set, lightest first:
    /// the last weight used, the current max and steps of 5 lb around them.
    public static func quickWeights(current: Double?, lastTime: Double?, max: Double?, step: Double = 5) -> [Double] {
        var picks = Set<Double>()
        let anchor = current ?? lastTime ?? max
        if let anchor, anchor > 0 {
            for d in [-2.0, -1, 0, 1, 2] { picks.insert(anchor + d * step) }
        }
        if let lastTime, lastTime > 0 { picks.insert(lastTime) }
        if let max, max > 0 { picks.insert(max); picks.insert(max + step) }
        return picks.filter { $0 > 0 }.sorted()
    }

    /// Reps to offer as one-tap choices for a set, fewest first: a couple either side of the reps
    /// it has (else last time's, else 10), and last time's.
    public static func quickReps(current: Int?, lastTime: Int?) -> [Int] {
        let anchor = current ?? lastTime ?? 10
        let low = Swift.max(1, anchor - 2)
        var picks = Set(low...(low + 4))
        if let lastTime, lastTime > 0 { picks.insert(lastTime) }
        return picks.sorted()
    }

    /// A set counts as done once it has a number in it, typed in or filled in from last time;
    /// a set left empty isn't (and is dropped when the workout is logged). Not for warm-ups
    /// that are just ticked off: those have no numbers.
    public static func settled(_ sets: [SetEntry]) -> [SetEntry] {
        sets.map { var s = $0; s.done = s.hasNumber; return s }
    }

    /// A number typed into one set carries down to the later sets that still had the number it
    /// replaced, so changing the first set changes the rest; a later set that was different
    /// keeps its own number.
    public static func carryDown(_ sets: [SetEntry], from i: Int, old: SetEntry) -> [SetEntry] {
        guard sets.indices.contains(i) else { return sets }
        let new = sets[i]
        var next = sets
        for j in next.indices where j > i {
            if old.weight != new.weight, next[j].weight == old.weight { next[j].weight = new.weight }
            if old.reps != new.reps, next[j].reps == old.reps { next[j].reps = new.reps }
            if old.seconds != new.seconds, next[j].seconds == old.seconds { next[j].seconds = new.seconds }
        }
        return next
    }

    /// The number box after this one in an exercise's sets: reps after weight, then the next
    /// set's first box; nil after the last box of the last set.
    public static func nextBox(set: Int, box: Int, of count: Int, kind: ExerciseKind) -> (set: Int, box: Int)? {
        let boxes = kind.numberBoxes
        if box + 1 < boxes { return (set, box + 1) }
        if boxes > 0, set + 1 < count { return (set + 1, 0) }
        return nil
    }

    /// The set to pre-fill when "Add set" is tapped: a copy of this workout's last set, else the
    /// matching set from last time, else the first set from last time.
    public static func nextSet(current: [SetEntry], lastTime: [SetEntry]?) -> SetEntry {
        if let last = current.last {
            return SetEntry(setNo: current.count + 1, weight: last.weight, reps: last.reps, seconds: last.seconds, done: true)
        }
        if let lastTime, !lastTime.isEmpty {
            let match = lastTime[min(current.count, lastTime.count - 1)]
            return SetEntry(setNo: current.count + 1, weight: match.weight, reps: match.reps, seconds: match.seconds, done: true)
        }
        return SetEntry(setNo: current.count + 1, done: true)
    }

    /// The sets an exercise opens with, ready to fill in and not yet ticked: last time's sets if
    /// there were any, else what the workout said ("3x10" is three sets of 10, "3x30s" three of
    /// 30 seconds, "45s" one), else one empty set. Warm-ups that are just ticked off get none.
    public static func plannedSets(lastTime: [SetEntry]?, prescription: String?, kind: ExerciseKind) -> [SetEntry] {
        if kind == .checkoff { return [] }
        if let lastTime, !lastTime.isEmpty {
            return lastTime.enumerated().map { i, s in
                SetEntry(setNo: i + 1, weight: kind == .weight ? s.weight : nil,
                         reps: kind == .timed ? nil : s.reps, seconds: kind == .timed ? s.seconds : nil, done: false)
            }
        }
        let p = (prescription ?? "").lowercased()
        var count = 1
        var amount: Int?
        var isTime = false
        if let m = p.firstMatch(of: #/(\d+)\s*[x×]\s*(\d+)\s*(s\b|sec|min)?/#) {
            count = Int(m.1) ?? 1
            amount = Int(m.2)
            if let unit = m.3 { isTime = true; if unit == "min", let a = amount { amount = a * 60 } }
        } else if let m = p.firstMatch(of: #/(\d+)\s*(s\b|sec|min)/#) {
            amount = Int(m.1)
            isTime = true
            if m.2 == "min", let a = amount { amount = a * 60 }
        } else if let m = p.firstMatch(of: #/(\d+)\s*sets?/#) {
            count = Int(m.1) ?? 1
        }
        count = min(max(count, 1), 10)
        return (1...count).map { n in
            switch kind {
            case .timed: SetEntry(setNo: n, seconds: amount, done: false)
            default: SetEntry(setNo: n, reps: isTime ? nil : amount, done: false)
            }
        }
    }

    /// True if any set beats the previous best estimate (or max reps or time for exercises without weight).
    public static func isNewBest(kind: ExerciseKind, sets: [SetEntry], before: PersonSets) -> Bool {
        let done = sets.filter(\.done)
        switch kind {
        case .weight:
            guard let now = bestEstimate(done) else { return false }
            guard let then = before.bestE1rm else { return before.lastTime != nil }
            return now > then
        case .bodyweight:
            guard let now = done.compactMap(\.reps).max(), let then = before.bestReps else { return false }
            return now > then
        case .timed:
            guard let now = done.compactMap(\.seconds).max(), let then = before.bestSeconds else { return false }
            return now > then
        case .checkoff:
            return false
        }
    }

    // MARK: - Formatting

    /// 135 -> "135", 132.5 -> "132.5".
    public static func pounds(_ w: Double) -> String {
        w.rounded() == w ? String(Int(w)) : String(format: "%.1f", w)
    }

    /// 45 -> "45s", 90 -> "1:30".
    public static func duration(_ s: Int) -> String {
        s < 60 ? "\(s)s" : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// One set in a few characters: "135×10", "×12", "45s".
    public static func describe(_ set: SetEntry, kind: ExerciseKind) -> String {
        switch kind {
        case .weight:
            let w = set.weight.map(pounds) ?? "–"
            return set.reps.map { "\(w)×\($0)" } ?? w
        case .bodyweight:
            return set.reps.map { "×\($0)" } ?? "–"
        case .timed:
            return set.seconds.map(duration) ?? "–"
        case .checkoff:
            return "✓"
        }
    }

    /// A list of sets, squashing repeats: "135×10, 155×8 ×2".
    public static func describe(_ sets: [SetEntry], kind: ExerciseKind) -> String {
        if kind == .checkoff { return sets.isEmpty ? "" : "Done" }
        var parts: [(String, Int)] = []
        for s in sets {
            let d = describe(s, kind: kind)
            if let last = parts.last, last.0 == d { parts[parts.count - 1].1 += 1 } else { parts.append((d, 1)) }
        }
        return parts.map { $0.1 > 1 ? "\($0.0) ×\($0.1)" : $0.0 }.joined(separator: ", ")
    }
}

/// Dates as the server stores them (YYYY-MM-DD, the lifter's own day).
public enum Day {
    static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    public static func string(_ date: Date, timeZone: TimeZone = .current) -> String {
        let f = formatter.copy() as! DateFormatter
        f.timeZone = timeZone
        return f.string(from: date)
    }

    public static func date(_ s: String, timeZone: TimeZone = .current) -> Date? {
        let f = formatter.copy() as! DateFormatter
        f.timeZone = timeZone
        return f.date(from: s)
    }

    /// "Today", "Yesterday", "Tue Dec 3", or with the year when it isn't this year.
    public static func friendly(_ s: String, today: Date = Date(), timeZone: TimeZone = .current) -> String {
        guard let d = date(s, timeZone: timeZone) else { return s }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        if cal.isDate(d, inSameDayAs: today) { return "Today" }
        if let y = cal.date(byAdding: .day, value: -1, to: today), cal.isDate(d, inSameDayAs: y) { return "Yesterday" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.timeZone = timeZone
        f.dateFormat = cal.component(.year, from: d) == cal.component(.year, from: today) ? "EEE MMM d" : "MMM d, yyyy"
        return f.string(from: d)
    }
}
