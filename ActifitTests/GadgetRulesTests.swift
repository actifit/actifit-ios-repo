//
//  GadgetRulesTests.swift
//  ActifitTests
//
//  Mirrors Android's GadgetTest: the operations must stay what the web signs, and the confirm
//  replies must be read the same way.
//

import XCTest

final class GadgetRulesTests: XCTestCase {

    private func opsJson(_ op: HiveOp) -> String {
        return HiveTransaction(refBlockNum: 1, refBlockPrefix: 1, expiration: 0, operations: [op]).operationsJson
    }

    private func json(_ op: HiveOp) -> String {
        if case let .customJson(_, _, _, json) = op { return json }
        return ""
    }

    func testBuyMatchesTheWebOperation() {
        XCTAssertEqual(opsJson(GadgetOps.buy(user: "alice", gadgetId: "g1")),
                       "[[\"custom_json\",{\"required_auths\":[],\"required_posting_auths\":[\"alice\"],\"id\":\"actifit\","
                        + "\"json\":\"{\\\"transaction\\\": \\\"buy-gadget\\\", \\\"gadget\\\": \\\"g1\\\"}\"}]]")
    }

    func testActivateCarriesTheBeneficiaryOnlyWhenGiven() {
        XCTAssertEqual(json(GadgetOps.activate(user: "alice", gadgetId: "g1", benefic: "")),
                       "{\"transaction\": \"activate-gadget\" , \"gadget\": \"g1\"}")
        XCTAssertEqual(json(GadgetOps.activate(user: "alice", gadgetId: "g1", benefic: "bob")),
                       "{\"transaction\": \"activate-gadget\" , \"gadget\": \"g1\", \"benefic\": \"bob\"}")
    }

    func testDeactivateMatchesTheWebOperation() {
        XCTAssertEqual(json(GadgetOps.deactivate(user: "alice", gadgetId: "g1")),
                       "{\"transaction\": \"deactivate-gadget\" , \"gadget\": \"g1\"}")
    }

    func testHiveBuyIsATransferToTheMarketWithTheGadgetMemo() throws {
        XCTAssertEqual(opsJson(GadgetOps.buyWithHive(user: "alice", market: "actifit.market", gadgetId: "g1",
                                                     amount: try HiveAmount.format(12.3456, symbol: "HIVE"))),
                       "[[\"transfer\",{\"from\":\"alice\",\"to\":\"actifit.market\",\"amount\":\"12.346 HIVE\",\"memo\":\"buy-gadget:g1\"}]]")
    }

    func testOnlyAnExplicitSuccessCounts() {
        XCTAssertEqual(GadgetReply.classify(["status": "success"]), .ok)
        XCTAssertEqual(GadgetReply.classify(["status": "Success"]), .ok)
        XCTAssertEqual(GadgetReply.classify(["success": true]), .ok)
        XCTAssertEqual(GadgetReply.classify([:]), .failed)
        XCTAssertEqual(GadgetReply.classify(["status": "failed"]), .failed)
        XCTAssertEqual(GadgetReply.classify(["status": "error"]), .failed)   // on-chain verification failed
    }

    func testSuccessFalseWithoutDetailIsAnExpiredSession() {
        XCTAssertEqual(GadgetReply.classify(["success": false]), .session)
    }

    func testKeyRotationGatesWin() {
        XCTAssertEqual(GadgetReply.classify(["success": false, "code": "KEY_ROTATION_HOLD"]), .gate)
        XCTAssertEqual(GadgetReply.classify(["error": "x", "code": "KEY_ROTATION_RECOMMENDED"]), .gate)
    }

    func testKnownRefusalsAreNamed() {
        XCTAssertEqual(GadgetReply.classify(["error": "User does not have enough AFIT funds to buy this gadget"]), .insufficientAfit)
        XCTAssertEqual(GadgetReply.classify(["error": "Another AFIT transaction for this account is being processed. Please try again in a moment."]), .busy)
        XCTAssertEqual(GadgetReply.classify(["error": "Product not found"]), .unavailable)
        XCTAssertEqual(GadgetReply.classify(["error": "Error performing buy action"]), .failed)
        XCTAssertEqual(GadgetReply.classify(["error": "trx already exists"]), .failed)
    }

    func testAlreadyProcessedIsRecognised() {
        XCTAssertTrue(GadgetReply.alreadyProcessed("trx already exists"))
        XCTAssertTrue(GadgetReply.alreadyProcessed("Transaction already verified"))
        XCTAssertFalse(GadgetReply.alreadyProcessed("Product not found"))
    }
}

final class GadgetDisplayTests: XCTestCase {

    func testKnownBoostTypes() {
        XCTAssertEqual(GadgetDisplay.boost(amount: "10", type: "percent_reward", unit: "AFIT", toFriend: false),
                       "+ 10 % AFIT rewards per report to you")
        XCTAssertEqual(GadgetDisplay.boost(amount: "5", type: "unit", unit: "AFIT", toFriend: true),
                       "+ 5 AFIT rewards per report to a friend")
    }

    /// A seasonal boost type this build doesn't know never shows its raw name.
    func testUnknownBoostTypeHasNoRawText() {
        let line = GadgetDisplay.boost(amount: "3", type: "streak_percent_ladder", unit: "AFIT", toFriend: false)
        XCTAssertEqual(line, "+ 3 AFIT rewards per report to you")
        XCTAssertFalse(line.contains("streak_percent_ladder"))
    }

    func testMissingAmount() {
        XCTAssertEqual(GadgetDisplay.boost(amount: "", type: "x", unit: "AFIT", toFriend: false), "AFIT rewards per report to you")
        XCTAssertEqual(GadgetDisplay.boost(amount: "<null>", type: "x", unit: "", toFriend: true), "Rewards per report to a friend")
    }

    /// The whole line is translated (boost_match_note, to_you, to_friend), as on Android.
    func testBoostLineTemplate() {
        let de = "+ _AMOUNT_ _TYPE_ _UNIT_ Belohnungen pro Bericht _RECIPIENT_"
        XCTAssertEqual(GadgetDisplay.boostLine(template: de, amount: "10", type: "percent_reward", unit: "AFIT", recipient: "an dich"),
                       "+ 10 % AFIT Belohnungen pro Bericht an dich")
        XCTAssertEqual(GadgetDisplay.boostLine(template: de, amount: "", type: "x", unit: "AFIT", recipient: "an dich"),
                       "AFIT Belohnungen pro Bericht an dich")
        XCTAssertEqual(GadgetDisplay.boostLine(template: de, amount: "<null>", type: "x", unit: "", recipient: "an dich"),
                       "Belohnungen pro Bericht an dich")
        XCTAssertEqual(GadgetDisplay.boost(amount: "null", type: "x", unit: "AFIT", toFriend: false), "AFIT rewards per report to you")
        XCTAssertEqual(GadgetDisplay.bundleLine(["Snowshoes", "Skis"]), "Includes: Snowshoes, Skis")
    }

    /// Every translation starts with "+ _AMOUNT_" (dropped when there's no amount) and leaves
    /// no placeholder behind, whatever the boost.
    func testBoostLineInEveryLanguage() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Actifit/Controllers")
        for l in ["ar", "de", "hi", "it", "ko", "nl", "pt-PT", "yo"] {
            let url = dir.appendingPathComponent("\(l).lproj/Localizable.strings")
            let s = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], l)
            let t = try XCTUnwrap(s["boost_match_note"], l)
            XCTAssertTrue(t.hasPrefix("+ _AMOUNT_"), l)
            XCTAssertNotNil(s["to_you"], l)
            XCTAssertNotNil(s["to_friend"], l)
            XCTAssertTrue(s["gadget_bundle_includes"]?.contains("%1$@") == true, l)
            for amount in ["", "5"] {
                let line = GadgetDisplay.boostLine(template: t, amount: amount, type: "percent_reward", unit: "AFIT", recipient: "R")
                XCTAssertFalse(line.contains("_"), l + ": " + line)
            }
        }
    }

    private func utc(_ s: String) -> Date { return GadgetDisplay.date(s)! }

    func testDates() {
        XCTAssertEqual(GadgetDisplay.date("2026-12-20"), utc("2026-12-20T00:00:00Z"))
        XCTAssertNotNil(GadgetDisplay.date("2027-01-05T23:59:59Z"))
        XCTAssertNotNil(GadgetDisplay.date("2027-01-05T23:59:59.000Z"))
        XCTAssertNil(GadgetDisplay.date("soon"))
        XCTAssertNil(GadgetDisplay.date(nil))
    }

    /// Start inclusive, end exclusive; a seasonal gadget without a window isn't on sale.
    func testSaleWindow() {
        let start = utc("2026-12-20T00:00:00Z"), end = utc("2027-01-06T00:00:00Z")
        XCTAssertFalse(GadgetDisplay.onSale(specialEvent: true, start: start, end: end, now: start.addingTimeInterval(-1)))
        XCTAssertTrue(GadgetDisplay.onSale(specialEvent: true, start: start, end: end, now: start))
        XCTAssertTrue(GadgetDisplay.onSale(specialEvent: true, start: start, end: end, now: end.addingTimeInterval(-1)))
        XCTAssertFalse(GadgetDisplay.onSale(specialEvent: true, start: start, end: end, now: end))
        XCTAssertFalse(GadgetDisplay.onSale(specialEvent: true, start: nil, end: nil, now: start))
        // As the bot: a special event with an end but no start is on sale until the end.
        XCTAssertTrue(GadgetDisplay.onSale(specialEvent: true, start: nil, end: end, now: start))
        XCTAssertFalse(GadgetDisplay.onSale(specialEvent: true, start: nil, end: end, now: end))
        XCTAssertFalse(GadgetDisplay.onSale(specialEvent: true, start: start, end: nil, now: start))
        XCTAssertTrue(GadgetDisplay.onSale(specialEvent: false, start: nil, end: nil, now: start))
        XCTAssertFalse(GadgetDisplay.onSale(specialEvent: false, start: start, end: nil, now: start.addingTimeInterval(-1)))
        XCTAssertEqual(GadgetDisplay.lastSaleMoment(end), utc("2027-01-05T23:59:59Z"))
    }

    /// By /activeCosmetics id, never by name, and only until `until`.
    func testSnowGlobe() {
        let now = utc("2026-12-24T12:00:00Z")
        XCTAssertTrue(GadgetDisplay.hasSnowGlobe([["id": "snow_globe", "kind": "frame", "until": "2027-01-05T00:00:00Z"]], now: now))
        XCTAssertTrue(GadgetDisplay.hasSnowGlobe([["id": "snow_globe", "kind": "frame"]], now: now))
        XCTAssertFalse(GadgetDisplay.hasSnowGlobe([["id": "snow_globe", "kind": "frame", "until": "2026-12-24T00:00:00Z"]], now: now))
        XCTAssertFalse(GadgetDisplay.hasSnowGlobe([["id": "Snow Globe", "kind": "frame"]], now: now))
        XCTAssertFalse(GadgetDisplay.hasSnowGlobe([["id": "other"]], now: now))
        XCTAssertFalse(GadgetDisplay.hasSnowGlobe(["status": "error"], now: now))
        XCTAssertFalse(GadgetDisplay.hasSnowGlobe(nil, now: now))
    }

    func testRefusalReasons() {
        for r in ["inactive", "not_started", "ended", "no_sale_window", "sold_out", "max_per_user", "requirements",
                  "requirements_unavailable", "max_active"] {
            XCTAssertNotNil(GadgetReply.refusal(r), r)
        }
        XCTAssertNil(GadgetReply.refusal("something_new"))
        XCTAssertEqual(GadgetReply.classify(["status": "error", "reason": "sold_out", "error": "Sold out"]), .unavailable)
        XCTAssertEqual(GadgetReply.classify(["ok": false, "reason": "ended"]), .unavailable)
        // Any reason code is a refusal, known to this build or not (e.g. already_active, invalid).
        XCTAssertEqual(GadgetReply.classify(["error": "This gadget is already active", "reason": "already_active"]), .unavailable)
        XCTAssertEqual(GadgetReply.classify(["status": "error", "reason": "weird", "error": "x"]), .unavailable)
        XCTAssertEqual(GadgetReply.classify(["status": "success", "reason": "x"]), .ok)
    }

    func testSeasonalSnowRule() {
        let products: [[String: Any]] = [["_id": "xmas1", "specialevent": true], ["_id": "plain", "specialevent": false], ["_id": "old"]]
        XCTAssertTrue(GadgetDisplay.hasSeasonalActive(own: ["own": [["gadget": "xmas1", "status": "active"]]], products: products))
        XCTAssertTrue(GadgetDisplay.hasSeasonalActive(own: [["gadget": "xmas1"]], products: products))
        XCTAssertFalse(GadgetDisplay.hasSeasonalActive(own: ["own": [["gadget": "xmas1", "status": "bought"]]], products: products))
        XCTAssertFalse(GadgetDisplay.hasSeasonalActive(own: ["own": [["gadget": "plain"], ["gadget": "old"]]], products: products))
        XCTAssertFalse(GadgetDisplay.hasSeasonalActive(own: nil, products: products))
        XCTAssertFalse(GadgetDisplay.hasSeasonalActive(own: ["own": [["gadget": "xmas1"]]], products: nil))
    }

    func testHolidaySaleSnow() {
        let now = utc("2026-12-24T00:00:00Z")
        let open = (specialEvent: true, start: Optional(utc("2026-12-20")), end: Optional(utc("2027-01-06")))
        let over = (specialEvent: true, start: Optional(utc("2025-12-20")), end: Optional(utc("2026-01-06")))
        let plain = (specialEvent: false, start: Optional<Date>.none, end: Optional<Date>.none)
        XCTAssertTrue(GadgetDisplay.holidaySaleOn([plain, open], now: now))
        XCTAssertFalse(GadgetDisplay.holidaySaleOn([plain, over], now: now))
        XCTAssertFalse(GadgetDisplay.holidaySaleOn([], now: now))
    }

    func testArenaChallengeRequirement() {
        XCTAssertEqual(GadgetDisplay.requirement(item: "Arena Challenge", level: "", count: "1", isAfit: false),
                       "Finish 1 Arena challenge")
        XCTAssertEqual(GadgetDisplay.requirement(item: "Arena Challenge", level: "", count: "3", isAfit: false),
                       "Finish 3 Arena challenges")
        XCTAssertTrue(GadgetDisplay.checkedByServer(item: "Arena Challenge"))
        XCTAssertFalse(GadgetDisplay.checkedByServer(item: "User Rank"))
        XCTAssertEqual(GadgetDisplay.requirement(item: "User Rank", level: "30", count: "", isAfit: false),
                       "User Rank > 30")
        XCTAssertEqual(GadgetDisplay.requirement(item: "Ranker Tree", level: "1", count: "2", isAfit: false),
                       "At least 2 Ranker Tree - L1 Consumed")
    }

    func testImageURL() {
        XCTAssertEqual(GadgetDisplay.imageURL("tree.png")?.absoluteString, "https://actifit.io/img/gadgets/tree.png")
        let full = "https://actifit.io/img/gadgets/holiday-2026/snow-globe.png"
        XCTAssertEqual(GadgetDisplay.imageURL(full)?.absoluteString, full)
        XCTAssertNil(GadgetDisplay.imageURL(""))
        XCTAssertNil(GadgetDisplay.imageURL(nil))
    }

    func testServerTextIsShownAsIs() {
        XCTAssertEqual(GadgetReply.serverText(["error": " A gadget you were given cannot be gifted on ", "reason": "invalid"]),
                       "A gadget you were given cannot be gifted on")
        XCTAssertEqual(GadgetReply.serverText(["error": "User & friend cannot be the same account"]),
                       "User & friend cannot be the same account")
        XCTAssertNil(GadgetReply.serverText(["error": ""]))
        XCTAssertNil(GadgetReply.serverText(["error": true]))
        XCTAssertNil(GadgetReply.serverText(["status": "success"]))
    }

    func testRefundPending() {
        XCTAssertTrue(GadgetReply.refundPending(["error": "Sold out. Your HIVE payment will be refunded", "reason": "sold_out", "refund_pending": true]))
        XCTAssertFalse(GadgetReply.refundPending(["error": "x", "reason": "requirements_unavailable"]))
        XCTAssertFalse(GadgetReply.refundPending(["refund_pending": "true"]))
    }

    func testFriendOnlyForBoughtCopies() {
        XCTAssertTrue(GadgetDisplay.needsFriend(friendRewarding: false, giftPair: true, hasOwnIdleCopy: true))
        XCTAssertTrue(GadgetDisplay.needsFriend(friendRewarding: true, giftPair: false, hasOwnIdleCopy: true))
        // Only gift copies left: they activate alone, whatever the gadget.
        XCTAssertFalse(GadgetDisplay.needsFriend(friendRewarding: true, giftPair: true, hasOwnIdleCopy: false))
        XCTAssertFalse(GadgetDisplay.needsFriend(friendRewarding: false, giftPair: false, hasOwnIdleCopy: true))
    }

    func testSelfGift() {
        XCTAssertTrue(GadgetReply.isSelfGift(user: "vevita", friend: "@VeVita "))
        XCTAssertTrue(GadgetReply.isSelfGift(user: "vevita", friend: " ve vita"))
        XCTAssertFalse(GadgetReply.isSelfGift(user: "vevita", friend: "mcfarhat"))
        XCTAssertFalse(GadgetReply.isSelfGift(user: "vevita", friend: ""))
    }

    private func key(_ name: String, seasonal: Bool = false, level: Int = 1, price: Double = 10) -> GadgetDisplay.SortKey {
        return GadgetDisplay.SortKey(seasonalOnSale: seasonal, level: level, price: price, name: name)
    }

    func testMarketSort() {
        let items = [key("ranker", level: 2, price: 50), key("Skis", seasonal: true, level: 3, price: 30),
                     key("boot", level: 1, price: 50), key("Globe", seasonal: true, level: 1, price: 80)]
        func names(_ s: GadgetDisplay.MarketSort) -> [String] {
            return GadgetDisplay.sorted(items, by: s) { $0 }.map { $0.name }
        }
        XCTAssertEqual(names(.seasonal), ["Globe", "Skis", "boot", "ranker"])
        XCTAssertEqual(names(.priceLow), ["Skis", "boot", "ranker", "Globe"])
        XCTAssertEqual(names(.priceHigh), ["Globe", "boot", "ranker", "Skis"])
        XCTAssertEqual(names(.name), ["boot", "Globe", "ranker", "Skis"])
        XCTAssertEqual(GadgetDisplay.MarketSort(rawValue: "priceHigh"), .priceHigh)
        XCTAssertEqual(GadgetDisplay.MarketSort.all.count, 4)
    }

    func testSnowCrystal() {
        let r: CGFloat = 8
        let s = GadgetDisplay.crystalSegments(r: r)
        XCTAssertEqual(s.count, 18)   // 6 arms + 12 branch strokes
        let arms = s.filter { $0.0 == .zero }
        XCTAssertEqual(arms.count, 6)
        for arm in arms { XCTAssertEqual(hypot(arm.1.x, arm.1.y), r, accuracy: 0.001) }
        for b in s where b.0 != .zero {
            XCTAssertEqual(hypot(b.0.x, b.0.y), 0.6 * r, accuracy: 0.001)
            XCTAssertEqual(hypot(b.1.x - b.0.x, b.1.y - b.0.y), 0.35 * r, accuracy: 0.001)
        }
        XCTAssertEqual(GadgetDisplay.crystalStroke(r: 3.5), 1)
        XCTAssertEqual(GadgetDisplay.crystalStroke(r: 8), 1.28, accuracy: 0.001)
    }

    func testSnowSpreadsAcrossTheWidth() {
        let n = 28, w: CGFloat = 390
        for i in 0..<n {
            let x0 = GadgetDisplay.columnX(i, of: n, jitter: 0, width: w)
            let x1 = GadgetDisplay.columnX(i, of: n, jitter: 1, width: w)
            XCTAssertEqual(x0, CGFloat(i) * w / CGFloat(n), accuracy: 0.001)
            XCTAssertLessThan(x1, CGFloat(i + 1) * w / CGFloat(n))
        }
    }

    func testCardLines() {
        XCTAssertEqual(GadgetDisplay.maxPerUser(3), 3)
        XCTAssertEqual(GadgetDisplay.maxPerUser(NSNumber(value: 2)), 2)
        XCTAssertEqual(GadgetDisplay.maxPerUser("1"), 1)
        XCTAssertEqual(GadgetDisplay.maxPerUser(nil), 0)
        XCTAssertEqual(GadgetDisplay.maxPerUser(NSNull()), 0)
        XCTAssertEqual(GadgetDisplay.maxPerUser(-1), 0)
        XCTAssertNil(GadgetDisplay.limitLine(0))
        XCTAssertEqual(GadgetDisplay.limitLine(3), "\u{1F464} Limit: 3 per person")
        XCTAssertEqual(GadgetDisplay.limitedLine(lastDay: "5 Jan"), "\u{2744}\u{FE0F} Limited, until 5 Jan")
        XCTAssertEqual(GadgetDisplay.limitedLine(lastDay: nil), "\u{2744}\u{FE0F} Limited")
        XCTAssertEqual(GadgetDisplay.badgeLine("Yule Log"), "\u{1F3C5} Comes with the limited Yule Log badge")
        XCTAssertTrue(GadgetDisplay.giftLine().contains("a copy you bought"))
    }

    func testMarketLink() {
        XCTAssertTrue(GadgetDisplay.isMarketLink("https://actifit.io/market"))
        XCTAssertTrue(GadgetDisplay.isMarketLink("https://www.actifit.io/market/"))
        XCTAssertFalse(GadgetDisplay.isMarketLink("https://actifit.io/marketplace"))
        XCTAssertFalse(GadgetDisplay.isMarketLink("https://evil.io/market"))
        XCTAssertFalse(GadgetDisplay.isMarketLink(nil))
    }

    func testPurchaseGrantedBadge() {
        let yule = LimitedBadge(json: ["id": "yule_log_2026", "name": "Yule Log", "granted": "purchase",
                                       "art": "/img/badges/yule_log_2026.png"])
        XCTAssertEqual(yule?.grantedOnPurchase, true)
        XCTAssertEqual(LimitedBadge(json: ["id": "new_year_resolution_2027", "target": 7])?.grantedOnPurchase, false)
    }

    /// Retro review I2: every tie-break of the Market sort, and stability.
    func testMarketSortTieBreaks() {
        func names(_ items: [GadgetDisplay.SortKey], _ s: GadgetDisplay.MarketSort) -> [String] {
            return GadgetDisplay.sorted(items, by: s) { $0 }.map { $0.name }
        }
        // Seasonal: same flag, then level, then name (any case).
        XCTAssertEqual(names([key("b", seasonal: true, level: 2), key("a", seasonal: true, level: 2), key("z", seasonal: true, level: 1)], .seasonal),
                       ["z", "a", "b"])
        // Price: same price, lower level first, either direction.
        XCTAssertEqual(names([key("hi", level: 3, price: 10), key("lo", level: 1, price: 10)], .priceLow), ["lo", "hi"])
        XCTAssertEqual(names([key("hi", level: 3, price: 10), key("lo", level: 1, price: 10)], .priceHigh), ["lo", "hi"])
        // Name: same name ignoring case, lower level first.
        XCTAssertEqual(names([key("Boot", level: 2), key("boot", level: 1)], .name), ["boot", "Boot"])
        // Full ties keep the server's order.
        XCTAssertEqual(names([key("x"), key("X"), key("x")], .name), ["x", "X", "x"])
        let same = [key("first", price: 5), key("second", price: 5)]
        XCTAssertEqual(names(same, .priceLow), ["first", "second"])
        XCTAssertEqual(names(same, .priceHigh), ["first", "second"])
    }

    /// Retro review I1 (HIGH): owning a copy no longer settles a purchase on record, since a second
    /// copy can be bought. Only a bought count above the record's own does.
    func testPurchaseSettledOnlyWhenTheBoughtCountGrows() {
        XCTAssertFalse(GadgetPurchase.settled(ownedBefore: 1, ownedNow: 1))   // the second copy's payment is pending
        XCTAssertTrue(GadgetPurchase.settled(ownedBefore: 1, ownedNow: 2))
        XCTAssertFalse(GadgetPurchase.settled(ownedBefore: 0, ownedNow: 0))
        XCTAssertTrue(GadgetPurchase.settled(ownedBefore: 0, ownedNow: 1))
        // Count unknown when signed: never settled by the count, only by the server's success.
        XCTAssertFalse(GadgetPurchase.settled(ownedBefore: GadgetPurchase.unknownCount, ownedNow: 5))
        // A record from before the count was kept: as before, any owned copy settles it.
        XCTAssertTrue(GadgetPurchase.settled(ownedBefore: nil, ownedNow: 1))
        XCTAssertFalse(GadgetPurchase.settled(ownedBefore: nil, ownedNow: 0))
    }

    /// Retro reviews of #56: a copy used up between the two list fetches is in both lists, and
    /// received gifts aren't bought copies.
    func testBoughtCopiesCountEachRowOnce() {
        let id = "5f1b2c3d4e5f6a7b8c9d0e1f"
        let rows: [[String: Any]] = [
            ["_id": "a", "gadget": id, "status": "active"],
            ["_id": "a", "gadget": id, "status": "consumed"],   // the same copy, seen in both lists
            ["_id": "b", "gadget": id, "status": "bought"],
            ["_id": "c", "gadget": id, "source": "gift"],
            ["_id": "d", "gadget": "other"],
            ["gadget": id],                                        // no _id: still counted
        ]
        XCTAssertEqual(GadgetPurchase.boughtCopies(rows, gadgetId: id), 3)
        XCTAssertEqual(GadgetPurchase.boughtCopies([], gadgetId: id), 0)
    }


    /// The Resolution Ring (holiday phase 2): +3 % AFIT for 31 reports, 1 per person, on sale
    /// from 1 Jan. Every line comes from what the Market already draws.
    func testResolutionRingLines() {
        XCTAssertEqual(GadgetDisplay.boost(amount: "3", type: "percent_reward", unit: "AFIT", toFriend: false),
                       "+ 3 % AFIT rewards per report to you")
        XCTAssertEqual(GadgetDisplay.limitLine(GadgetDisplay.maxPerUser(1)), "\u{1F464} Limit: 1 per person")
        let start = utc("2027-01-01T00:00:00Z")
        XCTAssertFalse(GadgetDisplay.onSale(specialEvent: false, start: start, end: nil, now: start.addingTimeInterval(-1)))
        XCTAssertTrue(GadgetDisplay.onSale(specialEvent: false, start: start, end: nil, now: start))
        XCTAssertTrue(GadgetDisplay.onSale(specialEvent: true, start: start, end: utc("2027-02-01T00:00:00Z"), now: start))
    }

    /// Ember Streak (holiday phase 3): boost_condition "arena_checkin_day" reads as words; an
    /// unknown condition adds nothing, never its raw value.
    func testBoostCondition() {
        XCTAssertEqual(GadgetDisplay.boost(amount: "15", type: "percent_reward", unit: "AFIT", toFriend: false,
                                           condition: "arena_checkin_day"),
                       "+ 15 % AFIT rewards per report to you, only on days you check in to the Arena")
        let unknown = GadgetDisplay.boost(amount: "15", type: "percent_reward", unit: "AFIT", toFriend: false,
                                          condition: "moon_phase_full")
        XCTAssertEqual(unknown, "+ 15 % AFIT rewards per report to you")
        XCTAssertNil(GadgetDisplay.conditionText(nil))
        XCTAssertNil(GadgetDisplay.conditionText(""))
    }

    /// Sleigh Bell and Spotlight Star: reward_only, and granted copies (source "reward") are not
    /// purchases, like received gifts.
    func testRewardCopies() {
        XCTAssertEqual(GadgetDisplay.rewardOnlyLine(), "\u{1F381} Reward, not sold")
        XCTAssertTrue(GadgetDisplay.isGivenCopy(["source": "reward", "reward": "sleigh_bell"]))
        XCTAssertTrue(GadgetDisplay.isGivenCopy(["source": "gift"]))
        XCTAssertFalse(GadgetDisplay.isGivenCopy(["gadget": "g"]))
        let rows: [[String: Any]] = [["_id": "1", "gadget": "g"],
                                     ["_id": "2", "gadget": "g", "source": "reward", "reward_ref": "invitee:bob"],
                                     ["_id": "3", "gadget": "g", "source": "gift"]]
        XCTAssertEqual(GadgetPurchase.boughtCopies(rows, gadgetId: "g"), 1)
    }

    func testFlagAndBoostAmount() {
        XCTAssertTrue(GadgetDisplay.flag(true))
        XCTAssertTrue(GadgetDisplay.flag(NSNumber(value: 1)))
        XCTAssertTrue(GadgetDisplay.flag("true"))
        XCTAssertTrue(GadgetDisplay.flag("1"))
        XCTAssertFalse(GadgetDisplay.flag(nil))
        XCTAssertFalse(GadgetDisplay.flag(false))
        XCTAssertFalse(GadgetDisplay.flag("no"))
        XCTAssertFalse(GadgetDisplay.flag(NSNull()))
        XCTAssertEqual(GadgetDisplay.boostAmount(["boost_amount": 15]), "15")
        XCTAssertEqual(GadgetDisplay.boostAmount(["boost_amount": NSNull(), "boost_min_amount": 5]), "5")
        XCTAssertEqual(GadgetDisplay.boostAmount(["boost_amount": "", "boost_min_amount": "5"]), "5")
        XCTAssertEqual(GadgetDisplay.boostAmount(["boost_min_amount": 2.5]), "2.5")
        XCTAssertEqual(GadgetDisplay.boostAmount([:]), "")
    }

    /// The Snow Globe flakes' outline reaches 1 pt (dp on Android) past the white stroke each side.
    func testCrystalOutline() {
        XCTAssertEqual(GadgetDisplay.crystalOutline, 1)
    }
}
