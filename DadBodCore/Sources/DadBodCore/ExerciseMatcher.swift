import Foundation

/// Works out which exercise someone means from a name typed into a workout.
///
/// - `exact`: the same exercise, ignoring case, punctuation, spaces, plurals and sets/reps
///   ("glute bridges" is Glute Bridge, "pushups" is Push-Up, "rdl 3x10" is RDL by its nickname).
/// - `close`: exercises near enough to ask about before adding a new one
///   ("glute thrusters" is close to Glute Bridge and Hip Thrust; "romainian deadlift" to Romanian Deadlift).
/// - `suggestions`: what to show while typing.
public enum ExerciseMatcher {
    /// The server's key for a name (its `normalize`): lowercase, no punctuation, plural "s" dropped
    /// from each word, sets and reps left out. Nicknames come from the server in this form.
    public static func key(_ text: String) -> String {
        var s = text.lowercased()
        s = s.replacingOccurrences(of: #"\(.*?\)"#, with: " ", options: .regularExpression)
        // 3x10, 3 x 8-10, 4×12
        s = s.replacingOccurrences(of: #"\b\d+\s*[x×]\s*\d+(\s*-\s*\d+)?\b"#, with: " ", options: .regularExpression)
        // 30s, 45 sec, 1 min, x10, 10 reps, @135
        s = s.replacingOccurrences(of: #"(\b\d+\s*(s|sec|secs|seconds|min|mins|minutes|reps?)\b|\bx\s*\d+\b|@\s*\d+)"#, with: " ",
                                   options: .regularExpression)
        s = s.replacingOccurrences(of: #"['’`]"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[^a-z0-9]+"#, with: " ", options: .regularExpression)
        return s.split(separator: " ").map { w in
            w.count >= 3 && w.hasSuffix("s") && !w.hasSuffix("ss") && w != "abs" ? String(w.dropLast()) : String(w)
        }.joined(separator: " ")
    }

    /// The exercise this name already is, by name or nickname.
    public static func exact(_ typed: String, in list: [ExerciseListing]) -> ExerciseListing? {
        let k = key(typed)
        guard !k.isEmpty else { return nil }
        let squashed = k.replacingOccurrences(of: " ", with: "")
        func same(_ text: String) -> Bool {
            let t = key(text)
            return t == k || t.replacingOccurrences(of: " ", with: "") == squashed
        }
        return list.first(where: { same($0.name) }) ?? list.first(where: { $0.aliases.contains(where: same) })
    }

    /// Up to `limit` exercises close enough to ask "is it one of these?", closest first.
    public static func close(to typed: String, in list: [ExerciseListing], limit: Int = 3) -> [ExerciseListing] {
        let words = contentWords(typed)
        guard !words.isEmpty else { return [] }
        let names = list.map { contentWords($0.name) }
        let n = Double(max(list.count, 1))
        // Words in lots of names ("leg", "single", "db") count for less than rare ones ("thrust").
        var df: [String: Int] = [:]
        for ws in names { for word in Set(ws) { df[word, default: 0] += 1 } }
        func w(_ word: String) -> Double { log(1 + n / Double(1 + df[word, default: 0])) }
        let typedKey = key(typed).replacingOccurrences(of: " ", with: "")

        let scored: [(ExerciseListing, Double)] = list.indices.compactMap { (i: Int) -> (ExerciseListing, Double)? in
            let ex = list[i]
            var best = 0.0
            for other in [names[i]] + ex.aliases.map({ contentWords($0) }) where !other.isEmpty {
                let found = words.filter { a in other.contains { alike(a, $0) } }
                let covered = other.filter { b in words.contains { alike($0, b) } }
                let recall = found.map(w).reduce(0, +) / words.map(w).reduce(0, +)
                let precision = covered.map(w).reduce(0, +) / other.map(w).reduce(0, +)
                let f1 = recall + precision > 0 ? 2 * recall * precision / (recall + precision) : 0
                best = max(best, f1)
            }
            // Spelled differently as a whole ("pushup" / "push up", "bulgarian split squat" typos).
            best = max(best, dice(typedKey, key(ex.name).replacingOccurrences(of: " ", with: "")))
            if best < 0.4 { return nil }
            return (ex, best)
        }
        return scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.uses > $1.0.uses }.prefix(limit).map { $0.0 }
    }

    /// While typing: names that contain every word typed (starting with it first, then the most used),
    /// then close ones.
    public static func suggestions(for typed: String, in list: [ExerciseListing], limit: Int = 5) -> [ExerciseListing] {
        let q = typed.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        let lower = q.lowercased()
        let containing = list.filter { $0.matches(q) }.sorted { a, b in
            let pa = a.name.lowercased().hasPrefix(lower), pb = b.name.lowercased().hasPrefix(lower)
            if pa != pb { return pa }
            return a.uses != b.uses ? a.uses > b.uses : a.name < b.name
        }
        var out = Array(containing.prefix(limit))
        if out.count < limit {
            for ex in close(to: q, in: list, limit: limit) where !out.contains(where: { $0.id == ex.id }) && out.count < limit {
                out.append(ex)
            }
        }
        return out
    }

    // MARK: - Pieces

    private static let filler: Set<String> = ["a", "an", "the", "and", "of", "on", "in", "to", "with", "or", "for"]

    /// The words that say what the exercise is, each cut to a stem ("presses" -> "press").
    static func contentWords(_ text: String) -> [String] {
        key(text).split(separator: " ").map(String.init).filter { !filler.contains($0) && !$0.allSatisfy(\.isNumber) }.map(stem)
    }

    static func stem(_ w: String) -> String {
        // After the plural "s" is gone: "presse" -> "press", "crunche" -> "crunch".
        w.count >= 4 && ["sse", "she", "che", "xe"].contains(where: { w.hasSuffix($0) }) ? String(w.dropLast()) : w
    }

    /// The same word give or take an ending or a typo: "thrust"/"thruster", "romanian"/"romainian".
    static func alike(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let (short, long) = a.count <= b.count ? (a, b) : (b, a)
        if short.count >= 4 && long.hasPrefix(short) { return true }
        if short.count >= 5 { return distance(a, b) <= (short.count >= 8 ? 2 : 1) }
        return false
    }

    /// Levenshtein distance.
    static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var prev = Array(0...y.count)
        for i in 1...x.count {
            var cur = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[y.count]
    }

    /// How alike two strings are by their letter pairs, 0...1.
    static func dice(_ a: String, _ b: String) -> Double {
        func pairs(_ s: String) -> [String: Int] {
            let c = Array(s)
            guard c.count >= 2 else { return [:] }
            var out: [String: Int] = [:]
            for i in 0..<(c.count - 1) { out[String(c[i...i + 1]), default: 0] += 1 }
            return out
        }
        let pa = pairs(a), pb = pairs(b)
        let total = pa.values.reduce(0, +) + pb.values.reduce(0, +)
        guard total > 0 else { return 0 }
        let shared = pa.reduce(0) { $0 + min($1.value, pb[$1.key] ?? 0) }
        return 2 * Double(shared) / Double(total)
    }
}
