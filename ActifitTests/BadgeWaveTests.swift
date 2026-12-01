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

    func testLimitedCardVisibility() {
        let open = progress("[]", limited: #"[{"id":"endorphin_rush","value":3,"target":20,"open":true,"claimed":false,"claimable":false}]"#)!
        let shut = progress("[]", limited: #"[{"id":"endorphin_rush","value":3,"target":20,"open":false,"claimed":false,"claimable":false}]"#)!
        let held = progress("[]", limited: #"[{"id":"endorphin_rush","value":20,"target":20,"open":false,"claimed":true,"claimable":false}]"#)!
        let jan = date("2027-01-03T00:00:00Z")
        XCTAssertTrue(BadgeLogic.showsLimited(rush, open.limited["endorphin_rush"], now: jan))
        XCTAssertFalse(BadgeLogic.showsLimited(rush, shut.limited["endorphin_rush"], now: jan))
        XCTAssertTrue(BadgeLogic.showsLimited(rush, held.limited["endorphin_rush"], now: jan))
        XCTAssertFalse(BadgeLogic.showsLimited(rush, held.limited["endorphin_rush"], now: date("2027-02-01T00:00:00Z")))
        // Before its window opens it stays hidden, whatever the progress says.
        XCTAssertFalse(BadgeLogic.showsLimited(rush, open.limited["endorphin_rush"], now: date("2026-11-20T00:00:00Z")))
        XCTAssertFalse(BadgeLogic.showsLimited(rush, nil, now: date("2026-11-20T00:00:00Z")))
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
        XCTAssertEqual(BadgeLogic.classifyClaim(nil), .unknown)
        XCTAssertEqual(BadgeLogic.classifyClaim([:]), .unknown)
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
}
