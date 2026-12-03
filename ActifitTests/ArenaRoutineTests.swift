//
//  ArenaRoutineTests.swift
//  ActifitTests
//
//  Routine (check-in) challenges: mirrors Android's ArenaRoutineLogicTest.java case for case,
//  plus the status/participant parsing the iOS port adds.
//

import XCTest

final class ArenaRoutineTests: XCTestCase {

    private func at(_ iso: String) -> Date {
        return ArenaLogic.parseDate(iso)!
    }

    private lazy var start = at("2026-12-01T00:00:00Z")
    private lazy var end = at("2026-12-15T00:00:00Z")

    func testRoutineIsDetectedByExactMetric() {
        XCTAssertTrue(ArenaLogic.isRoutine("routine_completion"))
        XCTAssertFalse(ArenaLogic.isRoutine("Routine_Completion"))
        XCTAssertFalse(ArenaLogic.isRoutine("activity_count"))
        XCTAssertFalse(ArenaLogic.isRoutine(nil))
        XCTAssertNotNil(ArenaRoutine.forMetric("routine_completion"))
        XCTAssertNil(ArenaRoutine.forMetric("steps"))
    }

    func testMobilityRoutineIsTheApprovedFiveMoves() {
        let r = ArenaRoutine.mobility
        XCTAssertEqual(r.moves.map { $0.name },
                       ["Couch knee drop", "Figure-4 hip thrust", "Seated windshield wipers", "Couch hip lift", "Tabletop kicks"])
        XCTAssertEqual(r.moves.map { $0.reps }, ["20 each side", "20 each side", "15 reps", "10 reps", "8 each side"])
        XCTAssertEqual(r.moves.map { $0.focus }, ["Hip flexors", "Glutes and outer hip", "Hip rotation", "Glutes", "Hip control"])
        for m in r.moves {
            XCTAssertEqual(m.cues.count, 3)
            XCTAssertNotNil(m.key.range(of: "^[a-z0-9-]+$", options: .regularExpression))
        }
        XCTAssertEqual(r.safety, "Stay in a comfortable range. Stop if anything pinches in the hip.")
        XCTAssertEqual(r.minutes, 6)
        XCTAssertEqual(r.minutesLeft(from: 0), 6)
        XCTAssertEqual(r.minutesLeft(from: 4), 1)
    }

    func testDayCellsMarkDoneTodayMissedFuture() {
        let cells = ArenaLogic.dayCells(start: start, end: end, done: ["2026-12-01", "2026-12-02", "2026-12-04"],
                                        now: at("2026-12-05T13:00:00Z"))
        XCTAssertEqual(cells.count, 14)
        XCTAssertEqual(cells[0].day, "2026-12-01")
        XCTAssertEqual(cells[0].n, 1)
        XCTAssertEqual(cells.prefix(7).map { $0.state }, [.done, .done, .missed, .done, .today, .future, .future])
        XCTAssertEqual(cells[13].day, "2026-12-14")
        // a completed today is done
        XCTAssertEqual(ArenaLogic.dayCells(start: start, end: end, done: ["2026-12-05"], now: at("2026-12-05T23:59:59Z"))[4].state, .done)
        XCTAssertTrue(ArenaLogic.dayCells(start: nil, end: end, done: [], now: start).isEmpty)
        XCTAssertTrue(ArenaLogic.dayCells(start: end, end: start, done: [], now: start).isEmpty)
    }

    func testDayIndexIsZeroBeforeStartAndClampedAfterEnd() {
        XCTAssertEqual(ArenaLogic.dayIndex(start: start, end: end, now: at("2026-11-30T23:00:00Z")), 0)
        XCTAssertEqual(ArenaLogic.dayIndex(start: start, end: end, now: start), 1)
        XCTAssertEqual(ArenaLogic.dayIndex(start: start, end: end, now: at("2026-12-06T10:00:00Z")), 6)
        XCTAssertEqual(ArenaLogic.dayIndex(start: start, end: end, now: at("2026-12-20T00:00:00Z")), 14)
    }

    func testDaysLeftCountsTodayOnlyWhileNotDone() {
        let now = at("2026-12-06T10:00:00Z")
        XCTAssertEqual(ArenaLogic.daysLeft(ArenaLogic.dayCells(start: start, end: end, done: ["2026-12-05"], now: now)), 9)
        XCTAssertEqual(ArenaLogic.daysLeft(ArenaLogic.dayCells(start: start, end: end, done: ["2026-12-06"], now: now)), 8)
    }

    func testCheckedInTodayComesFromTheDayListAndResetsAtUtcMidnight() {
        XCTAssertTrue(ArenaLogic.checkedInToday(["2026-12-05"], now: at("2026-12-05T23:59:59Z")))
        XCTAssertFalse(ArenaLogic.checkedInToday(["2026-12-05"], now: at("2026-12-06T00:30:00Z")))
        XCTAssertFalse(ArenaLogic.checkedInToday([], now: at("2026-12-06T00:30:00Z")))
    }

    func testCurrentStreakRunsBackFromTodayOrFromYesterdayWhileTodayIsOpen() {
        let done = ["2026-12-01", "2026-12-02", "2026-12-04", "2026-12-05"]
        XCTAssertEqual(ArenaLogic.currentStreak(done, at: at("2026-12-05T10:00:00Z")), 2)
        XCTAssertEqual(ArenaLogic.currentStreak(done, at: at("2026-12-06T10:00:00Z")), 2)
        XCTAssertEqual(ArenaLogic.currentStreak(done, at: at("2026-12-07T10:00:00Z")), 0)
        XCTAssertEqual(ArenaLogic.currentStreak([], at: at("2026-12-07T10:00:00Z")), 0)
    }

    func testStreakIsCappedAtTheWindowEndSoFinishedChallengesKeepIt() {
        let all = (1...14).map { String(format: "2026-12-%02d", $0) }
        let later = at("2026-12-20T12:00:00Z")
        XCTAssertEqual(ArenaLogic.currentStreak(all, at: later), 0)
        XCTAssertEqual(ArenaLogic.currentStreak(all, at: ArenaLogic.streakClock(end: end, now: later)), 14)
        XCTAssertLessThan(ArenaLogic.streakClock(end: end, now: later), end)
        XCTAssertEqual(ArenaLogic.streakClock(end: end, now: start), start)
        XCTAssertEqual(ArenaLogic.streakClock(end: nil, now: start), start)
    }

    func testSharedRanksTieAndKeepInputOrder() {
        XCTAssertEqual(ArenaLogic.sharedRanks([6, 6, 5, 0]), [1, 1, 3, 4])
        XCTAssertEqual(ArenaLogic.sharedRanks([1, 9, 9]), [3, 1, 1])
        XCTAssertEqual(ArenaLogic.sharedRanks([]), [])
    }

    func testSharedRanksIsFastOnBigBoards() {
        let big = (0..<200_000).map { Double($0 % 15) }
        let t0 = Date()
        let r = ArenaLogic.sharedRanks(big)
        XCTAssertLessThan(Date().timeIntervalSince(t0), 1.5)
        XCTAssertEqual(r[14], 1)
    }

    func testCheckinOpenOnlyInsideTheWindowOfALiveChallenge() {
        let midStart = at("2026-12-01T18:00:00Z"), midEnd = at("2026-12-15T18:00:00Z")
        XCTAssertTrue(ArenaLogic.checkinOpen(state: "open", start: midStart, end: midEnd, now: at("2026-12-01T20:00:00Z")))
        XCTAssertFalse(ArenaLogic.checkinOpen(state: "open", start: midStart, end: midEnd, now: at("2026-12-01T17:59:00Z")))
        XCTAssertFalse(ArenaLogic.checkinOpen(state: "open", start: midStart, end: midEnd, now: midEnd))
        XCTAssertFalse(ArenaLogic.checkinOpen(state: "settled", start: midStart, end: midEnd, now: at("2026-12-05T00:00:00Z")))
        XCTAssertFalse(ArenaLogic.checkinOpen(state: "open", start: nil, end: midEnd, now: at("2026-12-05T00:00:00Z")))
    }

    func testBadgeLabelIsReadable() {
        XCTAssertEqual(ArenaLogic.badgeLabel("mobility_14d"), "Mobility 14")
        XCTAssertEqual(ArenaLogic.badgeLabel("early_bird"), "Early bird")
        XCTAssertEqual(ArenaLogic.badgeLabel(""), "")
    }

    func testUtcDayIgnoresTheDeviceTimeZone() {
        let saved = NSTimeZone.default
        defer { NSTimeZone.default = saved }
        for tz in ["Asia/Beirut", "America/Los_Angeles", "Pacific/Kiritimati", "UTC"] {
            NSTimeZone.default = TimeZone(identifier: tz)!
            XCTAssertEqual(ArenaLogic.utcDay(at("2026-12-05T23:59:59Z")), "2026-12-05", tz)
            XCTAssertEqual(ArenaLogic.utcDay(at("2026-12-06T00:00:00Z")), "2026-12-06", tz)
            XCTAssertEqual(ArenaLogic.dayIndex(start: start, end: end, now: at("2026-12-01T00:30:00Z")), 1, tz)
            XCTAssertEqual(ArenaLogic.nextUTCMidnight(after: at("2026-12-05T13:00:00Z")), at("2026-12-06T00:00:00Z"), tz)
        }
    }

    func testMidDayWindowCountsEveryUtcDayItTouches() {
        let cells = ArenaLogic.dayCells(start: at("2026-12-01T18:00:00Z"), end: at("2026-12-15T18:00:00Z"), done: [],
                                        now: at("2026-12-15T10:00:00Z"))
        XCTAssertEqual(cells.count, 15)
        XCTAssertEqual(cells[14].day, "2026-12-15")
        XCTAssertEqual(ArenaLogic.daysLeft(cells), 1)
    }

    func testCheckinSentBeforeMidnightConfirmsAfterIt() {
        let sent = at("2026-12-05T23:59:55Z")
        XCTAssertTrue(ArenaLogic.checkinConfirmed(checkedInToday: false, completedDays: ["2026-12-04", "2026-12-05"], sentAt: sent))
        XCTAssertFalse(ArenaLogic.checkinConfirmed(checkedInToday: false, completedDays: ["2026-12-04"], sentAt: sent))
        XCTAssertTrue(ArenaLogic.checkinConfirmed(checkedInToday: true, completedDays: [], sentAt: sent))
    }

    // MARK: Parsing (iOS)

    func testCheckinStatusParsesTheLiveShape() {
        let s = ArenaCheckinStatus(json: [
            "challenge_id": "def_mobility_14d", "user": "alice", "participant": true, "state": "open",
            "days_completed": 2, "streak": 1, "checked_in_today": true, "days_remaining": 9,
            "completed_days": ["2026-12-01", "2026-12-03"]])
        XCTAssertNotNil(s)
        XCTAssertEqual(s?.participant, true)
        XCTAssertEqual(s?.checkedInToday, true)
        XCTAssertEqual(s?.completedDays, ["2026-12-01", "2026-12-03"])
        XCTAssertNil(ArenaCheckinStatus(json: ["error": "not found"]))
        XCTAssertNil(ArenaCheckinStatus(json: [:]))
    }

    func testDetailCarriesRoutineScores() {
        let c = ArenaChallenge.fromDetail([
            "challenge": ["id": "def_mobility_14d", "state": "open", "recurrence": "Seasonal",
                          "scoring": ["metric": "routine_completion", "rule": "threshold", "threshold": 10],
                          "rewards": ["afit": 0, "badges": ["mobility_14d"]],
                          "window": ["start": "2026-12-01T00:00:00.000Z", "end": "2026-12-15T00:00:00.000Z"]],
            "participants": [
                ["entity": "alice", "state": "joined", "score": ["verified": 3, "completed_days": ["2026-12-01", "2026-12-02", "2026-12-03"]]],
                ["entity": "bob", "state": "joined", "score": ["verified": 2]]]], viewer: "alice")
        XCTAssertNotNil(c)
        XCTAssertTrue(c!.isRoutine)
        XCTAssertTrue(c!.serverJoined)
        XCTAssertEqual(c!.threshold, 10)
        XCTAssertEqual(c!.participant("alice")?.completedDays?.count, 3)
        XCTAssertNil(c!.participant("bob")?.completedDays)
        XCTAssertEqual(c!.participant("bob")?.scoreVerified, 2)
        XCTAssertEqual(c!.recurrenceText, "Every 2 weeks")
        XCTAssertEqual(c!.scoredByText, "Days completed")
        XCTAssertTrue(c!.prizeText.hasPrefix("Mobility 14 badge for everyone who completes 10 of 14 days."))
        XCTAssertTrue(c!.prizeText.contains("not AFIT"))
    }

    func testOtherChallengesKeepTheirCopy() {
        var c = ArenaChallenge()
        c.metric = "steps"
        c.recurrence = "Seasonal"
        c.prizeSummary = "Top 3 share 500 AFIT"
        XCTAssertFalse(c.isRoutine)
        XCTAssertEqual(c.recurrenceText, "Seasonal")
        XCTAssertEqual(c.prizeText, "Top 3 share 500 AFIT")
    }

    func testCheckinOpJson() {
        XCTAssertEqual(ArenaLogic.opJson(ArenaLogic.opCheckin, challengeId: "def_mobility_14d"),
                       "{\"op\":\"checkin\",\"v\":1,\"challenge_id\":\"def_mobility_14d\"}")
        XCTAssertEqual(ArenaLogic.opJson("join", challengeId: "a@b"), "{\"op\":\"join\",\"v\":1,\"challenge_id\":\"a@b\"}")
    }
}
