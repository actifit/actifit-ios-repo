//
//  BadgeWaveTests.swift
//  ActifitTests
//

import XCTest

/// The evolving badges' parsing and display rules (BadgeWave.swift), against replies shaped
/// like the live /badgeCatalog and /badgeProgress.
final class BadgeWaveTests: XCTestCase {

    private func json(_ s: String) -> [String: Any] {
        return try! JSONSerialization.jsonObject(with: s.data(using: .utf8)!) as! [String: Any]
    }

    private lazy var catalog = BadgeCatalog(json: json("""
    {"families":[
      {"id":"explorer","name":"Explorer","desc":"Try different activity types.","unit":"activity types","tiers":[
        {"level":2,"badge":"explorer_lev_2","target":10,"tier":"silver","art":"/img/badges/explorer_lev_2.png"},
        {"level":1,"badge":"explorer_lev_1","target":5,"tier":"bronze","art":"/img/badges/explorer_lev_1.png"},
        {"level":3,"badge":"explorer_lev_3","target":20,"tier":"gold","art":"/img/badges/explorer_lev_3.png"}]},
      {"id":"broken","tiers":[]}],
     "limited":[{"id":"endorphin_rush","badge":"endorphin_rush","name":"Endorphin Rush","desc":"d","unit":"report days",
       "target":20,"from":"2026-11-21T00:00:00Z","until":"2026-12-31T23:59:59Z",
       "claim_until":"2027-01-07T23:59:59.000Z","art":"/img/badges/endorphin_rush.png"}]}
    """))!

    private func progress(_ families: String, limited: String = "[]") -> BadgeProgress? {
        return BadgeProgress(json: json("{\"status\":\"success\",\"user\":\"u\",\"families\":\(families),\"limited\":\(limited)}"))
    }

    private var explorer: BadgeFamily { return catalog.families[0] }
    private var rush: LimitedBadge { return catalog.limited[0] }

    private func date(_ s: String) -> Date { return ArenaLogic.parseDate(s)! }

    func testCatalogParsesSortsTiersAndDropsEmptyFamilies() {
        XCTAssertEqual(catalog.families.map { $0.id }, ["explorer"])
        XCTAssertEqual(explorer.tiers.map { $0.level }, [1, 2, 3])
        XCTAssertEqual(explorer.tiers[2].tier, .gold)
        XCTAssertEqual(rush.target, 20)
        XCTAssertNotNil(rush.until)
        XCTAssertNotNil(rush.claimUntil)   // fractional seconds
    }

    func testFamiliesWithRepeatedOrMissingLevelsOrNoTargetAreSkipped() {
        func tier(_ level: Int, _ target: String = "1") -> String {
            return "{\"level\":\(level),\"badge\":\"b\(level)\",\"target\":\(target),\"art\":\"/img/badges/b.png\"}"
        }
        func family(_ id: String, _ tiers: [String]) -> String {
            return "{\"id\":\"\(id)\",\"tiers\":[\(tiers.joined(separator: ","))]}"
        }
        let fams = [family("ok", [tier(2, "10"), tier(1, "5")]),
                    family("repeat", [tier(1), tier(1)]),
                    family("gap", [tier(1), tier(3)]),
                    family("from2", [tier(2)]),
                    family("notarget", [tier(1), tier(2, "null")]),
                    family("textarget", [tier(1, "\"5\"")]),
                    family("zerotarget", [tier(1, "0")]),
                    family("negtarget", [tier(1, "-5")])]
        let c = BadgeCatalog(json: json("{\"families\":[\(fams.joined(separator: ","))]}"))!
        XCTAssertEqual(c.families.map { $0.id }, ["ok"])
        XCTAssertEqual(c.families[0].tiers.map { $0.target }, [5, 10])
    }

    func testErrorReplyIsNotProgress() {
        XCTAssertNil(BadgeProgress(json: ["status": "error"]))
    }

    func testArtURLPrefixesTheSite() {
        XCTAssertEqual(BadgeLogic.artURL("/img/badges/x.png")?.absoluteString, "https://actifit.io/img/badges/x.png")
        XCTAssertEqual(BadgeLogic.artURL("https://cdn.example/x.png")?.absoluteString, "https://cdn.example/x.png")
        XCTAssertNil(BadgeLogic.artURL(""))
    }

    func testClaimableNextTier() {
        let p = progress(#"[{"id":"explorer","value":14,"claimedLevel":0,"next":{"level":1,"badge":"explorer_lev_1","target":5,"claimable":true}}]"#)!
        let c = BadgeLogic.card(explorer, p.families["explorer"])
        XCTAssertEqual(c.shownLevel, 1)
        XCTAssertTrue(c.claimable)
        XCTAssertTrue(c.artLit)
        XCTAssertEqual(c.fraction, 1)
        XCTAssertFalse(c.maxed)
    }

    func testInProgressTierIsGreyWithPartialBar() {
        let p = progress(#"[{"id":"explorer","value":14,"claimedLevel":2,"next":{"level":3,"badge":"explorer_lev_3","target":20,"claimable":false}}]"#)!
        let c = BadgeLogic.card(explorer, p.families["explorer"])
        XCTAssertEqual(c.shownLevel, 3)
        XCTAssertFalse(c.artLit)
        XCTAssertEqual(c.fraction, 0.7, accuracy: 0.0001)
        XCTAssertEqual(c.claimedLevel, 2)
    }

    func testMaxedFamily() {
        let p = progress(#"[{"id":"explorer","value":25,"claimedLevel":3,"next":null}]"#)!
        let c = BadgeLogic.card(explorer, p.families["explorer"])
        XCTAssertTrue(c.maxed)
        XCTAssertEqual(c.shownLevel, 3)
        XCTAssertTrue(c.artLit)
        XCTAssertFalse(c.claimable)
    }

    func testNoProgressShowsFirstTier() {
        let c = BadgeLogic.card(explorer, nil)
        XCTAssertEqual(c.shownLevel, 1)
        XCTAssertFalse(c.claimable)
        XCTAssertEqual(c.fraction, 0)
    }

    func testFractionClampsAndHandlesZeroTarget() {
        XCTAssertEqual(BadgeLogic.fraction(30, 20), 1)
        XCTAssertEqual(BadgeLogic.fraction(-1, 20), 0)
        XCTAssertEqual(BadgeLogic.fraction(0, 0), 0)
        XCTAssertEqual(BadgeLogic.fraction(1, 0), 1)
    }

    func testLimitedPhases() {
        XCTAssertEqual(BadgeLogic.phase(rush, now: date("2026-11-20T12:00:00Z")), .upcoming)
        XCTAssertEqual(BadgeLogic.phase(rush, now: date("2026-12-01T12:00:00Z")), .earning)
        XCTAssertEqual(BadgeLogic.phase(rush, now: date("2026-12-31T23:59:59Z")), .earning)
        XCTAssertEqual(BadgeLogic.phase(rush, now: date("2027-01-03T00:00:00Z")), .claimWindow)
        XCTAssertEqual(BadgeLogic.phase(rush, now: date("2027-01-08T00:00:00Z")), .closed)
    }

    func testLimitedCardShowsFromOpeningUntilClaimDeadline() {
        XCTAssertFalse(BadgeLogic.showsLimited(rush, now: date("2026-11-20T00:00:00Z")))
        XCTAssertTrue(BadgeLogic.showsLimited(rush, now: date("2026-12-01T12:00:00Z")))
        XCTAssertTrue(BadgeLogic.showsLimited(rush, now: date("2027-01-03T00:00:00Z")))
        XCTAssertFalse(BadgeLogic.showsLimited(rush, now: date("2027-01-08T00:00:00Z")))
    }

    func testHeldBadgesInCatalogOrderWithEveryTier() {
        let ids = BadgeLogic.heldIds(try! JSONSerialization.jsonObject(with: Data("""
        [{"user":"u","badge":"endorphin_rush"},{"user":"u","badge":"iso"},
         {"user":"u","badge":"explorer_lev_2"},{"user":"u","badge":"explorer_lev_1"}]
        """.utf8)))
        let held = catalog.held(ids)
        XCTAssertEqual(held.map { $0.name }, ["Explorer I", "Explorer II", "Endorphin Rush"])   // "iso" is not a wave badge
        XCTAssertEqual(held[1].art, "/img/badges/explorer_lev_2.png")
        XCTAssertTrue(catalog.held(BadgeLogic.heldIds(nil)).isEmpty)
        XCTAssertEqual([1, 2, 3, 4, 5, 9].map(BadgeLogic.roman), ["I", "II", "III", "IV", "V", "IX"])
    }

    func testClaimedRecordMatchesAndroid() {
        XCTAssertEqual(BadgeLogic.claimedJson("explorer_lev_1"), #"{"claimed_badge":"explorer_lev_1"}"#)
    }

    func testClaimableCount() {
        let p = progress(#"[{"id":"explorer","value":14,"claimedLevel":0,"next":{"level":1,"badge":"explorer_lev_1","target":5,"claimable":true}},{"id":"on_fire","value":4,"claimedLevel":0,"next":{"level":1,"badge":"on_fire_lev_1","target":7,"claimable":false}}]"#,
                         limited: #"[{"id":"endorphin_rush","value":20,"target":20,"open":true,"claimed":false,"claimable":true}]"#)!
        XCTAssertEqual(BadgeLogic.claimableCount(p), 2)
    }

    func testClaimReplies() {
        XCTAssertEqual(BadgeLogic.classifyClaim(["status": "success", "badge": "explorer_lev_1"]), .success)
        XCTAssertEqual(BadgeLogic.classifyClaim(["status": "success", "already": true]), .success)
        XCTAssertEqual(BadgeLogic.classifyClaim(["status": "error", "reason": "already_claimed"]), .success)
        XCTAssertEqual(BadgeLogic.classifyClaim(["status": "error", "reason": "previous_level"]), .refused("previous_level"))
        XCTAssertEqual(BadgeLogic.classifyClaim(["status": "error"]), .refused(nil))
        XCTAssertEqual(BadgeLogic.classifyClaim(["success": false, "message": "Token is not valid"]), .auth)
        XCTAssertEqual(BadgeLogic.classifyClaim(["error": "Authentication failed. Key not found"]), .auth)
        XCTAssertEqual(BadgeLogic.classifyClaim(["success": false, "message": "Auth token is not provided"]), .auth)
        XCTAssertEqual(BadgeLogic.classifyClaim(nil), .unknown)
        XCTAssertEqual(BadgeLogic.classifyClaim([:]), .unknown)
    }

    /// Only an expired or missing session sends the user to log in again; other refusals
    /// (which a new login can't fix) are plain failures.
    func testOtherAuthRefusalsAreNotSessionExpiry() {
        XCTAssertEqual(BadgeLogic.classifyClaim(["error": "User mismatch"]), .refused(nil))
        XCTAssertEqual(BadgeLogic.classifyClaim(["error": "Invalid token payload"]), .refused(nil))
        XCTAssertEqual(BadgeLogic.classifyClaim(["success": false, "message": "Something else"]), .refused(nil))
        XCTAssertFalse(SessionReply.isExpired(["error": "User mismatch"]))
        XCTAssertFalse(SessionReply.isExpired(["success": true, "message": "Token is not valid"]))
        XCTAssertTrue(SessionReply.isExpired(["success": false, "message": "Token is not valid"]))
        XCTAssertTrue(SessionReply.isExpired(["error": "Authentication failed. Key not found"]))
        XCTAssertTrue(SessionReply.isExpired(["success": false, "message": "TOKEN IS NOT VALID"]))
    }

    /// Real replies come through JSONSerialization (booleans as NSNumber).
    func testParsedRepliesClassifyTheSame() throws {
        func parse(_ s: String) throws -> [String: Any]? {
            return try JSONSerialization.jsonObject(with: s.data(using: .utf8)!) as? [String: Any]
        }
        XCTAssertFalse(BadgeLogic.storedByThisClaim(try parse(#"{"status":"success","already":true}"#)))
        XCTAssertTrue(BadgeLogic.storedByThisClaim(try parse(#"{"status":"success","badge":"explorer_lev_2"}"#)))
        XCTAssertEqual(BadgeLogic.classifyClaim(try parse(#"{"success":false,"message":"Token is not valid"}"#)), .auth)
        XCTAssertEqual(BadgeLogic.classifyClaim(try parse(#"{"error":"User mismatch"}"#)), .refused(nil))
    }

    /// A badge that was already held got its on-chain record the first time.
    func testOnlyANewClaimIsRecordedOnChain() {
        XCTAssertTrue(BadgeLogic.storedByThisClaim(["status": "success", "badge": "explorer_lev_2"]))
        XCTAssertTrue(BadgeLogic.storedByThisClaim(["status": "success", "already": false]))
        XCTAssertFalse(BadgeLogic.storedByThisClaim(["status": "success", "already": true]))
        XCTAssertFalse(BadgeLogic.storedByThisClaim(["status": "error", "reason": "already_claimed"]))
        XCTAssertFalse(BadgeLogic.storedByThisClaim(nil))
    }

    func testRefusalMessages() {
        XCTAssertEqual(BadgeLogic.refusalText("requirements"), BadgeText.errRequirements)
        XCTAssertEqual(BadgeLogic.refusalText("previous_level"), BadgeText.errPreviousLevel)
        XCTAssertEqual(BadgeLogic.refusalText("closed"), BadgeText.errClosed)
        XCTAssertEqual(BadgeLogic.refusalText(nil), BadgeText.errGeneric)
    }

    func testValueTextGroupsNumbers() {
        XCTAssertEqual(BadgeLogic.number(1_000_000, locale: Locale(identifier: "en_US")), "1,000,000")
        XCTAssertEqual(BadgeLogic.number(97094.9, locale: Locale(identifier: "en_US")), "97,094")
    }

    func testValueTextStopsAtTheTarget() {
        XCTAssertEqual(BadgeText.value(14, 5, "activity types"), "5 / 5 activity types")
        XCTAssertEqual(BadgeText.value(3, 20, "report days"), "3 / 20 report days")
    }

    func testUnitAndDescFallBackToTheCatalog() {
        XCTAssertEqual(BadgeText.unit("no_such_badge", "widgets"), "widgets")
        XCTAssertEqual(BadgeText.desc("no_such_badge", "Do things."), "Do things.")
    }

    func testWindowDatesReadInUTC() {
        // 23:59:59Z is already Jan 1 east of UTC; the label must still say Dec 31.
        XCTAssertTrue(BadgeText.shortDate(rush.until!).contains("31"))
    }

    /// Badges are cosmetic: no copy may promise AFIT or read like a payout.
    func testNoRewardLanguage() {
        let copy = [BadgeText.title, BadgeText.claim, BadgeText.claimOk("Explorer"), BadgeText.allTiers, BadgeText.limitedTag,
                    BadgeText.errRequirements, BadgeText.errGeneric].joined(separator: " ").lowercased()
        for word in ["afit", "reward", "win", "prize", "earn afit"] {
            XCTAssertFalse(copy.contains(word), word)
        }
    }

    // MARK: Badges to claim (/badgeClaimable)

    func testClaimableCountOnlyFromASuccessReply() {
        XCTAssertEqual(BadgeLogic.claimableCount(json("""
        {"status":"success","user":"alice","count":3,"badges":[{"badge":"on_fire_lev_1","name":"On Fire level 1"}]}
        """)), 3)
        XCTAssertEqual(BadgeLogic.claimableCount(json(#"{"status":"success","count":0,"badges":[]}"#)), 0)
        // Anything else means no card, never a guessed count.
        XCTAssertNil(BadgeLogic.claimableCount(json(#"{"status":"error","count":3}"#)))
        XCTAssertNil(BadgeLogic.claimableCount(json(#"{"status":"success"}"#)))
        XCTAssertNil(BadgeLogic.claimableCount(json(#"{"error":"Not found"}"#)))
        XCTAssertNil(BadgeLogic.claimableCount(nil))
        XCTAssertEqual(BadgeLogic.claimableCount(json(#"{"status":"success","count":-2}"#)), 0)
    }

    func testBadgesLinkUser() {
        XCTAssertEqual(BadgeLogic.badgesUser(fromURL: "https://actifit.io/alice?tab=badges"), "alice")
        XCTAssertEqual(BadgeLogic.badgesUser(fromURL: "https://www.actifit.io/@Alice?tab=badges"), "alice")
        XCTAssertEqual(BadgeLogic.badgesUser(fromURL: " https://actifit.io/alice/?x=1&tab=badges "), "alice")
        XCTAssertNil(BadgeLogic.badgesUser(fromURL: "https://actifit.io/alice"))
        XCTAssertNil(BadgeLogic.badgesUser(fromURL: "https://actifit.io/alice?tab=wallet"))
        XCTAssertNil(BadgeLogic.badgesUser(fromURL: "https://actifit.io/arena/abc?tab=badges"))
        XCTAssertNil(BadgeLogic.badgesUser(fromURL: "https://evil.example/alice?tab=badges"))
        XCTAssertNil(BadgeLogic.badgesUser(fromURL: "https://actifit.io/?tab=badges"))
        XCTAssertNil(BadgeLogic.badgesUser(fromURL: nil))
    }

    func testReadyLevelsCountsEveryReachedTier() {
        // 14 of 5 and 10 reached, nothing claimed: two claims, as /badgeClaimable counts them.
        var p = progress(#"[{"id":"explorer","value":14,"claimedLevel":0,"next":{"level":1,"badge":"explorer_lev_1","target":5,"claimable":true}}]"#)!
        XCTAssertEqual(BadgeLogic.readyLevels(explorer, p.families["explorer"]), [1, 2])
        p = progress(#"[{"id":"explorer","value":14,"claimedLevel":1,"next":{"level":2,"badge":"explorer_lev_2","target":10,"claimable":true}}]"#)!
        XCTAssertEqual(BadgeLogic.readyLevels(explorer, p.families["explorer"]), [2])
        p = progress(#"[{"id":"explorer","value":7,"claimedLevel":1,"next":{"level":2,"badge":"explorer_lev_2","target":10,"claimable":false}}]"#)!
        XCTAssertEqual(BadgeLogic.readyLevels(explorer, p.families["explorer"]), [])
        XCTAssertEqual(BadgeLogic.readyLevels(explorer, nil), [])
        // The server's word wins when its value lags the catalog's target.
        p = progress(#"[{"id":"explorer","value":4,"claimedLevel":0,"next":{"level":1,"badge":"explorer_lev_1","target":5,"claimable":true}}]"#)!
        XCTAssertEqual(BadgeLogic.readyLevels(explorer, p.families["explorer"]), [1])
        // Exactly on a target counts as reached (target <= value).
        p = progress(#"[{"id":"explorer","value":10,"claimedLevel":0,"next":{"level":1,"badge":"explorer_lev_1","target":5,"claimable":true}}]"#)!
        XCTAssertEqual(BadgeLogic.readyLevels(explorer, p.families["explorer"]), [1, 2])
    }

    /// Parity with the bot and Android: counting stops at the first tier not reached, even if a
    /// later tier's target is lower (no live family has one today).
    func testReadyLevelsStopAtTheFirstTierNotReached() {
        let odd = BadgeCatalog(json: json("""
        {"families":[{"id":"odd","name":"Odd","tiers":[
          {"level":1,"badge":"odd_lev_1","target":5},{"level":2,"badge":"odd_lev_2","target":30},
          {"level":3,"badge":"odd_lev_3","target":8}]}],"limited":[]}
        """))!.families[0]
        let p = progress(#"[{"id":"odd","value":10,"claimedLevel":0,"next":{"level":1,"badge":"odd_lev_1","target":5,"claimable":true}}]"#)!
        XCTAssertEqual(BadgeLogic.readyLevels(odd, p.families["odd"]), [1])
    }

    func testCardCopy() {
        let saved = UserDefaults.standard.string(forKey: "Localizr_current_locale")
        defer { UserDefaults.standard.set(saved, forKey: "Localizr_current_locale") }
        UserDefaults.standard.removeObject(forKey: "Localizr_current_locale")
        XCTAssertEqual(BadgeText.cardTitle, "Badges to claim")
        XCTAssertEqual(BadgeText.cardBody(1), "You have a badge ready to claim.")
        XCTAssertEqual(BadgeText.cardBody(3), "You have 3 badges ready to claim.")
        XCTAssertEqual(BadgeText.cardClaimNow, "Claim now")
        XCTAssertEqual(BadgeText.levelsReady(2), "2 levels ready: claim them one at a time.")
        let copy = [BadgeText.cardTitle, BadgeText.cardBody(3), BadgeText.cardClaimNow].joined(separator: " ").lowercased()
        for word in ["afit", "reward", "prize"] { XCTAssertFalse(copy.contains(word), word) }
    }

    /// Resolution 2027 (holiday phase 2), exactly as the live /badgeCatalog sends it: it needs
    /// no new app code, only the limited card every build since Endorphin Rush has.
    func testResolution2027FromTheLiveCatalog() {
        let c = BadgeCatalog(json: json("""
        {"families":[],"limited":[{"id":"new_year_resolution_2027","badge":"new_year_resolution_2027",
          "name":"Resolution 2027","desc":"Limited edition: post reports on 7 different days from 1 to 10 January 2027. Claimable until a week after.",
          "unit":"report days","target":7,"from":"2027-01-01T00:00:00Z","until":"2027-01-10T23:59:59Z",
          "claim_until":"2027-01-17T23:59:59.000Z","art":"/img/badges/new_year_resolution_2027.png"}]}
        """))!
        let r = c.limited[0]
        XCTAssertFalse(r.grantedOnPurchase)
        XCTAssertFalse(BadgeLogic.showsLimited(r, now: date("2026-12-31T23:59:59Z")))
        XCTAssertEqual(BadgeLogic.phase(r, now: date("2027-01-01T00:00:00Z")), .earning)
        XCTAssertEqual(BadgeLogic.phase(r, now: date("2027-01-10T23:59:59Z")), .earning)
        XCTAssertEqual(BadgeLogic.phase(r, now: date("2027-01-11T00:00:00Z")), .claimWindow)
        XCTAssertTrue(BadgeLogic.showsLimited(r, now: date("2027-01-17T23:59:59Z")))
        XCTAssertFalse(BadgeLogic.showsLimited(r, now: date("2027-01-18T00:00:00Z")))
        let p = progress("[]", limited: """
        [{"id":"new_year_resolution_2027","value":3,"target":7,"open":true,"claimed":false,"claimable":false}]
        """)
        XCTAssertEqual(p?.limited["new_year_resolution_2027"]?.claimable, false)
    }
}
