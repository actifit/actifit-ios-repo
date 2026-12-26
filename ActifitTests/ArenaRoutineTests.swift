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
        XCTAssertTrue(ArenaLogic.isRoutine("routine_sessions"))
        XCTAssertNotNil(ArenaRoutine.bundled(metric: "routine_completion", routineId: ""))
        XCTAssertNil(ArenaRoutine.bundled(metric: "steps", routineId: ""))
    }

    func testMobilityRoutineIsTheApprovedFiveMoves() {
        let r = ArenaRoutine.mobility
        XCTAssertEqual(r.moves.map { $0.name },
                       ["Couch knee drop", "Figure-4 hip thrust", "Seated windshield wipers", "Couch hip lift", "Tabletop kicks"])
        XCTAssertEqual(r.moves.map { ArenaText.dose($0.dose) }, ["20 each side", "20 each side", "15 reps", "10 reps", "8 each side"])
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
        // CPU time of this thread, not wall clock: other jobs on a shared build Mac don't count.
        let t0 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let r = ArenaLogic.sharedRanks(big)
        let cpuSeconds = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - t0) / 1e9
        XCTAssertLessThan(cpuSeconds, 1.5)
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

    // MARK: Served routines and weekly schedules (Trello #203, Hold Strong)

    /// Hold Strong: Jan 4-31 2027 (Jan 4 is a Monday), Mon/Wed/Fri, 12 sessions.
    private lazy var hsStart = at("2027-01-04T00:00:00Z")
    private lazy var hsEnd = at("2027-02-01T00:00:00Z")
    private let mwf = ArenaSchedule(days: ["mon", "wed", "fri"], sessions: 12)

    func testOnlyMobilityFallsBackToTheBundledRoutine() {
        XCTAssertNotNil(ArenaRoutine.bundled(metric: "routine_completion", routineId: "mobility_v1"))
        // Showing Mobility moves for another routine is the bug this replaces.
        XCTAssertNil(ArenaRoutine.bundled(metric: "routine_sessions", routineId: "hold_strong_v1"))
        XCTAssertNil(ArenaRoutine.bundled(metric: "steps", routineId: "mobility_v1"))
    }

    func testScheduledChallengeParses() {
        let c = ArenaChallenge.fromDetail([
            "challenge": ["id": "hold_strong_jan27", "state": "open", "routine_id": "hold_strong_v1",
                          "schedule": ["days": ["mon", "wed", "fri"], "sessions": 12],
                          "scoring": ["metric": "routine_sessions", "rule": "threshold", "threshold": 10],
                          "rewards": ["afit": 0, "badges": ["hold_strong"]],
                          "window": ["start": "2027-01-04T00:00:00.000Z", "end": "2027-02-01T00:00:00.000Z"]],
            "participants": []], viewer: "alice")!
        XCTAssertTrue(c.isRoutine)
        XCTAssertEqual(c.routineId, "hold_strong_v1")
        XCTAssertEqual(c.sessionSchedule, mwf)
        XCTAssertEqual(c.scoredByText, "Sessions completed")
        XCTAssertTrue(c.prizeText.hasPrefix("Hold strong badge for everyone who completes 10 of 12 sessions."))
        XCTAssertNotEqual(c.recurrenceText, "Every 2 weeks")

        // A schedule only applies to routine_sessions, and a malformed one is ignored.
        var daily = c
        daily.metric = "routine_completion"
        XCTAssertNil(daily.sessionSchedule)
        // routine_sessions without a usable schedule: no session days, so no check-in.
        var broken = c
        broken.schedule = nil
        XCTAssertEqual(broken.sessionSchedule?.days, [])
        XCTAssertFalse(ArenaLogic.checkinOpen(state: "open", start: hsStart, end: hsEnd, now: at("2027-01-13T10:00:00Z"),
                                              schedule: broken.sessionSchedule))
        XCTAssertNil(ArenaSchedule(json: ["days": ["mon", "mon"]]))
        XCTAssertNil(ArenaSchedule(json: ["days": ["Mon"]]))
        XCTAssertNil(ArenaSchedule(json: ["days": []]))
        XCTAssertNil(ArenaSchedule(json: nil))
    }

    func testScheduleKeepsOnlySessionDays() {
        let now = at("2027-01-13T10:00:00Z")   // Wednesday, session 5
        let cells = ArenaLogic.dayCells(start: hsStart, end: hsEnd, done: ["2027-01-04", "2027-01-06", "2027-01-11"],
                                        now: now, schedule: mwf)
        XCTAssertEqual(cells.count, 12)
        XCTAssertEqual(cells.map { $0.n }, Array(1...12))
        XCTAssertEqual(cells.first?.day, "2027-01-04")
        XCTAssertEqual(cells.last?.day, "2027-01-29")
        XCTAssertEqual(cells.prefix(5).map { $0.state }, [.done, .done, .missed, .done, .today])
        XCTAssertEqual(ArenaLogic.daysLeft(cells), 8)
        XCTAssertEqual(ArenaLogic.nextSession(cells)?.day, "2027-01-15")
        XCTAssertEqual(ArenaLogic.dayIndex(start: hsStart, end: hsEnd, now: now, schedule: mwf), 5)
        // A rest day reports the session before it; before the start, 0.
        XCTAssertEqual(ArenaLogic.dayIndex(start: hsStart, end: hsEnd, now: at("2027-01-12T10:00:00Z"), schedule: mwf), 4)
        XCTAssertEqual(ArenaLogic.dayIndex(start: hsStart, end: hsEnd, now: at("2027-01-03T10:00:00Z"), schedule: mwf), 0)
        XCTAssertEqual(ArenaLogic.dayIndex(start: hsStart, end: hsEnd, now: at("2027-02-05T10:00:00Z"), schedule: mwf), 12)
    }

    func testCheckinOnlyOnSessionDays() {
        XCTAssertTrue(ArenaLogic.checkinOpen(state: "open", start: hsStart, end: hsEnd, now: at("2027-01-13T23:58:59Z"), schedule: mwf))
        // The last minute of a session day is closed: a check-in could land in Thursday's block.
        XCTAssertFalse(ArenaLogic.checkinOpen(state: "open", start: hsStart, end: hsEnd, now: at("2027-01-13T23:59:00Z"), schedule: mwf))
        XCTAssertTrue(ArenaLogic.sessionClosing(at("2027-01-13T23:59:30Z"), schedule: mwf))
        XCTAssertFalse(ArenaLogic.sessionClosing(at("2027-01-13T23:59:30Z"), schedule: nil))
        XCTAssertFalse(ArenaLogic.checkinOpen(state: "open", start: hsStart, end: hsEnd, now: at("2027-01-12T10:00:00Z"), schedule: mwf))
        // Without a schedule every day in the window is open.
        XCTAssertTrue(ArenaLogic.checkinOpen(state: "open", start: hsStart, end: hsEnd, now: at("2027-01-12T10:00:00Z")))
        // The weekday is the UTC one: Tuesday 23:30 in New York is already Wednesday in UTC.
        XCTAssertEqual(ArenaLogic.utcWeekday(at("2027-01-13T04:30:00Z")), "wed")
        XCTAssertEqual(ArenaLogic.sessionDays(["2027-01-04", "2027-01-05", "2027-01-06"], schedule: mwf), ["2027-01-04", "2027-01-06"])
        XCTAssertEqual(ArenaLogic.sessionDays(["2027-01-05"], schedule: nil), ["2027-01-05"])
    }

    func testSessionStreakSkipsRestDays() {
        let done = ["2027-01-04", "2027-01-06", "2027-01-08", "2027-01-11"]
        // Mon, Wed, Fri, Mon is a run of 4; it lasts through Tuesday and the open Wednesday.
        XCTAssertEqual(ArenaLogic.currentStreak(done, at: at("2027-01-12T10:00:00Z"), schedule: mwf), 4)
        XCTAssertEqual(ArenaLogic.currentStreak(done, at: at("2027-01-13T10:00:00Z"), schedule: mwf), 4)
        XCTAssertEqual(ArenaLogic.currentStreak(done + ["2027-01-13"], at: at("2027-01-13T10:00:00Z"), schedule: mwf), 5)
        // Wednesday ended without a check-in.
        XCTAssertEqual(ArenaLogic.currentStreak(done, at: at("2027-01-14T10:00:00Z"), schedule: mwf), 0)
        // The daily rule is unchanged: Friday to Monday is not consecutive days.
        XCTAssertEqual(ArenaLogic.currentStreak(done, at: at("2027-01-12T10:00:00Z")), 1)
    }

    private let holdStrongJson: [String: Any] = [
        "id": "hold_strong_v1", "version": 2, "minutes": 8, "title": "Hold Strong",
        "safety": "Breathe through every hold.", "default_level": "standard",
        "art": ["base": "https://actifit.io/img/arena/moves/",
                "moves": ["wall-sit": ["still": "https://actifit.io/img/arena/moves/wall-sit.svg",
                                       "loop": "https://actifit.io/img/arena/moves/wall-sit.webp",
                                       "loop_sm": "https://actifit.io/img/arena/moves/wall-sit-sm.webp"],
                          "plank": ["loop": "http://example.com/plank.webp"]]],
        "levels": [
            "easy": ["moves": [
                ["key": "wall-sit", "name": "Wall sit", "focus": "Quads",
                 "dose": ["type": "hold", "value": 20, "sets": 2, "rest_s": 30], "cues": ["Back flat on the wall"]]]],
            "standard": ["moves": [
                ["key": "wall-sit", "name": "Wall sit", "focus": "Quads",
                 "dose": ["type": "hold", "value": 30, "sets": 3, "rest_s": 30], "cues": ["Back flat on the wall"]],
                ["key": "plank", "name": "Side plank", "focus": "Core",
                 "dose": ["type": "hold", "value": 20, "per_side": true], "cues": ["Stack your feet"]],
                ["key": "nameless", "dose": ["type": "reps", "value": 5], "cues": []],
                ["key": "Bad Key", "name": "Bad", "dose": ["type": "reps", "value": 5]]]],
            "extreme": ["moves": [["key": "x", "name": "X", "dose": ["type": "reps", "value": 1]]]]],
        "i18n": ["ar": ["title": "اصمد", "moves": ["wall-sit": ["name": "الجلوس على الحائط"]]],
                 "pt-PT": ["safety": "Respire em cada isometria."]]]

    func testServedRoutineParsesLevelsArtAndTranslations() {
        let doc = ArenaRoutineDoc(json: holdStrongJson)!
        XCTAssertEqual(doc.id, "hold_strong_v1")
        XCTAssertEqual(doc.version, 2)
        XCTAssertEqual(doc.levelNames, ["easy", "standard"])   // unknown levels are ignored
        XCTAssertEqual(doc.resolvedLevel(nil), "standard")
        XCTAssertEqual(doc.resolvedLevel("hard"), "standard")
        XCTAssertEqual(doc.resolvedLevel("easy"), "easy")

        let std = doc.routine(level: nil, language: "en_US")
        XCTAssertEqual(std.moves.map { $0.key }, ["wall-sit", "plank"])   // nameless and bad keys skipped
        XCTAssertEqual(std.minutes, 8)
        XCTAssertEqual(std.safety, "Breathe through every hold.")
        XCTAssertEqual(std.moves[0].dose, ArenaRoutine.Dose(kind: .hold, value: 30, perSide: false, sets: 3, restSeconds: 30))
        XCTAssertEqual(std.moves[0].loopURL?.absoluteString, "https://actifit.io/img/arena/moves/wall-sit.webp")
        XCTAssertEqual(std.moves[0].loopSmallURL?.absoluteString, "https://actifit.io/img/arena/moves/wall-sit-sm.webp")
        XCTAssertNil(std.moves[1].loopURL)   // https only
        XCTAssertEqual(ArenaText.dose(std.moves[0].dose), "3 × Hold 30 s")
        XCTAssertEqual(ArenaText.doseWithRest(std.moves[0].dose), "3 × Hold 30 s\n30 s rest between sets")
        XCTAssertEqual(ArenaText.doseWithRest(std.moves[1].dose), "Hold 20 s each side")
        // Daily Hops serves reps with sets: the sets and the rest show, as on Android.
        let hops = ArenaRoutine.Dose(kind: .reps, value: 10, perSide: true, sets: 5, restSeconds: 30)
        XCTAssertEqual(ArenaText.dose(hops), "5 × 10 each side")
        XCTAssertEqual(ArenaText.doseWithRest(hops), "5 × 10 each side\n30 s rest between sets")
        XCTAssertEqual(ArenaText.dose(ArenaRoutine.Dose(kind: .reps, value: 10, perSide: false, sets: 3, restSeconds: 0)), "3 × 10 reps")
        XCTAssertEqual(ArenaText.dose(std.moves[1].dose), "Hold 20 s each side")

        XCTAssertEqual(doc.routine(level: "easy", language: "en").moves.first?.dose.value, 20)

        // All or nothing: Arabic covers one move's name only, so the whole routine stays English.
        let ar = doc.routine(level: nil, language: "ar_LB")
        XCTAssertEqual(ar.moves.map { $0.name }, ["Wall sit", "Side plank"])
        XCTAssertEqual(ar.safety, "Breathe through every hold.")
        XCTAssertTrue(ar.english)
        XCTAssertTrue(std.english)
        XCTAssertTrue(ArenaRoutine.mobility.english)
        // Safety alone doesn't cover the moves either.
        XCTAssertEqual(doc.routine(level: nil, language: "pt-PT").safety, "Breathe through every hold.")

        // A full translation of the level shown is used, for every field.
        var full = holdStrongJson
        full["i18n"] = ["ar": ["title": "اصمد", "safety": "تنفّس", "moves": [
            "wall-sit": ["name": "الجلوس على الحائط", "focus": "الفخذ", "cues": ["الظهر على الحائط"]],
            "plank": ["name": "بلانك جانبي", "focus": "الجذع", "cues": ["القدمان فوق بعض"]]]]]
        let fullAr = ArenaRoutineDoc(json: full)!.routine(level: nil, language: "ar")
        XCTAssertFalse(fullAr.english)
        XCTAssertEqual(fullAr.moves.map { $0.name }, ["الجلوس على الحائط", "بلانك جانبي"])
        XCTAssertEqual(fullAr.safety, "تنفّس")
        // Coverage is per level shown: the easy level (wall sit only) is covered too.
        XCTAssertFalse(ArenaRoutineDoc(json: full)!.routine(level: "easy", language: "ar").english)
        // The title counts too, even though the app doesn't show it (same rule as the web).
        var noTitle = full
        var arText = (full["i18n"] as! [String: [String: Any]])["ar"]!
        arText["title"] = nil
        noTitle["i18n"] = ["ar": arText]
        XCTAssertTrue(ArenaRoutineDoc(json: noTitle)!.routine(level: nil, language: "ar").english)

        // No usable default_level: the first level there is, in easy / standard / hard order.
        var noDefault = holdStrongJson
        noDefault["default_level"] = "extreme"
        XCTAssertEqual(ArenaRoutineDoc(json: noDefault)!.defaultLevel, "easy")

        XCTAssertNil(ArenaRoutineDoc(json: ["id": "empty", "levels": [:]]))
        XCTAssertNil(ArenaRoutineDoc(json: ["levels": holdStrongJson["levels"]!]))
    }

    func testLanguagePicking() {
        XCTAssertEqual(ArenaRoutineDoc.pickLanguage("pt_PT", among: ["pt-PT", "pt"]), "pt-pt")
        XCTAssertEqual(ArenaRoutineDoc.pickLanguage("pt-BR", among: ["pt"]), "pt")
        XCTAssertEqual(ArenaRoutineDoc.pickLanguage("pt-BR", among: ["pt-PT"]), "pt-pt")
        XCTAssertEqual(ArenaRoutineDoc.pickLanguage("ar", among: ["ar"]), "ar")
        XCTAssertNil(ArenaRoutineDoc.pickLanguage("en_GB", among: ["en", "ar"]))
        XCTAssertNil(ArenaRoutineDoc.pickLanguage("de", among: ["ar"]))
    }

    func testHoldPlanStepsAndCountdown() {
        let plan = ArenaHoldPlan(ArenaRoutine.Dose(kind: .hold, value: 30, perSide: true, sets: 2, restSeconds: 20))
        XCTAssertEqual(plan.steps.map { $0.phase }, [.hold(set: 1, side: .left), .switchSides, .hold(set: 1, side: .right), .rest,
                                                    .hold(set: 2, side: .left), .switchSides, .hold(set: 2, side: .right)])
        let total = plan.steps.reduce(0) { $0 + $1.seconds }
        XCTAssertEqual(total, 30 + 5 + 30 + 20 + 30 + 5 + 30)
        XCTAssertEqual(plan.position(after: 0)?.index, 0)
        XCTAssertEqual(plan.position(after: 0)?.remaining, 30)
        XCTAssertEqual(plan.position(after: 29.5)?.remaining, 1)
        XCTAssertEqual(plan.position(after: 30)?.index, 1)
        XCTAssertEqual(plan.position(after: 30)?.remaining, 5)
        XCTAssertNil(plan.position(after: Double(total)))

        // One set: no rest after it.
        let single = ArenaHoldPlan(ArenaRoutine.Dose(kind: .hold, value: 45, perSide: false, sets: 1, restSeconds: 30))
        XCTAssertEqual(single.steps, [ArenaHoldPlan.Step(phase: .hold(set: 1, side: nil), seconds: 45)])
        XCTAssertEqual(ArenaHoldClock.text(65), "1:05")
    }

    func testCheckinOpJson() {
        XCTAssertEqual(ArenaLogic.opJson(ArenaLogic.opCheckin, challengeId: "def_mobility_14d"),
                       "{\"op\":\"checkin\",\"v\":1,\"challenge_id\":\"def_mobility_14d\"}")
        XCTAssertEqual(ArenaLogic.opJson("join", challengeId: "a@b"), "{\"op\":\"join\",\"v\":1,\"challenge_id\":\"a@b\"}")
    }

    /// Retro review I2 (#54): numbers that would trap Int() never crash the routine player.
    func testArenaNumbersNeverTrap() {
        XCTAssertEqual(arenaInt("nan"), 0)
        XCTAssertEqual(arenaInt("inf"), 0)
        XCTAssertEqual(arenaInt("-inf"), 0)
        XCTAssertEqual(arenaInt(1e300), 1_000_000_000)
        XCTAssertEqual(arenaInt("1e300"), 1_000_000_000)
        XCTAssertEqual(arenaInt(-1e300), -1_000_000_000)
        XCTAssertEqual(arenaInt(NSNumber(value: 12.7)), 12)
        XCTAssertEqual(arenaInt("30"), 30)
        XCTAssertEqual(arenaInt(nil), 0)
        XCTAssertEqual(arenaInt(Double.nan), 0)        // a served threshold of "nan" (ArenaText prize line)
        XCTAssertEqual(arenaInt(Double.infinity), 0)
    }

    /// Retro review I2: a claim refused with a reason code says why, in words.
    func testSignupLinkRefusalReadsTheReason() {
        let saved = UserDefaults.standard.string(forKey: "Localizr_current_locale")
        defer { UserDefaults.standard.set(saved, forKey: "Localizr_current_locale") }
        UserDefaults.standard.removeObject(forKey: "Localizr_current_locale")
        XCTAssertEqual(SignupLinks.refusal(["error": "not eligible", "reason": "not_enough_reports"]),
                       "You need 6 rewarded activity reports in the last 60 days to claim.")
        XCTAssertEqual(SignupLinks.refusal(["error": "not eligible", "reason": "promo_account"]),
                       "Accounts created with a signup code can't claim signup links.")
        for code in ["account_too_new", "cooldown", "unused_codes", "signups_closed", "banned", "blocked", "account_unverified"] {
            XCTAssertNotNil(SignupLinksText.reason(code), code)
        }
        // A reason this build doesn't know: the server's own text, as before.
        XCTAssertEqual(SignupLinks.refusal(["error": "not eligible", "reason": "something_new"]), "not eligible")
        XCTAssertNil(SignupLinks.refusal(["status": "success"]))
    }


    /// Hostile served numbers parse to bounded doses (Android's MAX_DOSE_VALUE 3600, MAX_SETS 20).
    func testServedDoseNumbersAreBounded() {
        var json = holdStrongJson
        json["version"] = "nan"
        json["minutes"] = 1e300
        json["levels"] = ["standard": ["moves": [
            ["key": "wall-sit", "name": "Wall sit", "dose": ["type": "reps", "value": 1e300, "sets": "inf", "rest_s": "1e300"]],
            ["key": "plank", "name": "Plank", "dose": ["type": "hold", "value": "nan", "sets": 50, "rest_s": -5]]]]]
        guard let doc = ArenaRoutineDoc(json: json) else { return XCTFail("doc") }
        XCTAssertEqual(doc.version, 0)
        let r = doc.routine(level: nil, language: "en")
        XCTAssertEqual(r.moves.map { $0.dose.value }, [3600, 0])
        XCTAssertEqual(r.moves.map { $0.dose.sets }, [1, 20])
        XCTAssertEqual(r.moves.map { $0.dose.restSeconds }, [3600, 0])
    }

}
