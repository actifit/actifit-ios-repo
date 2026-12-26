//
//  ArenaFeaturedTests.swift
//  ActifitTests
//
//  The Arena's featured pick (ArenaFeatured.pick), the website's featuredEvent rule, checked on
//  the live list the app loads: GET https://api.actifit.io/arena/challenges?state=open on
//  26 Dec 2026 (state=active was empty), saved as arena_challenges_open_2026-12-26.json.
//

import XCTest

final class ArenaFeaturedTests: XCTestCase {

    private static let testsDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    private static let appDir = testsDir.appendingPathComponent("../Actifit/Controllers").standardized

    private func live() throws -> [ArenaChallenge] {
        let data = try Data(contentsOf: ArenaFeaturedTests.testsDir.appendingPathComponent("arena_challenges_open_2026-12-26.json"))
        let arr = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let list = arr.map { ArenaChallenge(json: $0) }
        XCTAssertEqual(list.count, 9)
        return list
    }

    private func at(_ iso: String) -> Date { return ArenaLogic.parseDate(iso)! }

    private func pickId(_ list: [ArenaChallenge], _ iso: String) -> String? {
        return ArenaFeatured.pick(list, now: at(iso))?.id
    }

    private func ch(_ id: String, _ recurrence: String, _ metric: String, _ start: String?, _ end: String?,
                    tier: String = "official", state: String = "open") -> ArenaChallenge {
        var window: [String: Any] = [:]
        if let start = start { window["start"] = start }
        if let end = end { window["end"] = end }
        return ArenaChallenge(json: ["id": id, "origin_tier": tier, "state": state, "recurrence": recurrence,
                                     "scoring": ["metric": metric], "window": window])
    }

    // MARK: - The three dates, on live data

    func testTodayAndNewYearsDayFeatureTheMobilityRound() throws {
        let list = try live()
        XCTAssertEqual(pickId(list, "2026-12-26T12:00:00Z"), "def_mobility_14d@2026-12-21")
        XCTAssertEqual(pickId(list, "2027-01-01T00:00:00Z"), "def_mobility_14d@2026-12-21")
        XCTAssertEqual(pickId(list, "2027-01-01T12:00:00Z"), "def_mobility_14d@2026-12-21")
    }

    func testHoldStrongTakesOverAtMidnightUTCOnTheFourth() throws {
        let list = try live()
        XCTAssertEqual(pickId(list, "2027-01-03T23:59:59Z"), "def_mobility_14d@2026-12-21")
        XCTAssertEqual(pickId(list, "2027-01-04T00:00:00Z"), "def_hold_strong")
        XCTAssertEqual(pickId(list, "2027-01-20T00:00:00Z"), "def_hold_strong")
    }

    func testTheFirstFebruaryHandoverGoesToDailyHops() throws {
        // the window end is exclusive
        XCTAssertEqual(pickId(try live(), "2027-02-01T00:00:00Z"), "def_hops_28d")
    }

    func testThePickDoesNotDependOnTheListOrder() throws {
        let list = try live()
        for iso in ["2026-12-26T12:00:00Z", "2027-01-01T00:00:00Z", "2027-01-04T00:00:00Z"] {
            XCTAssertEqual(pickId(list.reversed(), iso), pickId(list, iso), iso)
            XCTAssertEqual(pickId(list.sorted { $0.id < $1.id }, iso), pickId(list, iso), iso)
        }
    }

    func testJoiningDoesNotChangeThePick() throws {
        var list = try live()
        for i in list.indices {
            list[i].serverJoined = list[i].id.hasPrefix("def_mobility")
            list[i].participantCount = 3
        }
        XCTAssertEqual(pickId(list, "2026-12-26T12:00:00Z"), "def_mobility_14d@2026-12-21")
        for i in list.indices { list[i].serverJoined = !list[i].id.hasPrefix("def_mobility") }
        XCTAssertEqual(pickId(list, "2026-12-26T12:00:00Z"), "def_mobility_14d@2026-12-21")
    }

    func testTheFeaturedChallengeIsUpcomingThenLive() throws {
        let hold = try XCTUnwrap(try live().first { $0.id == "def_hold_strong" })
        XCTAssertTrue(ArenaFeatured.isUpcoming(hold, now: at("2027-01-03T23:59:59Z")))
        XCTAssertFalse(ArenaFeatured.isUpcoming(hold, now: at("2027-01-04T00:00:00Z")))
    }

    // MARK: - The ordering (same cases as the website's arenaCatalog.spec.js)

    func testAmongRunningSeriesThenRoutineThenLongestThenLatestStart() {
        let l = [ch("monthly", "Monthly", "activity_count", "2027-01-01T00:00:00Z", "2027-02-01T00:00:00Z"),
                 ch("routine", "Seasonal", "routine_completion", "2027-01-01T00:00:00Z", "2027-01-15T00:00:00Z"),
                 ch("series", "Series", "activity_count", "2027-01-01T00:00:00Z", "2027-01-08T00:00:00Z")]
        XCTAssertEqual(pickId(l, "2027-01-02T00:00:00Z"), "series")
        XCTAssertEqual(pickId(Array(l.prefix(2)), "2027-01-02T00:00:00Z"), "routine")
        let leagues = [ch("week", "Weekly", "activity_count", "2027-01-01T00:00:00Z", "2027-01-08T00:00:00Z"),
                       ch("month", "Monthly", "activity_count", "2027-01-01T00:00:00Z", "2027-02-01T00:00:00Z"),
                       ch("month_later", "Monthly", "activity_count", "2027-01-02T00:00:00Z", "2027-02-02T00:00:00Z")]
        XCTAssertEqual(pickId(leagues, "2027-01-03T00:00:00Z"), "month_later")
        XCTAssertEqual(pickId(Array(leagues.prefix(2)), "2027-01-03T00:00:00Z"), "month")
        // a Series beats a routine one even when that is a routine Series' rival
        let routineSeries = ch("rs", "Series", "routine_sessions", "2027-01-01T00:00:00Z", "2027-01-03T00:00:00Z")
        XCTAssertEqual(pickId(l + [routineSeries], "2027-01-02T00:00:00Z"), "rs")
    }

    func testExactTiesKeepTheListOrder() {
        let a = ch("a", "Weekly", "activity_count", "2027-01-01T00:00:00Z", "2027-01-08T00:00:00Z")
        let b = ch("b", "Weekly", "activity_count", "2027-01-01T00:00:00Z", "2027-01-08T00:00:00Z")
        XCTAssertEqual(pickId([a, b], "2027-01-02T00:00:00Z"), "a")
        XCTAssertEqual(pickId([b, a], "2027-01-02T00:00:00Z"), "b")
    }

    func testOnlyWhenNothingRunsTheNextToStartThenPriority() {
        let laterSeries = ch("later_series", "Series", "routine_sessions", "2027-03-01T00:00:00Z", "2027-04-01T00:00:00Z")
        let sooner = ch("sooner", "Weekly", "activity_count", "2027-02-01T00:00:00Z", "2027-02-08T00:00:00Z")
        XCTAssertEqual(pickId([laterSeries, sooner], "2027-01-15T00:00:00Z"), "sooner")
        let sameStart = ch("same", "Weekly", "activity_count", "2027-03-01T00:00:00Z", "2027-03-08T00:00:00Z")
        XCTAssertEqual(pickId([sameStart, laterSeries], "2027-01-15T00:00:00Z"), "later_series")
        // a running one, however minor, beats an upcoming Series
        let daily = ch("daily", "Daily", "goal_hit", "2027-01-15T00:00:00Z", "2027-01-16T00:00:00Z")
        XCTAssertEqual(pickId([laterSeries, daily], "2027-01-15T12:00:00Z"), "daily")
    }

    // MARK: - Never featured

    func testCommunityFinishedAndEndedChallengesAreNeverFeatured() {
        let w = ("2027-01-01T00:00:00Z", "2027-02-01T00:00:00Z")
        XCTAssertNil(pickId([ch("c", "Series", "routine_sessions", w.0, w.1, tier: "community")], "2027-01-02T00:00:00Z"))
        XCTAssertNil(pickId([ch("c", "Series", "routine_sessions", w.0, w.1, tier: "")], "2027-01-02T00:00:00Z"))
        XCTAssertNil(pickId([ch("s", "Series", "routine_sessions", w.0, w.1, state: "settled")], "2027-01-02T00:00:00Z"))
        XCTAssertNil(pickId([ch("x", "Series", "routine_sessions", w.0, w.1, state: "cancelled")], "2027-01-02T00:00:00Z"))
        XCTAssertNil(pickId([ch("old", "Series", "routine_sessions", w.0, w.1)], "2027-02-01T00:00:00Z"))
        XCTAssertNil(ArenaFeatured.pick([], now: at("2027-01-02T00:00:00Z")))
        XCTAssertNil(ArenaFeatured.pick([ArenaChallenge()], now: at("2027-01-02T00:00:00Z")))
    }

    /// Correction (b): a missing start or end, or an end before its start, is never featured,
    /// running or upcoming. The website would still feature an UPCOMING one without an end.
    func testAMissingOrInvertedWindowIsNeverFeatured() {
        let later = ch("later", "Weekly", "steps", "2027-03-01T00:00:00Z", "2027-03-08T00:00:00Z")
        let cases = [
            ch("no_end_running", "Series", "routine_sessions", "2027-01-01T00:00:00Z", nil),
            ch("no_end_upcoming", "Series", "routine_sessions", "2027-02-01T00:00:00Z", nil),
            ch("no_start", "Series", "routine_sessions", nil, "2027-02-01T00:00:00Z"),
            ch("no_window", "Series", "routine_sessions", nil, nil),
            ch("bad_dates", "Series", "routine_sessions", "soon", "later"),
            ch("inverted", "Series", "routine_sessions", "2027-02-01T00:00:00Z", "2027-01-01T00:00:00Z"),
            ch("empty", "Series", "routine_sessions", "2027-02-01T00:00:00Z", "2027-02-01T00:00:00Z")
        ]
        for c in cases {
            XCTAssertEqual(pickId([c, later], "2027-01-15T00:00:00Z"), "later", c.id)
            XCTAssertNil(pickId([c], "2027-01-15T00:00:00Z"), c.id)
        }
    }

    // MARK: - The line under the card (correction d)

    func testTheLineUnderTheCard() {
        XCTAssertEqual(ArenaFeatured.line(joined: false, upcoming: false, routine: false), .join)
        XCTAssertEqual(ArenaFeatured.line(joined: false, upcoming: false, routine: true), .join)
        XCTAssertEqual(ArenaFeatured.line(joined: false, upcoming: true, routine: true), .joinUpcoming)
        XCTAssertEqual(ArenaFeatured.line(joined: true, upcoming: false, routine: false), .joined)
        XCTAssertEqual(ArenaFeatured.line(joined: true, upcoming: false, routine: true), .joinedRoutine)
        XCTAssertEqual(ArenaFeatured.line(joined: true, upcoming: true, routine: true), .joinedUpcoming)
    }

    func testJoinedRoutineUsersAreToldToCheckInNotToPostAReport() throws {
        let list = try live()
        for id in ["def_mobility_14d@2026-12-21", "def_hold_strong"] {
            let c = try XCTUnwrap(list.first { $0.id == id })
            XCTAssertTrue(c.isRoutine, id)
            let text = ArenaText.featuredLine(ArenaFeatured.line(joined: true, upcoming: false, routine: c.isRoutine))
            XCTAssertEqual(text, "You're in. Do the routine, then check in.")
            XCTAssertNil(text.range(of: "report", options: .caseInsensitive))
        }
    }

    /// Every new string is in every language, with the same placeholders as the English.
    func testTheFeaturedStringsAreInEveryLanguage() throws {
        let english = ["arena_featured_live": "Live now", "arena_featured_prizes": "Prizes: %1$@",
                       "arena_featured_join_upcoming": "Free to join. Join now and you're in from day one.",
                       "arena_featured_joined_upcoming": "You're in. It starts soon.",
                       "arena_featured_joined_routine": "You're in. Do the routine, then check in.",
                       "arena_starts_in_clock": "Starts in %1$@", "arena_ends_in_clock": "Ends in %1$@",
                       "arena_featured_join": "", "arena_featured_joined": "", "arena_upcoming": ""]
        let placeholder = try NSRegularExpression(pattern: "%[0-9]+\\$[@a-z]+")
        func marks(_ s: String) -> [String] {
            return placeholder.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { (s as NSString).substring(with: $0.range) }
        }
        for l in ["ar", "de", "hi", "it", "ko", "nl", "pt-PT", "yo"] {
            let url = ArenaFeaturedTests.appDir.appendingPathComponent("\(l).lproj/Localizable.strings")
            let d = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], l)
            for (k, en) in english {
                let v = try XCTUnwrap(d[k], "\(l) lacks \(k)")
                XCTAssertFalse(v.isEmpty, "\(l) \(k)")
                if !en.isEmpty { XCTAssertEqual(marks(v), marks(en), "\(l) \(k)") }
            }
        }
    }
}
