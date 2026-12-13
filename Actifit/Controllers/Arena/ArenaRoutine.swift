//
//  ArenaRoutine.swift
//  Actifit
//
//  Routine (check-in) Arena challenges, such as the 14-Day Mobility Challenge and the weekly
//  Hold Strong series: the routine content and the rules for days, sessions, streaks,
//  check-ins and ranking. Ported from Android's ArenaRoutine.java / ArenaLogic.java (PR #162)
//  and the web's utils/arenaRoutine.js, so all three apps agree. Foundation only, so
//  ActifitTests/ArenaRoutineTests.swift covers it.
//
//  A challenge names its content with `routine_id`, served by GET arena/routines/:id
//  (ArenaRoutineDoc in ArenaModels.swift parses it). Challenges without one use the bundled Mobility routine.
//
//  Every date here is a UTC day ("YYYY-MM-DD"), whatever the phone's time zone: the backend
//  counts one check-in per UTC day.
//

import Foundation

struct ArenaRoutine {

    /// How much of a move: "20 each side", "15 reps", or a timed hold such as 3 × 30 s.
    struct Dose: Equatable {
        enum Kind: String { case reps, hold }
        var kind: Kind
        /// Reps, or seconds for a hold.
        var value: Int
        var perSide = false
        var sets = 1
        /// Rest between sets, in seconds.
        var restSeconds = 0
    }

    struct Move {
        let key: String
        let name: String
        let focus: String
        let dose: Dose
        let cues: [String]
        /// Served routines name their art; nil means the bundled "arena_loop_<key>" asset.
        var loopURL: URL? = nil
        /// A lighter loop for the small thumbnails in the move list.
        var loopSmallURL: URL? = nil
    }

    let minutes: Int
    let safety: String
    let moves: [Move]
    /// The English base text (no full translation): shown left to right in any app language.
    var english = true
    /// The served routine's title in the language shown ("" for the bundled routine), for the
    /// check-in share.
    var title = ""

    /// The 14-Day Mobility routine, word for word from the web (MOBILITY_ROUTINE). English only
    /// for now; translating it is Trello #199. Also the fallback for a challenge without a
    /// routine_id, and for mobility_v1 when it can't be fetched.
    static let mobility = ArenaRoutine(
        minutes: 6,
        safety: "Stay in a comfortable range. Stop if anything pinches in the hip.",
        moves: [
            Move(key: "couch-knee-drop", name: "Couch knee drop", focus: "Hip flexors",
                 dose: Dose(kind: .reps, value: 20, perSide: true), cues: [
                "Sit on the couch with one leg folded on the seat beside you",
                "Lower that knee to the floor into a half-kneel, then come back up",
                "Put a cushion under the knee if the floor is hard"]),
            Move(key: "figure4-hip-thrust", name: "Figure-4 hip thrust", focus: "Glutes and outer hip",
                 dose: Dose(kind: .reps, value: 20, perSide: true), cues: [
                "Hands on the seat behind you, one ankle resting on the other knee",
                "Keep the ankle on the knee the whole time",
                "Dip your hips low in front of the couch, then thrust them up and forward"]),
            Move(key: "seated-windshield-wipers", name: "Seated windshield wipers", focus: "Hip rotation",
                 dose: Dose(kind: .reps, value: 15), cues: [
                "Sit on the couch edge, feet planted wide",
                "Lean back slightly, hands on the seat behind you",
                "Let both knees sway to one side, then the other"]),
            Move(key: "couch-hip-lift", name: "Couch hip lift", focus: "Glutes",
                 dose: Dose(kind: .reps, value: 10), cues: [
                "Sit on the floor in front of the couch, hands on the seat behind you",
                "Press through your heels and lift your hips",
                "Lower slowly and repeat"]),
            Move(key: "tabletop-kicks", name: "Tabletop kicks", focus: "Hip control",
                 dose: Dose(kind: .reps, value: 8, perSide: true), cues: [
                "Hands on the seat behind you, hips lifted forward into a tabletop",
                "Drive one knee up, then kick that leg straight forward",
                "Pull it back, plant the foot, and switch sides"])
        ])

    /// The routine id whose bundled copy is `mobility`.
    static let mobilityId = "mobility_v1"

    /// The bundled routine for a challenge that has no served one: Mobility for a routine
    /// challenge without a routine_id (or naming mobility_v1), nil otherwise. A challenge naming
    /// any other routine must wait for that content: showing Mobility moves for it would be wrong.
    static func bundled(metric: String, routineId: String) -> ArenaRoutine? {
        guard ArenaLogic.isRoutine(metric), routineId.isEmpty || routineId == mobilityId else { return nil }
        return mobility
    }

    /// Minutes left from move `index` on (at least 1), for the player's "≈ 4 min left".
    func minutesLeft(from index: Int) -> Int {
        guard !moves.isEmpty else { return 0 }
        let rest = Double(minutes * (moves.count - index)) / Double(moves.count)
        return max(1, Int(rest.rounded()))
    }
}

/// The steps of a timed hold: each set (both sides when per_side), a short switch between
/// sides, and the rest between sets. Pure, so the countdown is a function of elapsed time.
struct ArenaHoldPlan {

    enum Side { case left, right }

    enum Phase: Equatable {
        case hold(set: Int, side: Side?)
        case switchSides
        case rest
    }

    struct Step: Equatable {
        let phase: Phase
        let seconds: Int
    }

    /// Time to change sides between a left and right hold.
    static let switchSeconds = 5

    let steps: [Step]
    let sets: Int

    init(_ dose: ArenaRoutine.Dose) {
        sets = max(1, dose.sets)
        var steps: [Step] = []
        let hold = max(1, dose.value)
        for set in 1...sets {
            if dose.perSide {
                steps.append(Step(phase: .hold(set: set, side: .left), seconds: hold))
                steps.append(Step(phase: .switchSides, seconds: ArenaHoldPlan.switchSeconds))
                steps.append(Step(phase: .hold(set: set, side: .right), seconds: hold))
            } else {
                steps.append(Step(phase: .hold(set: set, side: nil), seconds: hold))
            }
            if set < sets && dose.restSeconds > 0 { steps.append(Step(phase: .rest, seconds: dose.restSeconds)) }
        }
        self.steps = steps
    }

    /// Where the plan is after `elapsed` seconds of running: the step and the whole seconds
    /// left in it (rounded up, so a fresh 30 s hold shows 30), or nil once finished.
    func position(after elapsed: TimeInterval) -> (index: Int, remaining: Int)? {
        var t = max(0, elapsed)
        for (i, s) in steps.enumerated() {
            if t < Double(s.seconds) { return (i, Int((Double(s.seconds) - t).rounded(.up))) }
            t -= Double(s.seconds)
        }
        return nil
    }
}

/// "0:30", "1:05": a hold's seconds left.
enum ArenaHoldClock {
    static func text(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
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

    /// Check-ins on a weekly schedule (e.g. Mon/Wed/Fri), see ArenaSchedule.
    static let metricSessions = "routine_sessions"

    static func isRoutine(_ metric: String?) -> Bool {
        return metric == metricRoutine || metric == metricSessions
    }

    private static let utcCalendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    /// The UTC weekday of `date` as the backend names it ("mon").
    static func utcWeekday(_ date: Date) -> String {
        return ArenaSchedule.weekdays[utcCalendar.component(.weekday, from: date) - 1]
    }

    /// True on a session day; every day is one when there is no schedule.
    static func isSessionDay(_ date: Date, schedule: ArenaSchedule?) -> Bool {
        guard let schedule = schedule else { return true }
        return schedule.days.contains(utcWeekday(date))
    }

    /// The check-in days that count: only scheduled ones (the backend refuses the rest).
    static func sessionDays(_ done: [String], schedule: ArenaSchedule?) -> [String] {
        guard schedule != nil else { return done }
        return done.filter { d in parseDate(d + "T00:00:00Z").map { isSessionDay($0, schedule: schedule) } ?? false }
    }

    /// How long before 00:00 UTC a scheduled session stops taking check-ins. The backend counts
    /// the UTC day of the block a check-in lands in, so one signed in the last seconds of a
    /// session day could land on a rest day and be refused.
    static let sessionCutoff: TimeInterval = 60

    /// The last minute of a session day: no new check-in (see sessionCutoff).
    static func sessionClosing(_ now: Date, schedule: ArenaSchedule?) -> Bool {
        return schedule != nil && nextUTCMidnight(after: now).timeIntervalSince(now) <= sessionCutoff
    }

    /// The first session still to come after today, for "Next session: Wed".
    static func nextSession(_ cells: [DayCell]) -> DayCell? {
        return cells.first { $0.state == .future }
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

    /// One cell per UTC day of the window (per session day, with a schedule): done / today /
    /// missed / future, numbered 1... A completed today is done. Empty for a missing or inverted
    /// window; capped at a year of days. Like the backend, a day counts if it overlaps the window.
    static func dayCells(start: Date?, end: Date?, done: [String], now: Date, schedule: ArenaSchedule? = nil) -> [DayCell] {
        guard let start = start, let end = end, end > start else { return [] }
        let set = Set(done)
        let today = utcDay(now)
        var cells: [DayCell] = []
        var t = utcDayStart(start)
        var i = 0
        while t < end && i < maxDays {
            i += 1
            defer { t = t.addingTimeInterval(day) }
            guard isSessionDay(t, schedule: schedule) else { continue }
            let d = utcDay(t)
            let state: DayState
            if set.contains(d) { state = .done }
            else if d == today { state = .today }
            else if d < today { state = .missed }
            else { state = .future }
            cells.append(DayCell(n: cells.count + 1, day: d, state: state))
        }
        return cells
    }

    /// 1-based index of today in the window; 0 before it starts; the last day after it ends.
    /// With a schedule: the session today is, or the last one before it (0 before the first).
    static func dayIndex(start: Date?, end: Date?, now: Date, schedule: ArenaSchedule? = nil) -> Int {
        let cells = dayCells(start: start, end: end, done: [], now: now, schedule: schedule)
        let today = utcDay(now)
        return cells.last(where: { $0.day <= today })?.n ?? 0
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
    /// (the streak stays alive until the day ends). With a schedule, consecutive completed
    /// sessions: the days in between don't count either way (Mon, Wed, Fri, Mon is 4), and the
    /// streak stays alive until the next session day ends.
    static func currentStreak(_ done: [String], at now: Date, schedule: ArenaSchedule? = nil) -> Int {
        guard !done.isEmpty else { return 0 }
        let set = Set(done)
        var t = utcDayStart(now)
        // Today may still be checked in, so a not-done today doesn't break the streak.
        if !set.contains(utcDay(t)) { t = t.addingTimeInterval(-day) }
        var n = 0
        // A week of rest days at most between two sessions; the cap only guards the loop.
        for _ in 0..<(maxDays * 2) {
            if !isSessionDay(t, schedule: schedule) {
                t = t.addingTimeInterval(-day)
                continue
            }
            guard set.contains(utcDay(t)) else { break }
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

    /// Check-ins count only inside [start, end) of a live (open/active) challenge, and only on
    /// a session day when it has a schedule.
    static func checkinOpen(state: String?, start: Date?, end: Date?, now: Date, schedule: ArenaSchedule? = nil) -> Bool {
        guard isJoinable(state), let start = start, let end = end, end > start else { return false }
        return now >= start && now < end && isSessionDay(now, schedule: schedule) && !sessionClosing(now, schedule: schedule)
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
