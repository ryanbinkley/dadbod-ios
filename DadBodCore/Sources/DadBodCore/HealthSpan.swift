import Foundation

/// When a logged workout started and ended, for Apple Health: from Start workout to Log it.
public enum HealthSpan {
    /// The longest a workout is taken to be. One left open longer (started one day, logged the
    /// next) doesn't have the workout's own times, so it isn't sent.
    public static let longest: TimeInterval = 4 * 60 * 60

    /// Nil without both times, or if it's under a minute or longer than `longest`.
    public static func of(startedAt: String?, finishedAt: String?) -> (start: Date, end: Date)? {
        guard let start = startedAt.flatMap(date), let end = finishedAt.flatMap(date) else { return nil }
        let length = end.timeIntervalSince(start)
        guard length >= 60, length <= longest else { return nil }
        return (start, end)
    }

    /// The server's times: "2026-12-30T18:16:27.483Z", with or without the fraction of a second.
    static func date(_ text: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: text) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: text)
    }
}
