//
//  ArenaModels.swift
//  Actifit
//
//  Arena challenge docs as returned by `arena/challenges` (list) and `arena/challenges/:id`
//  (detail, which also carries participants). Parsed leniently: a missing or new field never
//  breaks a screen. Foundation only, so the parsing is covered by ActifitTests.
//

import Foundation

struct ArenaParticipant {
    var entity = ""
    var state = ""
    /// nil until the challenge is settled.
    var resultRank: Int?
    var rewardAfit: Double = 0
    var earnedBadges: [String] = []
    /// score.verified: the materialized score (days completed on a routine challenge).
    var scoreVerified: Double = 0
    /// Routine challenges only: UTC days with a check-in; nil when the API sent none.
    var completedDays: [String]?

    var isActive: Bool { return state != "left" }
}

/// The viewer's live check-in status on a routine challenge, from
/// `arena/challenges/:id/checkins/:user`.
struct ArenaCheckinStatus {
    var participant = false
    var checkedInToday = false
    var completedDays: [String] = []

    /// nil for an error body or anything that isn't a status.
    init?(json o: [String: Any]) {
        guard o["error"] == nil, o["challenge_id"] != nil || o["completed_days"] != nil else { return nil }
        participant = (o["participant"] as? Bool) ?? false
        checkedInToday = (o["checked_in_today"] as? Bool) ?? false
        completedDays = strings(o["completed_days"])
    }
}

struct ArenaStandingRow {
    var entity = ""
    var rank = 0
    /// Distance-scored challenges are fractional.
    var score: Double = 0
}

/// A badge a user earned, from `arena/badges/:user`.
struct ArenaBadge {
    var name = ""
    var challengeTitle = ""
    /// A badge name is free text chosen by a challenge creator; only official ones are unmarked.
    var official = false
}

/// The weekly session days of a `routine_sessions` challenge, e.g. Mon/Wed/Fri. Check-ins count
/// only on these UTC weekdays.
struct ArenaSchedule: Equatable {
    /// UTC weekday names as the backend writes them: "sun" ... "sat".
    var days: [String]
    /// Scheduled days inside the window, as the challenge states it.
    var sessions: Int

    static let weekdays = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    /// nil unless `days` is a non-empty list of distinct weekday names (the backend's rule).
    init?(json o: [String: Any]?) {
        guard let o = o else { return nil }
        let days = strings(o["days"])
        guard !days.isEmpty, days.count <= 7, Set(days).count == days.count,
              days.allSatisfy(ArenaSchedule.weekdays.contains) else { return nil }
        self.days = days
        sessions = arenaInt(o["sessions"])
    }

    init(days: [String], sessions: Int) {
        self.days = days
        self.sessions = sessions
    }
}

struct ArenaChallenge {
    var id = ""
    var title = ""
    var type = ""
    var state = ""
    /// "official" for Actifit's own challenges; anything else was created by a user.
    var originTier = ""
    /// The series this round belongs to; empty on older docs.
    var parentId = ""
    var art: String?
    var recurrence = ""
    var tagline = ""
    var howItWorks = ""
    var prizeSummary = ""
    var metric = ""
    /// Read from the doc every time; it has already changed between instances.
    var threshold: Double = 0
    var start: Date?
    var end: Date?
    var offeredBadges: [String] = []
    /// The routine content to show (GET arena/routines/:id); empty on older challenges, which
    /// use the bundled Mobility routine.
    var routineId = ""
    /// Only on `routine_sessions` challenges.
    var schedule: ArenaSchedule?

    // Filled from the detail call only.
    var participantCount: Int?
    var serverJoined = false
    var participants: [ArenaParticipant] = []

    init() {}

    init(json o: [String: Any]) {
        id = str(o["id"])
        type = str(o["type"])
        state = str(o["state"])
        originTier = str(o["origin_tier"])
        parentId = str(o["parent_id"])
        title = str(o["title"])
        if title.isEmpty { title = id }
        let rawArt = str(o["art"])
        art = rawArt.isEmpty ? nil : rawArt
        recurrence = str(o["recurrence"])
        tagline = str(o["tagline"])
        howItWorks = str(o["how_it_works"])
        // Older docs may carry a single `description` instead of the split copy.
        let description = str(o["description"])
        if tagline.isEmpty { tagline = description }
        if howItWorks.isEmpty { howItWorks = description }
        prizeSummary = str(o["prize_summary"])

        if let window = o["window"] as? [String: Any] {
            start = ArenaLogic.parseDate(str(window["start"]))
            end = ArenaLogic.parseDate(str(window["end"]))
        }
        if let scoring = o["scoring"] as? [String: Any] {
            metric = str(scoring["metric"])
            threshold = num(scoring["threshold"])
        }
        if let rewards = o["rewards"] as? [String: Any] {
            let summary = str(rewards["summary"])
            if !summary.isEmpty { prizeSummary = summary }
            offeredBadges = strings(rewards["badges"])
        }
        routineId = str(o["routine_id"])
        schedule = ArenaSchedule(json: o["schedule"] as? [String: Any])
    }

    /// Parses the `{ challenge, participants }` detail envelope; nil if it has no challenge.
    static func fromDetail(_ envelope: [String: Any], viewer: String) -> ArenaChallenge? {
        guard let ch = envelope["challenge"] as? [String: Any] else { return nil }
        var c = ArenaChallenge(json: ch)
        for po in (envelope["participants"] as? [[String: Any]]) ?? [] {
            var p = ArenaParticipant()
            p.entity = str(po["entity"])
            p.state = str(po["state"])
            if let score = po["score"] as? [String: Any] {
                p.scoreVerified = num(score["verified"])
                if score["completed_days"] is [Any] { p.completedDays = strings(score["completed_days"]) }
            }
            if let result = po["result"] as? [String: Any] {
                if let rank = result["rank"] as? NSNumber { p.resultRank = rank.intValue }
                if let reward = result["reward"] as? [String: Any] {
                    p.rewardAfit = num(reward["afit"])
                    p.earnedBadges = strings(reward["badges"])
                }
            }
            c.participants.append(p)
            if p.isActive && !viewer.isEmpty && p.entity == viewer { c.serverJoined = true }
        }
        c.participantCount = c.participants.filter { $0.isActive }.count
        return c
    }

    var isRoutine: Bool { return ArenaLogic.isRoutine(metric) }

    /// The schedule check-ins follow; nil (every day) unless this is a routine_sessions challenge.
    /// One without a valid schedule has no session days: the backend would refuse every check-in.
    var sessionSchedule: ArenaSchedule? {
        guard metric == ArenaLogic.metricSessions else { return nil }
        return schedule ?? ArenaSchedule(days: [], sessions: 0)
    }

    func participant(_ entity: String) -> ArenaParticipant? {
        return participants.first { $0.entity == entity }
    }

    static func standings(from doc: [String: Any]) -> [ArenaStandingRow] {
        var rows: [ArenaStandingRow] = []
        for (i, ro) in ((doc["rows"] as? [[String: Any]]) ?? []).enumerated() {
            var r = ArenaStandingRow()
            r.entity = str(ro["entity"])
            r.rank = (ro["rank"] as? NSNumber)?.intValue ?? i + 1
            r.score = num(ro["score"])
            if !r.entity.isEmpty { rows.append(r) }
        }
        return rows
    }

    static func badges(from doc: [String: Any]) -> [ArenaBadge] {
        return ((doc["badges"] as? [[String: Any]]) ?? []).compactMap { bo in
            var b = ArenaBadge()
            b.name = str(bo["badge"])
            b.challengeTitle = str(bo["title"])
            b.official = str(bo["origin_tier"]) == "official"
            return b.name.isEmpty ? nil : b
        }
    }
}

/// A routine as served by GET arena/routines/:id: every level, the English text and its
/// translations. Parsed leniently: a move without a key or name is skipped, a level without
/// moves is dropped, and the document is nil only when no level is left.
struct ArenaRoutineDoc {

    static let levelOrder = ["easy", "standard", "hard"]

    private struct Text {
        var name: String?
        var focus: String?
        var cues: [String]?
    }

    private struct Translation {
        var title: String?
        var safety: String?
        var moves: [String: Text]
    }

    private struct RawMove {
        let key: String
        let name: String
        let focus: String
        let dose: ArenaRoutine.Dose
        let cues: [String]
    }

    let id: String
    let version: Int
    let minutes: Int
    let safety: String
    /// English. Part of a translation's completeness check (same rule as web), and the routine
    /// detail of a check-in share.
    let title: String
    let defaultLevel: String
    private let levels: [String: [RawMove]]
    private let loops: [String: (loop: URL?, small: URL?)]
    /// Language code → safety and per-move text.
    private let i18n: [String: Translation]

    /// The levels this routine has, easiest first.
    var levelNames: [String] { return ArenaRoutineDoc.levelOrder.filter { levels[$0] != nil } }

    init?(json o: [String: Any]) {
        id = str(o["id"])
        version = arenaInt(o["version"])
        minutes = min(max(1, arenaInt(o["minutes"])), 180)   // the bot allows up to 180
        safety = str(o["safety"])
        title = str(o["title"])

        var levels: [String: [RawMove]] = [:]
        for name in ArenaRoutineDoc.levelOrder {
            guard let level = (o["levels"] as? [String: Any])?[name] as? [String: Any] else { continue }
            var seen = Set<String>()
            let moves: [RawMove] = ((level["moves"] as? [[String: Any]]) ?? []).prefix(50).compactMap { m in
                let key = str(m["key"]), name = str(m["name"])
                guard key.range(of: "^[a-z0-9-]{1,60}$", options: .regularExpression) != nil, !name.isEmpty,
                      seen.insert(key).inserted else { return nil }
                return RawMove(key: key, name: name, focus: str(m["focus"]),
                               dose: ArenaRoutineDoc.dose(m["dose"] as? [String: Any]), cues: strings(m["cues"]))
            }
            if !moves.isEmpty { levels[name] = moves }
        }
        guard !id.isEmpty, !levels.isEmpty else { return nil }
        self.levels = levels
        let wanted = str(o["default_level"])
        // default_level, else the first level there is in easy / standard / hard order (all clients).
        defaultLevel = levels[wanted] != nil ? wanted : ArenaRoutineDoc.levelOrder.first { levels[$0] != nil }!

        // Explicit URLs per move; https only, so served content can't point the app anywhere else.
        var loops: [String: (loop: URL?, small: URL?)] = [:]
        let art = o["art"] as? [String: Any]
        for (key, v) in (art?["moves"] as? [String: Any]) ?? [:] {
            let urls = v as? [String: Any]
            loops[key] = (ArenaRoutineDoc.https(urls?["loop"]), ArenaRoutineDoc.https(urls?["loop_sm"]))
        }
        self.loops = loops

        var i18n: [String: Translation] = [:]
        for (lang, v) in (o["i18n"] as? [String: Any]) ?? [:] {
            guard let t = v as? [String: Any] else { continue }
            var moves: [String: Text] = [:]
            for (key, mv) in (t["moves"] as? [String: Any]) ?? [:] {
                guard let m = mv as? [String: Any] else { continue }
                let cues = strings(m["cues"])
                moves[key] = Text(name: nonEmpty(str(m["name"])), focus: nonEmpty(str(m["focus"])),
                                  cues: cues.isEmpty ? nil : cues)
            }
            i18n[ArenaRoutineDoc.normalized(lang)] = Translation(title: nonEmpty(str(t["title"])), safety: nonEmpty(str(t["safety"])), moves: moves)
        }
        self.i18n = i18n
    }

    /// `level` if this routine has it, else its default.
    func resolvedLevel(_ level: String?) -> String {
        if let level = level, levels[level] != nil { return level }
        return defaultLevel
    }

    /// The routine to show at `level` (default if missing) in `language`. All or nothing, as on
    /// the web and Android: the translation is used only when it covers every field shown
    /// (safety, and each move's name, focus and cues); otherwise the whole routine is English,
    /// shown left to right. Never a mix of languages.
    func routine(level: String?, language: String) -> ArenaRoutine {
        let raw = levels[resolvedLevel(level)] ?? []
        let t = ArenaRoutineDoc.pickLanguage(language, among: Array(i18n.keys)).flatMap { i18n[$0] }
            .flatMap { covers($0, moves: raw) ? $0 : nil }
        let moves = raw.map { m -> ArenaRoutine.Move in
            let mt = t?.moves[m.key]
            return ArenaRoutine.Move(key: m.key, name: mt?.name ?? m.name, focus: mt?.focus ?? m.focus, dose: m.dose,
                                     cues: mt?.cues ?? m.cues, loopURL: loops[m.key]?.loop, loopSmallURL: loops[m.key]?.small)
        }
        return ArenaRoutine(minutes: minutes, safety: t?.safety ?? safety, moves: moves, english: t == nil,
                            title: t?.title ?? title)
    }

    /// Every non-empty English field shown has a translation.
    private func covers(_ t: Translation, moves: [RawMove]) -> Bool {
        if !title.isEmpty && t.title == nil { return false }
        if !safety.isEmpty && t.safety == nil { return false }
        return moves.allSatisfy { m in
            guard let mt = t.moves[m.key], mt.name != nil else { return false }
            return (m.focus.isEmpty || mt.focus != nil) && (m.cues.isEmpty || mt.cues != nil)
        }
    }

    /// The best of `available` for `preferred` ("pt-PT", "pt_BR", "ar"): the exact tag, else the
    /// same language. nil for English or no match, which means the base text.
    static func pickLanguage(_ preferred: String, among available: [String]) -> String? {
        let want = normalized(preferred)
        let lang = want.components(separatedBy: "-").first ?? want
        guard !lang.isEmpty, lang != "en" else { return nil }
        let have = available.map(normalized)
        if have.contains(want) { return want }
        if have.contains(lang) { return lang }
        return have.sorted().first { $0.hasPrefix(lang + "-") }
    }

    /// "pt_PT" and "PT-pt" become "pt-pt".
    private static func normalized(_ tag: String) -> String {
        return tag.replacingOccurrences(of: "_", with: "-").lowercased()
    }

    private static func dose(_ d: [String: Any]?) -> ArenaRoutine.Dose {
        let kind = ArenaRoutine.Dose.Kind(rawValue: str(d?["type"])) ?? .reps
        // Clamped as Android (MAX_DOSE_VALUE 3600, MAX_SETS 20).
        return ArenaRoutine.Dose(kind: kind, value: min(3600, max(0, arenaInt(d?["value"]))),
                                 perSide: (d?["per_side"] as? Bool) ?? false,
                                 sets: min(20, max(1, arenaInt(d?["sets"]))),
                                 restSeconds: min(3600, max(0, arenaInt(d?["rest_s"]))))
    }

    private static func https(_ v: Any?) -> URL? {
        let s = str(v)
        guard s.lowercased().hasPrefix("https://") else { return nil }
        return URL(string: s)
    }
}

private func str(_ v: Any?) -> String {
    return (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
}

private func num(_ v: Any?) -> Double {
    if let n = v as? NSNumber { return n.doubleValue }
    if let s = v as? String { return Double(s) ?? 0 }
    return 0
}

/// num as an Int that can't trap: nan, inf and huge values ("1e300") become 0 or a bound.
func arenaInt(_ v: Any?) -> Int {
    let d = num(v)
    guard d.isFinite else { return 0 }
    return Int(max(-1e9, min(1e9, d)))
}

private func strings(_ v: Any?) -> [String] {
    return ((v as? [Any]) ?? []).map { str($0) }.filter { !$0.isEmpty }
}

private func nonEmpty(_ s: String) -> String? {
    return s.isEmpty ? nil : s
}
