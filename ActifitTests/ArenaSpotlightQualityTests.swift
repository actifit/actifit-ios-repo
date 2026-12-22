//
//  ArenaSpotlightQualityTests.swift
//  ActifitTests
//
//  "Share your check-in": the port of the Spotlight bot's quality check must give the bot's
//  verdict, and the composer must never offer Post for the untouched prefill.
//

import XCTest

final class ArenaSpotlightQualityTests: XCTestCase {

    private static let testsDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    private static let appDir = testsDir.deletingLastPathComponent().appendingPathComponent("Actifit/Controllers")

    // MARK: - Parity with the bot

    /// Every corpus line gets the JS verdict. arena_spotlight_corpus.jsonl is Android's (real
    /// wave/snap replies, junk, Android prefills); arena_spotlight_ios.jsonl adds the iOS prefills
    /// and the Unicode cases where Swift and ICU differ from JS (ci_scripts/arena_spotlight_ios_cases.py).
    func testMatchesTheBotOnTheCorpus() throws {
        for (file, minimum) in [("arena_spotlight_corpus.jsonl", 2000), ("arena_spotlight_ios.jsonl", 3000)] {
            let text = try String(contentsOf: ArenaSpotlightQualityTests.testsDir.appendingPathComponent(file), encoding: .utf8)
            var n = 0
            var bad: [String] = []
            for line in text.split(separator: "\n") where !line.isEmpty {
                let o = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: String])
                let t = try XCTUnwrap(o["t"]), want = try XCTUnwrap(o["r"])
                let got = ArenaSpotlightQuality.reason(t) ?? ""
                if got != want { bad.append("want '\(want)' got '\(got)': \(t)") }
                n += 1
            }
            XCTAssertGreaterThan(n, minimum, file)
            XCTAssertEqual(bad.count, 0, "\(file): \(n) cases, mismatches: \(bad.prefix(10))")
        }
    }

    // MARK: - The prefill

    private static let titles = ["14-Day Mobility Challenge", "Hold Strong", "Weekly Global Top-N",
                                 "Eighty Character Official Arena Title For Testing The Prefill Head Limits Ok Yes",
                                 "Move More! Challenge", "Stretch. Breathe. Repeat"]

    /// English (the app's fallback) plus every Localizable.strings that has the share strings.
    private func locales() throws -> [String: [String: String]] {
        var out = ["en": english]
        for l in ["ar", "de", "hi", "it", "ko", "nl", "pt-PT", "yo"] {
            let url = ArenaSpotlightQualityTests.appDir.appendingPathComponent("\(l).lproj/Localizable.strings")
            let d = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], l)
            for k in english.keys { XCTAssertNotNil(d[k], "\(l) lacks \(k)") }
            out[l] = d
        }
        return out
    }

    private let english = [
        "arena_share_head": "Day %1$ld/%2$ld of the %3$@ ✅",
        "arena_share_head_session": "Session %1$ld/%2$ld of the %3$@ ✅",
        "arena_share_join": "join me",
        "arena_level_easy": "Easy", "arena_level_standard": "Standard", "arena_level_hard": "Hard"
    ]

    private func prefill(_ s: [String: String], _ key: String, title: String, detail: String) -> String {
        let head = String(format: s[key] ?? "", 3, 14, title)
        return ArenaShare.body(head: head, detail: detail, joinMe: s["arena_share_join"] ?? "")
    }

    /// The text the composer opens with never qualifies, in any language, alone or pasted twice.
    func testTheUneditedPrefillNeverQualifies() throws {
        for (l, s) in try locales() {
            let std = s["arena_level_standard"] ?? "", hard = s["arena_level_hard"] ?? ""
            for key in ["arena_share_head", "arena_share_head_session"] {
                for title in ArenaSpotlightQualityTests.titles {
                    for detail in ["", "Plank Ladder (\(std))", "Wall Sit (\(hard))", "Hip Flow", "Hold Strong routine!",
                                   "Hold Strong routine (\(hard)).", ArenaShare.detail(title: "Hold Strong routine", levelLabel: hard)] {
                        let p = prefill(s, key, title: title, detail: detail)
                        XCTAssertFalse(ArenaSpotlightQuality.passes(p), "\(l): \(p)")
                        XCTAssertFalse(ArenaSpotlightQuality.passes(p + "\n" + p), "\(l): \(p)")
                        XCTAssertEqual(ArenaSpotlightQuality.hint(p), .more, "\(l): \(p)")
                        XCTAssertEqual(ArenaSpotlightQuality.hint(p, prefill: p), .more, "\(l): \(p)")
                    }
                }
            }
        }
    }

    /// The bot keeps a routine detail over 60 chars or with . ! ? (it reads like the user's own
    /// words), so that prefill can pass the bot by itself; the composer still asks for more.
    func testALongOrPunctuatedRoutineDetailIsNotTheUsersOwnText() {
        let mine = "My core is finally getting stronger after these two weeks of planks."
        for detail in ["Push It! Core Blast (Standard)",
                       "Full Body Strength Builder With Planks And Wall Sits For Everyone (Hard)"] {
            let p = ArenaShare.body(head: "Day 3/14 of the Hold Strong ✅", detail: detail, joinMe: "join me")
            XCTAssertEqual(ArenaSpotlightQuality.hint(p, prefill: p), .more, p)
            XCTAssertEqual(ArenaSpotlightQuality.hint(p + "\n" + p, prefill: p), .more, p)
            XCTAssertNil(ArenaSpotlightQuality.hint(p + " " + mine, prefill: p), p)
        }
    }

    /// As the bot: a detail that is a served routine's title (with its level) is prefill,
    /// whatever its punctuation.
    func testAServedRoutineTitleIsPrefillLikeTheBotsRoutineFiles() {
        let titles = ["Push It! Core Blast", "¡Empuja! Núcleo"]
        let p = ArenaShare.body(head: "Day 3/14 of the Hold Strong ✅", detail: "Push It! Core Blast (Standard)", joinMe: "join me")
        XCTAssertNotNil(ArenaSpotlightQuality.reason(p, titles: titles))
        XCTAssertNil(ArenaSpotlightQuality.reason(p))   // without the title, the 60-char / punctuation rule keeps it
        let es = ArenaShare.body(head: "Día 3/14: Hold Strong ✅", detail: "¡Empuja! Núcleo (Fácil).", joinMe: "únete")
            + " Hoy me sentí bien"
        XCTAssertNil(ArenaSpotlightQuality.reason(es))
        XCTAssertNotNil(ArenaSpotlightQuality.reason(es, titles: titles))
        XCTAssertNil(ArenaSpotlightQuality.reason(ArenaShare.body(head: "Day 3/14 of the Hold Strong ✅",
            detail: "Push It! Core Blast. My plank went way longer today and I feel so much stronger now", joinMe: "join me"),
            titles: titles))
    }

    func testAPrefillWithArabicIndicDigitsIsStillThePrefill() {
        let p = ArenaShare.body(head: "اليوم ٣/١٤ من Hold Strong ✅", detail: "", joinMe: "انضم إليّ")
        XCTAssertFalse(ArenaSpotlightQuality.passes(p))
        XCTAssertTrue(ArenaSpotlightQuality.passes(p + " My hips feel so much looser after this week, really enjoying it."))
    }

    /// Title plus level in any order or separator is prefill; text of the user's own is not.
    func testTitlePlusLevelAnyFormIsPrefillButOwnTextIsNot() {
        for detail in ["Hold Strong routine (Hard).", "Hold Strong routine!", "Hold Strong routine (Hard)…",
                       "Hold Strong routine · Hard!", "Hold Strong routine - Easy.", "Hard. Hold Strong routine",
                       "💪💪💪 Hold Strong routine (Standard)!!! 💪💪💪"] {
            let p = ArenaShare.body(head: "Day 3/14 of the Hold Strong ✅", detail: detail, joinMe: "join me") + " Felt good again today"
            XCTAssertNotNil(ArenaSpotlightQuality.reason(p), p)
        }
        let own = ArenaShare.body(head: "Day 3/14 of the Hold Strong ✅",
                                  detail: "Hold Strong routine (my plank felt great today, longest hold yet)", joinMe: "join me")
        XCTAssertNil(ArenaSpotlightQuality.reason(own))
    }

    /// Daily Hops (Feb 2027): its routine titles are prefill in every language, as the bot's.
    func testDailyHopsTitlesArePrefill() {
        for detail in ["Daily Hops routine (Hard)!", "Rutina Daily Hops · Difícil!", "روتين Daily Hops (صعب)…"] {
            let p = ArenaShare.body(head: "Day 3/28 of the Daily Hops ✅", detail: detail, joinMe: "join me") + " Felt good again today"
            XCTAssertNotNil(ArenaSpotlightQuality.reason(p), p)
        }
    }

    /// The bot strips "title + level" only for level names it knows: every app label must be one.
    func testEveryAppLevelLabelIsABotLevelName() throws {
        let bot = Set(ArenaSpotlightQuality.levelNames)
        for (l, s) in try locales() {
            for k in ["arena_level_easy", "arena_level_standard", "arena_level_hard"] {
                XCTAssertTrue(bot.contains(s[k] ?? ""), "\(l) \(k) = \(s[k] ?? "nil")")
            }
        }
    }

    func testThePrefillPlusARealSentencePasses() throws {
        let mine = "My hips feel so much looser after this week, really enjoying it."
        for (l, s) in try locales() {
            let p = prefill(s, "arena_share_head", title: "14-Day Mobility Challenge", detail: "Hip Flow")
            XCTAssertTrue(ArenaSpotlightQuality.passes(p + " " + mine), l)
            XCTAssertTrue(ArenaSpotlightQuality.passes(mine + "\n" + p), l)
            XCTAssertNil(ArenaSpotlightQuality.hint(p + " " + mine, prefill: p), l)
        }
    }

    // MARK: - Hints and scripts

    func testHintsMapTheBotsReasons() {
        let p = "Day 3/14 of the Hold Strong ✅ — join me: actifit.io/arena #actifit #actifitarena"
        XCTAssertNil(ArenaSpotlightQuality.hint("Planks felt much easier today, my core is finally getting stronger"))
        XCTAssertEqual(ArenaSpotlightQuality.hint(""), .more)
        XCTAssertEqual(ArenaSpotlightQuality.hint(p), .more)
        XCTAssertEqual(ArenaSpotlightQuality.hint(p + " Felt good"), .more)
        XCTAssertEqual(ArenaSpotlightQuality.hint("Glad I made it this week"), .more)
        XCTAssertEqual(ArenaSpotlightQuality.hint(p + " Nice post, thanks for sharing, keep it up! Great work"), .generic)
        XCTAssertEqual(ArenaSpotlightQuality.hint("great great great great great great great great"), .generic)
        XCTAssertEqual(ArenaSpotlightQuality.hint("lorem ipsum dolor sit amet consectetur adipiscing elit sed do"), .generic)
        XCTAssertEqual(ArenaSpotlightQuality.hint("asdf qwer zxcv hjkl uiop asdfgh qwerty zxcvb"), .real)
        XCTAssertEqual(ArenaSpotlightQuality.hint("baeiou teaoui miaeou souiea luoeai riaeou"), .real)
        // too few real words (no vowels): the bot says "too few words", so it reads as "write more"
        XCTAssertEqual(ArenaSpotlightQuality.hint("xkcd bcdf ghjkl mnpq rstvw xzbc dfgh brrr"), .more)
    }

    /// Han and Thai count 12 characters, Hangul and kana 8; Hindi is counted letter by letter.
    func testCJKKoreanAndHindiAreCountedLikeTheBot() {
        XCTAssertEqual(ArenaSpotlightQuality.reason("오늘 좋았어요"), ArenaSpotlightQuality.tooShort)
        XCTAssertNil(ArenaSpotlightQuality.reason("오늘 플랭크가 훨씬 쉬웠어요"))
        XCTAssertEqual(ArenaSpotlightQuality.reason("今天平板支撑轻松多了"), ArenaSpotlightQuality.tooShort)
        XCTAssertNil(ArenaSpotlightQuality.reason("今天平板支撑轻松多了，核心力量终于变强"))
        XCTAssertEqual(ArenaSpotlightQuality.reason("आज प्लैंक बहुत आसान लगा"), ArenaSpotlightQuality.tooShort)
        XCTAssertNil(ArenaSpotlightQuality.reason("आज प्लैंक बहुत आसान लगा, मेरी कोर अब पहले से ज़्यादा मज़बूत है"))
        let ko = ArenaShare.body(head: "Hold Strong 3/14일차 ✅", detail: "Hold Strong 루틴 (어려움)", joinMe: "함께해요")
        XCTAssertEqual(ArenaSpotlightQuality.hint(ko, prefill: ko), .more)
        XCTAssertNil(ArenaSpotlightQuality.hint(ko + " 오늘 플랭크가 훨씬 쉬웠어요 다리도 덜 아파요", prefill: ko))
    }

    // MARK: - ArenaShare

    func testSeriesId() {
        XCTAssertEqual(ArenaShare.seriesId(parentId: "def_mobility_14d", roundId: "def_mobility_14d@2026-12-07"), "def_mobility_14d")
        XCTAssertEqual(ArenaShare.seriesId(parentId: "", roundId: "hold_strong@2027-01-04"), "hold_strong")
        XCTAssertEqual(ArenaShare.seriesId(parentId: "", roundId: "weekly_top"), "weekly_top")
        XCTAssertEqual(ArenaShare.seriesId(parentId: "", roundId: "@odd"), "@odd")
    }

    func testBodyAndDetail() {
        XCTAssertEqual(ArenaShare.body(head: "Day 3/14 of the Hold Strong ✅", detail: "Hold Strong routine (Hard)", joinMe: "join me"),
                       "Day 3/14 of the Hold Strong ✅ Hold Strong routine (Hard) — join me: actifit.io/arena #actifit #actifitarena")
        XCTAssertEqual(ArenaShare.body(head: "Session 2/12 of the Hold Strong ✅", detail: " ", joinMe: "join me"),
                       "Session 2/12 of the Hold Strong ✅ — join me: actifit.io/arena #actifit #actifitarena")
        XCTAssertEqual(ArenaShare.detail(title: "Hold Strong routine", levelLabel: "Hard"), "Hold Strong routine (Hard)")
        XCTAssertEqual(ArenaShare.detail(title: "Hold Strong routine", levelLabel: nil), "Hold Strong routine")
        XCTAssertEqual(ArenaShare.detail(title: "", levelLabel: "Hard"), "Hard")
    }

    /// The bot matches on arena.round_id; the keys are sorted so a retry signs the same operation.
    func testMetadata() throws {
        let json = ArenaShare.metadata(seriesId: "hold_strong", roundId: "hold_strong@2027-01-04", day: 3, appVersion: "1.1.9")
        XCTAssertEqual(json, ArenaShare.metadata(seriesId: "hold_strong", roundId: "hold_strong@2027-01-04", day: 3, appVersion: "1.1.9"))
        let o = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(o["tags"] as? [String], ["hive-193552", "actifit", "actifitarena"])
        XCTAssertEqual(o["app"] as? String, "actifit")
        XCTAssertEqual(o["appVersion"] as? String, "1.1.9")
        let arena = try XCTUnwrap(o["arena"] as? [String: Any])
        XCTAssertEqual(arena["challenge_id"] as? String, "hold_strong")
        XCTAssertEqual(arena["round_id"] as? String, "hold_strong@2027-01-04")
        XCTAssertEqual(arena["day"] as? Int, 3)
        let bare = try XCTUnwrap(try JSONSerialization.jsonObject(
            with: Data(ArenaShare.metadata(seriesId: "a", roundId: "a", day: 1, appVersion: nil).utf8)) as? [String: Any])
        XCTAssertNil(bare["appVersion"])
    }

    func testPermlink() {
        let t = Date(timeIntervalSince1970: 1_765_353_600.5)   // 2025-12-10 08:00:00.500 UTC
        XCTAssertEqual(ArenaShare.permlink(.waves, user: "vevita", now: t), "wave-actifit-vevita20251210080000500z")
        XCTAssertEqual(ArenaShare.permlink(.snaps, user: "the.user", now: t), "snap-actifit-the-user20251210080000500z")
    }

    func testPickContainerPost() {
        let posts: [[String: Any]] = [
            ["author": "ecency.waves", "permlink": "announcement-new-feature", "parent_author": ""],
            ["author": "ecency.waves", "permlink": "waves-2026-12-14", "parent_author": ""],
            ["author": "someone", "permlink": "waves-fake"]
        ]
        XCTAssertEqual(ArenaShare.pickContainerPost(posts, container: .waves)?.permlink, "waves-2026-12-14")
        XCTAssertEqual(ArenaShare.pickContainerPost([posts[0]], container: .waves)?.permlink, "announcement-new-feature")
        XCTAssertNil(ArenaShare.pickContainerPost([posts[2]], container: .waves))
        XCTAssertNil(ArenaShare.pickContainerPost(posts, container: .snaps))
        XCTAssertEqual(ArenaShare.pickContainerPost([["author": "peak.snaps", "permlink": "snap-container-1"]], container: .snaps)?.author,
                       "peak.snaps")
    }

    /// A reply that may have landed is kept until it settles, so every later try re-sends it.
    func testAttemptIsKeptPerUserRoundAndDay() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ArenaShareTests"))
        defaults.removePersistentDomain(forName: "ArenaShareTests")
        let key = ArenaShare.sharedKey(user: "vevita", roundId: "hs@2027-01-04", day: "2027-01-06")
        XCTAssertNil(ArenaShare.attempt(for: key, in: defaults))
        let a = ArenaShare.Attempt(container: "peak.snaps", permlink: "snap-actifit-vevita20270106", parentAuthor: "peak.snaps",
                                   parentPermlink: "snap-container-1", body: "Planks felt easier today ✅")
        ArenaShare.setAttempt(a, for: key, in: defaults)
        XCTAssertEqual(ArenaShare.attempt(for: key, in: defaults), a)
        XCTAssertNil(ArenaShare.attempt(for: ArenaShare.sharedKey(user: "vevita", roundId: "hs@2027-01-04", day: "2027-01-08"), in: defaults))
        ArenaShare.setAttempt(nil, for: key, in: defaults)
        XCTAssertNil(ArenaShare.attempt(for: key, in: defaults))
    }

    /// JS toLowerCase writes a word-final Σ as ς; Swift's lowercased() doesn't.
    func testFinalSigmaLowercasesLikeJS() {
        XCTAssertEqual(ArenaSpotlightQuality.jsLowercased("ΟΔΟΣ ΣΑΣ Σ ΟΔΟΣ'Σ"), "οδος σας σ οδοσ'ς")
        XCTAssertEqual(ArenaSpotlightQuality.reason("ΣΑΣ ΕΥΧΑΡΙΣΤΩ ΓΙΑ ΤΗΝ ΠΡΟΚΛΗΣΗ ΣΑΣ ΣΑΣ ΣΑΣ σας σας σας"),
                       ArenaSpotlightQuality.repeatedWords)
    }

    func testSharedKeyAndReplyURL() {
        XCTAssertEqual(ArenaShare.sharedKey(user: "vevita", roundId: "hs@2027-01-04", day: "2027-01-06"),
                       "arena_shared_vevita_hs@2027-01-04_2027-01-06")
        XCTAssertEqual(ArenaShare.replyURL(.snaps, author: "vevita", permlink: "snap-x"), "https://peakd.com/@vevita/snap-x")
    }
}
