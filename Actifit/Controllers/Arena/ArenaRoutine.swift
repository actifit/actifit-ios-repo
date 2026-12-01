//
//  ArenaRoutine.swift
//  Actifit
//
//  Routine (check-in) Arena challenges, such as the 14-Day Mobility Challenge: the routine
//  content and the rules for days, streaks, check-ins and ranking. Ported from Android's
//  ArenaRoutine.java / ArenaLogic.java (PR #162) and the web's utils/arenaRoutine.js, so all
//  three apps agree. Foundation only, so ActifitTests/ArenaRoutineTests.swift covers it.
//
//  Every date here is a UTC day ("YYYY-MM-DD"), whatever the phone's time zone: the backend
//  counts one check-in per UTC day.
//

import Foundation

struct ArenaRoutine {

    struct Move {
        let key: String
        let name: String
        let focus: String
        let reps: String
        let cues: [String]
    }

    let minutes: Int
    let safety: String
    let moves: [Move]

    /// The 14-Day Mobility routine, word for word from the web (MOBILITY_ROUTINE). English only
    /// for now; translating it is Trello #199.
    static let mobility = ArenaRoutine(
        minutes: 6,
        safety: "Stay in a comfortable range. Stop if anything pinches in the hip.",
        moves: [
            Move(key: "couch-knee-drop", name: "Couch knee drop", focus: "Hip flexors", reps: "20 each side", cues: [
                "Sit on the couch with one leg folded on the seat beside you",
                "Lower that knee to the floor into a half-kneel, then come back up",
                "Put a cushion under the knee if the floor is hard"]),
            Move(key: "figure4-hip-thrust", name: "Figure-4 hip thrust", focus: "Glutes and outer hip", reps: "20 each side", cues: [
                "Hands on the seat behind you, one ankle resting on the other knee",
                "Keep the ankle on the knee the whole time",
                "Dip your hips low in front of the couch, then thrust them up and forward"]),
            Move(key: "seated-windshield-wipers", name: "Seated windshield wipers", focus: "Hip rotation", reps: "15 reps", cues: [
                "Sit on the couch edge, feet planted wide",
                "Lean back slightly, hands on the seat behind you",
                "Let both knees sway to one side, then the other"]),
            Move(key: "couch-hip-lift", name: "Couch hip lift", focus: "Glutes", reps: "10 reps", cues: [
                "Sit on the floor in front of the couch, hands on the seat behind you",
                "Press through your heels and lift your hips",
                "Lower slowly and repeat"]),
            Move(key: "tabletop-kicks", name: "Tabletop kicks", focus: "Hip control", reps: "8 each side", cues: [
                "Hands on the seat behind you, hips lifted forward into a tabletop",
                "Drive one knee up, then kick that leg straight forward",
                "Pull it back, plant the foot, and switch sides"])
        ])

    /// The routine for a challenge's metric; nil for every non-routine challenge.
    static func forMetric(_ metric: String) -> ArenaRoutine? {
        return ArenaLogic.isRoutine(metric) ? mobility : nil
    }

    /// Minutes left from move `index` on (at least 1), for the player's "≈ 4 min left".
    func minutesLeft(from index: Int) -> Int {
        guard !moves.isEmpty else { return 0 }
        let rest = Double(minutes * (moves.count - index)) / Double(moves.count)
        return max(1, Int(rest.rounded()))
    }
}

extension ArenaLogic {

    static let metricRoutine = "routine_completion"
    /// Today's routine check-in op. Never stored in ArenaPendingStore.
    static let opCheckin = "checkin"
    static let checkinPollInterval: TimeInterval = 3
    static let checkinPollLimit: TimeInterval = 60
    private static let day: TimeInterval = 86400
    private static let maxDays = 366

    enum DayState { case done, today, missed, future }

    /// One calendar cell: 1-based day number, its UTC date and its state.
    struct DayCell: Equatable {
        let n: Int
        let day: String
        let state: DayState
    }

    /// The signed `actifit_arena` operation's json, written the same way every time.
    static func opJson(_ op: String, challengeId: String) -> String {
        return "{\"op\":" + HiveJSON.string(op) + ",\"v\":1,\"challenge_id\":" + HiveJSON.string(challengeId) + "}"
    }

    static func isRoutine(_ metric: String?) -> Bool {
        return metric == metricRoutine
    }

    private static let utcFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// UTC date key (YYYY-MM-DD) for an instant.
    static func utcDay(_ date: Date) -> String {
        return utcFormatter.string(from: date)
    }

    /// 00:00 UTC of the day `date` falls in.
    static func utcDayStart(_ date: Date) -> Date {
        return Date(timeIntervalSince1970: (date.timeIntervalSince1970 / day).rounded(.down) * day)
    }

    /// The next 00:00 UTC after `date`, when the daily check-in resets.
    static func nextUTCMidnight(after date: Date) -> Date {
        return utcDayStart(date).addingTimeInterval(day)
    }

    /// One cell per UTC day of the window: done / today / missed / future. A completed today is
    /// done. Empty for a missing or inverted window; capped at a year of days.
    static func dayCells(start: Date?, end: Date?, done: [String], now: Date) -> [DayCell] {
        guard let start = start, let end = end, end > start else { return [] }
        let set = Set(done)
        let today = utcDay(now)
        var cells: [DayCell] = []
        var t = utcDayStart(start)
        var n = 1
        while t < end && n <= maxDays {
            let d = utcDay(t)
            let state: DayState
            if set.contains(d) { state = .done }
            else if d == today { state = .today }
            else if d < today { state = .missed }
            else { state = .future }
            cells.append(DayCell(n: n, day: d, state: state))
            t = t.addingTimeInterval(day)
            n += 1
        }
        return cells
    }

    /// 1-based index of today in the window; 0 before it starts; the last day after it ends.
    static func dayIndex(start: Date?, end: Date?, now: Date) -> Int {
        let cells = dayCells(start: start, end: end, done: [], now: now)
        guard let first = cells.first else { return 0 }
        let today = utcDay(now)
        if today < first.day { return 0 }
        return cells.first(where: { $0.day == today })?.n ?? cells.count
    }

    /// A check-in signed at `sentAt` is confirmed once the status shows that UTC day (or today).
    /// Matching the send day, not only today, keeps a check-in signed seconds before 00:00 UTC
    /// from reading as "couldn't record" once the poll crosses midnight.
    static func checkinConfirmed(checkedInToday: Bool, completedDays: [String], sentAt: Date) -> Bool {
        return checkedInToday || completedDays.contains(utcDay(sentAt))
    }

    /// Days still to do: the rest of the window, plus today while it is not done.
    static func daysLeft(_ cells: [DayCell]) -> Int {
        return cells.filter { $0.state == .today || $0.state == .future }.count
    }

    /// Derived from the day list, never from a stored flag, so it resets at 00:00 UTC.
    static func checkedInToday(_ done: [String], now: Date) -> Bool {
        return done.contains(utcDay(now))
    }

    /// Consecutive completed days ending today, or ending yesterday while today is still open
    /// (the streak stays alive until the day ends).
    static func currentStreak(_ done: [String], at now: Date) -> Int {
        guard !done.isEmpty else { return 0 }
        let set = Set(done)
        var t = utcDayStart(now)
        if !set.contains(utcDay(t)) { t = t.addingTimeInterval(-day) }
        var n = 0
        while set.contains(utcDay(t)) {
            n += 1
            t = t.addingTimeInterval(-day)
        }
        return n
    }

    /// Streaks are measured at min(now, window end) so a finished round keeps them.
    static func streakClock(end: Date?, now: Date) -> Date {
        guard let end = end else { return now }
        return min(now, end.addingTimeInterval(-0.001))
    }

    /// Competition ranks where ties share a rank (1, 1, 3), in input order. One sort, then a
    /// lookup per score: O(n log n).
    static func sharedRanks(_ scores: [Double]) -> [Int] {
        var rankOf: [Double: Int] = [:]
        for (i, s) in scores.sorted(by: >).enumerated() where rankOf[s] == nil {
            rankOf[s] = i + 1
        }
        return scores.map { rankOf[$0] ?? 0 }
    }

    /// Check-ins count only inside [start, end) of a live (open/active) challenge.
    static func checkinOpen(state: String?, start: Date?, end: Date?, now: Date) -> Bool {
        guard isJoinable(state), let start = start, let end = end, end > start else { return false }
        return now >= start && now < end
    }

    /// "mobility_14d" becomes "Mobility 14".
    static func badgeLabel(_ badge: String) -> String {
        let s = badge.replacingOccurrences(of: "_?(\\d+)d$", with: " $1", options: .regularExpression)
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces)
        guard let first = s.first else { return s }
        return first.uppercased() + s.dropFirst()
    }
}
