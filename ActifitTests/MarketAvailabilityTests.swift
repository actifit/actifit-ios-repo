import XCTest

/// The Market's "Available to me" filter (MarketAvailability), on real API data: Fixtures/
/// market_products.json is /products as the app fetched it on 26 Dec 2026, and the two owned
/// lists are one account's /nonConsumedGadgetsByUser and /consumedGadgetsByUser rows (cut down to
/// the fields the app reads). The expected sets below come from running the website's own
/// isProductBuyable and eventSaleState (actifit-landingpage utils/marketCatalog.js) on the same
/// files, plus the per-person limit and the iOS listing rule.
final class MarketAvailabilityTests: XCTestCase {

    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures")

    private static func load(_ name: String) -> [[String: Any]] {
        let url = fixtures.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url),
              let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            XCTFail("can't read \(name)")
            return []
        }
        return rows
    }

    private static let products = load("market_products.json")
    private static let nonConsumed = load("market_nonconsumed.json")
    private static let consumed = load("market_consumed.json")

    private static func iso(_ s: String) -> Date { return ISO8601DateFormatter().date(from: s)! }
    private let boxingDay = MarketAvailabilityTests.iso("2026-12-26T12:00:00Z")

    private func product(_ id: String) -> [String: Any] {
        guard let p = MarketAvailabilityTests.products.first(where: { ($0["_id"] as? String) == id }) else {
            XCTFail("no product \(id) in the fixture")
            return [:]
        }
        return p
    }

    private func context(rank: Double = 0, afit: Double = 0, nonConsumed: [[String: Any]]? = [],
                         consumed: [[String: Any]]? = [], now: Date? = nil,
                         owned: [[String: Any]]? = nil) -> MarketAvailability.Context {
        return MarketAvailability.Context(userRank: rank, afitBalance: afit, nonConsumed: nonConsumed,
                                          consumed: consumed, now: now ?? boxingDay, owned: owned)
    }

    private func available(_ p: [String: Any], _ c: MarketAvailability.Context, server: Bool? = nil) -> Bool {
        return MarketAvailability.isAvailable(p, context: c, serverSaysBuyable: server)
    }

    // Fixture ids
    private let yuleLog = "6b2514ce78ec2d9a872a3170"        // seasonal, max_per_user 1, no requirements
    private let snowGlobe = "6b2d5cb7594470e55f09336b"      // seasonal, max_per_user 1
    private let snowshoes = "6b245bec74e7c4bdef8cd7f5"      // seasonal until 1 Mar 2027, max 2
    private let candle1 = "6b2514e478ec2d9a872a3171"        // on sale from 25 Dec
    private let candle2 = "6b2514e578ec2d9a872a3172"        // needs 1 Countdown Candle L1 used up
    private let sleighBell = "6b2d5cb6594470e55f093368"     // reward_only, no count
    private let spotlightStar = "6b2d5cb6594470e55f093369"  // reward_only
    private let sunglasses1 = "5db77716e279c25040134947"    // User Rank 30
    private let sunglasses2 = "5db7777ae279c25040134948"    // User Rank 30 + 2 Sunglasses L1 used up
    private let sportsHat3 = "5db77614e279c25040134946"     // 4 Sports Hat L2 used up
    private let waterBottle2 = "5db771a2e279c2504013493d"   // 2 Water Bottle L1 used up
    private let sportsHat1 = "5db7757fe279c25040134944"     // requirements: [{}]
    private let headband = "60631128eec3ac36600028ed"       // real product, {item: "AFIT", count: 50000}

    // MARK: The whole catalogue, against the website's rule

    /// What the iOS Market lists at all: active in-game gadgets, off sale only to their owner.
    private func listed(_ c: MarketAvailability.Context) -> [[String: Any]] {
        return MarketAvailabilityTests.products.filter { p in
            (p["type"] as? String) == "ingame" && (p["active"] as? Bool) == true
                && (MarketAvailability.onSale(p, now: c.now) || MarketAvailability.ownsSwitchableCopy(p, context: c))
        }
    }

    private func availableIds(_ c: MarketAvailability.Context) -> [String] {
        return listed(c).filter { available($0, c) }.compactMap { $0["_id"] as? String }.sorted()
    }

    func testCatalogueWithOwnedCopiesMatchesWebsite() {
        let c = context(rank: 50, afit: 0, nonConsumed: MarketAvailabilityTests.nonConsumed,
                        consumed: MarketAvailabilityTests.consumed)
        XCTAssertEqual(availableIds(c), [
            "5d9a43bb198d482ff0999fa2", "5d9a4842d819452ff074ddd6", "5db77368e279c2504013493f",
            "5db7747de279c25040134941", "5db7757fe279c25040134944", "5db775d5e279c25040134945",
            "5db77716e279c25040134947", "5db777c1e279c25040134949", "5db77920e279c2504013494a",
            "5db77a34e279c2504013494d", "5db77b45e279c25040134950", "5db77cb5e279c25040134953",
            "5dfbdb8bfb3ce020982828e6", "5dfbf173fb3ce020982828e7", "5dfbf5cefb3ce020982828e8",
            "6b245beb74e7c4bdef8cd7f4", "6b245bec74e7c4bdef8cd7f5", "6b245bec74e7c4bdef8cd7f6",
            "6b245bed74e7c4bdef8cd7f7", "6b2514ce78ec2d9a872a316f", "6b2514ce78ec2d9a872a3170",
            "6b2514e478ec2d9a872a3171", "6b2d5cb7594470e55f09336b"])
        // The filter really filters: the catalogue lists more than this.
        XCTAssertGreaterThan(listed(c).count, availableIds(c).count)
    }

    func testCatalogueForNewUserMatchesWebsite() {
        let c = context(rank: 20)
        XCTAssertEqual(availableIds(c), [
            "5d9a43bb198d482ff0999fa2", "5d9a4842d819452ff074ddd6", "5db7747de279c25040134941",
            "5db7757fe279c25040134944", "5db77920e279c2504013494a", "5db77b45e279c25040134950",
            "5db77cb5e279c25040134953", "5dfbdb8bfb3ce020982828e6", "5dfbf173fb3ce020982828e7",
            "5dfbf5cefb3ce020982828e8", "6b245beb74e7c4bdef8cd7f4", "6b245bec74e7c4bdef8cd7f5",
            "6b245bec74e7c4bdef8cd7f6", "6b245bed74e7c4bdef8cd7f7", "6b2514ce78ec2d9a872a316f",
            "6b2514ce78ec2d9a872a3170", "6b2514e478ec2d9a872a3171", "6b2d5cb7594470e55f09336b"])
    }

    func testCatalogueOnChristmasEveMatchesWebsite() {
        let c = context(rank: 30, now: MarketAvailabilityTests.iso("2026-12-24T12:00:00Z"))
        XCTAssertEqual(availableIds(c), [
            "5d9a43bb198d482ff0999fa2", "5d9a4842d819452ff074ddd6", "5db7747de279c25040134941",
            "5db7757fe279c25040134944", "5db77716e279c25040134947", "5db77920e279c2504013494a",
            "5db77a34e279c2504013494d", "5db77b45e279c25040134950", "5db77cb5e279c25040134953",
            "5dfbdb8bfb3ce020982828e6", "5dfbf173fb3ce020982828e7", "5dfbf5cefb3ce020982828e8",
            "6b245beb74e7c4bdef8cd7f4", "6b245bec74e7c4bdef8cd7f5", "6b245bec74e7c4bdef8cd7f6",
            "6b245bed74e7c4bdef8cd7f7", "6b2514ce78ec2d9a872a316f", "6b2514ce78ec2d9a872a3170"])
    }

    /// Every gadget with a copy not used up shows, whatever else is true of it.
    func testEveryOwnedCopyShows() {
        let c = context(rank: 0, nonConsumed: MarketAvailabilityTests.nonConsumed, consumed: MarketAvailabilityTests.consumed)
        let owned = Set(MarketAvailabilityTests.nonConsumed.compactMap { $0["gadget"] as? String })
        let catalogue = MarketAvailabilityTests.products.filter { owned.contains($0["_id"] as? String ?? "") }
        XCTAssertGreaterThan(catalogue.count, 10)
        for p in catalogue { XCTAssertTrue(available(p, c), "\(p["name"] ?? "") L\(p["level"] ?? "")") }
    }

    /// A reload whose owned list fails keeps the cards' last list (MarketViewController): every
    /// copy on it still shows, though the per-person count is unknown for that round.
    func testOwnedCopyShowsAfterFailedReload() {
        let kept = MarketAvailabilityTests.nonConsumed
        let failed = context(rank: 0, nonConsumed: nil, consumed: nil, owned: kept)
        let owned = Set(kept.compactMap { $0["gadget"] as? String })
        let catalogue = MarketAvailabilityTests.products.filter { owned.contains($0["_id"] as? String ?? "") }
        XCTAssertGreaterThan(catalogue.count, 10)
        for p in catalogue {
            XCTAssertTrue(available(p, failed), "\(p["name"] ?? "") L\(p["level"] ?? "")")
            XCTAssertTrue(MarketAvailability.ownsSwitchableCopy(p, context: failed))
        }
        // Both lists failed on a first load (nothing kept): nothing is owned, the limit is unknown.
        XCTAssertTrue(context(nonConsumed: nil, consumed: nil).owned.isEmpty)
        // Without a kept list, ownership is the loaded list.
        XCTAssertEqual(context(nonConsumed: kept).owned.count, kept.count)
        // An owned Arena gadget isn't asked about, loaded list or not.
        let own: [[String: Any]] = [["_id": "o", "gadget": "fixture_hold_strong_belt", "status": "bought"]]
        XCTAssertFalse(MarketAvailability.shouldAskServer(arenaGadget(), context: context(nonConsumed: nil, owned: own)))
        XCTAssertTrue(available(arenaGadget(), context(nonConsumed: nil, owned: own), server: false))
    }

    // MARK: On sale, stock, reward-only

    func testSaleWindow() {
        let candle = product(candle1)
        XCTAssertFalse(available(candle, context(now: MarketAvailabilityTests.iso("2026-12-24T23:59:59Z"))))
        XCTAssertTrue(available(candle, context(now: MarketAvailabilityTests.iso("2026-12-25T00:00:00Z"))))
        let shoes = product(snowshoes)
        XCTAssertTrue(available(shoes, context(now: MarketAvailabilityTests.iso("2027-02-28T23:59:59Z"))))
        XCTAssertFalse(available(shoes, context(now: MarketAvailabilityTests.iso("2027-03-01T00:00:00Z"))))
        // As the server: an unreadable start is not on sale; a seasonal gadget needs an end.
        var bad = shoes; bad["sale_start"] = "soon"
        XCTAssertFalse(available(bad, context()))
        var open = shoes; open["sale_end"] = nil
        XCTAssertFalse(available(open, context()))
        // Off sale but owned: it still shows (it can be switched on).
        let mine: [[String: Any]] = [["_id": "x1", "gadget": candle1, "status": "bought"]]
        XCTAssertTrue(available(candle, context(nonConsumed: mine, now: MarketAvailabilityTests.iso("2026-12-24T00:00:00Z"))))
    }

    func testRewardOnlyHiddenUnlessOwned() {
        for id in [sleighBell, spotlightStar] {
            let p = product(id)
            XCTAssertFalse(available(p, context()))
            let reward: [[String: Any]] = [["_id": "r1", "gadget": id, "status": "bought", "source": "reward"]]
            XCTAssertTrue(available(p, context(nonConsumed: reward)))
        }
    }

    func testOutOfStock() {
        var p = product(yuleLog)
        XCTAssertTrue(available(p, context()))
        p["count"] = 0
        XCTAssertFalse(available(p, context()))
        p["count"] = "0"
        XCTAssertFalse(available(p, context()))
        // A missing count is not "sold out" (website, Android).
        p["count"] = nil
        XCTAssertTrue(available(p, context()))
        // Sold out, but an owned copy can still be switched on.
        p["count"] = 0
        XCTAssertTrue(available(p, context(nonConsumed: [["_id": "a", "gadget": yuleLog, "status": "bought"]])))
    }

    // MARK: max_per_user (correction a: every copy but source "gift" counts)

    func testMaxPerUser() {
        let p = product(yuleLog)   // max_per_user 1
        let usedUp: [[String: Any]] = [["_id": "c1", "gadget": yuleLog, "status": "consumed"]]
        XCTAssertFalse(available(p, context(nonConsumed: [], consumed: usedUp)))
        // A received gift doesn't count toward the limit.
        let gift: [[String: Any]] = [["_id": "c1", "gadget": yuleLog, "status": "consumed", "source": "gift"]]
        XCTAssertTrue(available(p, context(nonConsumed: [], consumed: gift)))
        // A granted reward does.
        let reward: [[String: Any]] = [["_id": "c1", "gadget": yuleLog, "status": "consumed", "source": "reward"]]
        XCTAssertFalse(available(p, context(nonConsumed: [], consumed: reward)))
        // A list that didn't load: the count is unknown, so it shows and the server decides.
        XCTAssertTrue(available(p, context(nonConsumed: nil, consumed: usedUp)))
        XCTAssertTrue(available(p, context(nonConsumed: [], consumed: nil)))
        XCTAssertNil(MarketAvailability.limitCopies(p, context: context(nonConsumed: nil, consumed: usedUp)))
        // At the limit with a copy that can still be switched: it shows.
        let idle: [[String: Any]] = [["_id": "n1", "gadget": snowGlobe, "status": "bought"]]
        XCTAssertTrue(available(product(snowGlobe), context(nonConsumed: idle, consumed: [])))
        // A copy in both lists (used up between the two calls) counts once.
        let both = context(nonConsumed: [["_id": "d", "gadget": snowshoes, "status": "active"]],
                           consumed: [["_id": "d", "gadget": snowshoes, "status": "consumed"]])
        XCTAssertEqual(MarketAvailability.limitCopies(product(snowshoes), context: both), 1)
        // Snowshoes allow 2: one used-up copy leaves room.
        XCTAssertTrue(available(product(snowshoes), context(consumed: [["_id": "e", "gadget": snowshoes, "status": "consumed"]])))
        XCTAssertFalse(available(product(snowshoes), context(consumed: [["_id": "e", "gadget": snowshoes, "status": "consumed"],
                                                                        ["_id": "f", "gadget": snowshoes, "status": "consumed"]])))
    }

    // MARK: Requirements

    func testRankRequirement() {
        let p = product(sunglasses1)
        XCTAssertFalse(available(p, context(rank: 29.9)))
        XCTAssertTrue(available(p, context(rank: 30)))
        // Names compared ignoring case and spaces (correction f).
        for item in ["user rank", "UserRank", " USER  RANK "] {
            XCTAssertEqual(MarketAvailability.requirementMet(["item": item, "level": "30", "count": 1], context: context(rank: 30)), true)
            XCTAssertEqual(MarketAvailability.requirementMet(["item": item, "level": 30], context: context(rank: 29)), false)
        }
    }

    func testGadgetRequirementCountsUsedUpCopies() {
        let p = product(waterBottle2)   // 2 Water Bottle L1 used up
        let one: [[String: Any]] = [["_id": "1", "gadget_name": "Water Bottle", "gadget_level": 1, "status": "consumed"]]
        XCTAssertFalse(available(p, context(consumed: one)))
        // Name in another case/spacing and level as text still match.
        let two = one + [["_id": "2", "gadget_name": "water  bottle", "gadget_level": "1", "status": "consumed"]]
        XCTAssertTrue(available(p, context(consumed: two)))
        // Another level doesn't count.
        let wrongLevel = one + [["_id": "3", "gadget_name": "Water Bottle", "gadget_level": 2, "status": "consumed"]]
        XCTAssertFalse(available(p, context(consumed: wrongLevel)))
        // Rank and gadget both needed.
        let sg = product(sunglasses2)
        let usedSg: [[String: Any]] = (1...2).map { ["_id": "s\($0)", "gadget_name": "Sunglasses", "gadget_level": 1, "status": "consumed"] }
        XCTAssertFalse(available(sg, context(rank: 29, consumed: usedSg)))
        XCTAssertTrue(available(sg, context(rank: 30, consumed: usedSg)))
        XCTAssertFalse(available(product(sportsHat3), context(rank: 99, consumed: MarketAvailabilityTests.consumed)))
    }

    func testEmptyRequirementEntryIsNoRequirement() {
        XCTAssertTrue(MarketAvailability.requirements(product(sportsHat1)).isEmpty)
        XCTAssertTrue(available(product(sportsHat1), context()))
    }

    /// An AFIT balance below the price doesn't hide a gadget (HIVE pays too); an AFIT
    /// requirement does, in the server's form {item: "AFIT", count} or an old AFIT key.
    func testAfitBalanceVersusAfitRequirement() {
        let yule = product(yuleLog)   // 250 AFIT
        XCTAssertTrue(available(yule, context(afit: 0)))

        let realReq = MarketAvailability.requirements(product(headband))
        XCTAssertEqual(realReq.count, 1)
        XCTAssertTrue(MarketAvailability.isAfitRequirement(realReq[0]))
        XCTAssertEqual(MarketAvailability.requirementMet(realReq[0], context: context(afit: 49_999)), false)
        XCTAssertEqual(MarketAvailability.requirementMet(realReq[0], context: context(afit: 50_000)), true)

        for req in [["item": "AFIT", "count": 50_000], ["item": " afit ", "count": "50000"],
                    ["item": "AFIT holding", "AFIT": true, "count": 50_000]] as [[String: Any]] {
            XCTAssertTrue(MarketAvailability.isAfitRequirement(req), "\(req)")
            var gated = yule
            gated["requirements"] = [req]
            XCTAssertFalse(available(gated, context(afit: 49_999)), "\(req)")
            XCTAssertTrue(available(gated, context(afit: 50_000)), "\(req)")
        }
        XCTAssertFalse(MarketAvailability.isAfitRequirement(["item": "User Rank", "level": 10]))
    }

    // MARK: Arena Challenge requirement (only /productBuyCheck knows)

    /// No live product has it today; this is the Hold Strong Belt's form on a fixture gadget.
    private func arenaGadget(_ item: String = "Arena Challenge") -> [String: Any] {
        var p = product(snowshoes)
        p["_id"] = "fixture_hold_strong_belt"
        p["requirements"] = [["item": item, "count": 1]]
        return p
    }

    func testArenaRequirementAskedOnlyWhenItMatters() {
        let p = arenaGadget()
        XCTAssertTrue(MarketAvailability.needsServerCheck(p))
        XCTAssertTrue(MarketAvailability.needsServerCheck(arenaGadget(" arena  challenge ")))
        XCTAssertTrue(MarketAvailability.shouldAskServer(p, context: context()))
        // Not asked for an owned copy, nor for one hidden anyway (off sale, unmet requirement).
        let own: [[String: Any]] = [["_id": "o", "gadget": "fixture_hold_strong_belt", "status": "active"]]
        XCTAssertFalse(MarketAvailability.shouldAskServer(p, context: context(nonConsumed: own)))
        XCTAssertFalse(MarketAvailability.shouldAskServer(p, context: context(now: MarketAvailabilityTests.iso("2027-03-02T00:00:00Z"))))
        var candle = product(candle2)
        candle["requirements"] = (candle["requirements"] as? [[String: Any]] ?? []) + [["item": "Arena Challenge", "count": 1]]
        XCTAssertFalse(MarketAvailability.shouldAskServer(candle, context: context()))
        // Never for the plain catalogue: none of today's gadgets has the requirement.
        let c = context(rank: 99, afit: 1e9, nonConsumed: [], consumed: [])
        XCTAssertEqual(MarketAvailabilityTests.products.filter { MarketAvailability.shouldAskServer($0, context: c) }.count, 0)
    }

    func testArenaVerdict() {
        let p = arenaGadget()
        XCTAssertTrue(available(p, context(), server: nil))    // not asked yet / no answer
        XCTAssertTrue(available(p, context(), server: true))
        XCTAssertFalse(available(p, context(), server: false))
        // The app's local requirement check leaves it to the server.
        XCTAssertNil(MarketAvailability.requirementMet(["item": "Arena Challenge", "count": 1], context: context()))
        XCTAssertTrue(GadgetDisplay.checkedByServer(item: "arena challenge"))
        // An owned copy shows whatever the server says about buying another.
        let own: [[String: Any]] = [["_id": "o", "gadget": "fixture_hold_strong_belt", "status": "bought"]]
        XCTAssertTrue(available(p, context(nonConsumed: own), server: false))
        // A gadget without the requirement ignores a stray answer.
        XCTAssertTrue(available(product(yuleLog), context(), server: false))
    }

    func testBuyCheckAnswer() {
        XCTAssertEqual(MarketAvailability.buyCheckAnswer(["ok": true]), true)
        XCTAssertEqual(MarketAvailability.buyCheckAnswer(["ok": false, "reason": "requirements"]), false)
        XCTAssertEqual(MarketAvailability.buyCheckAnswer(["ok": false, "reason": "max_per_user"]), false)
        // Real reply for a reward-only gadget (26 Dec 2026).
        XCTAssertEqual(MarketAvailability.buyCheckAnswer(["ok": false, "reason": "invalid", "error": "Product price is not valid"]), false)
        XCTAssertNil(MarketAvailability.buyCheckAnswer(["ok": false, "reason": "requirements_unavailable"]))
        XCTAssertNil(MarketAvailability.buyCheckAnswer([:]))
        XCTAssertNil(MarketAvailability.buyCheckAnswer(["error": "Too many requests"]))
        XCTAssertNil(MarketAvailability.buyCheckAnswer(nil))
    }

    /// Answers are kept five minutes (the route allows 60 calls a minute per IP).
    func testBuyCheckCache() {
        let cache = MarketBuyCheckCache()
        let t0 = boxingDay
        XCTAssertNil(cache.answer(user: "u", gadgetId: "g", now: t0))
        cache.store(user: "u", gadgetId: "g", buyable: false, now: t0)
        XCTAssertEqual(cache.answer(user: "u", gadgetId: "g", now: t0.addingTimeInterval(299)), false)
        XCTAssertNil(cache.answer(user: "v", gadgetId: "g", now: t0))
        XCTAssertNil(cache.answer(user: "u", gadgetId: "g", now: t0.addingTimeInterval(300)))
        cache.store(user: "u", gadgetId: "g", buyable: nil, now: t0.addingTimeInterval(300))
        XCTAssertNil(cache.answer(user: "u", gadgetId: "g", now: t0.addingTimeInterval(300)))
        cache.store(user: "u", gadgetId: "g", buyable: true, now: t0)
        cache.forget(user: "u", gadgetId: "g")
        XCTAssertNil(cache.answer(user: "u", gadgetId: "g", now: t0))
    }

    /// A reply with no verdict (the bot's plain-text 429, "requirements_unavailable", no reply) is
    /// kept a minute: not asked again on every sort tap or reload, and the gadget stays listed.
    func testNoVerdictKeptAMinute() {
        let cache = MarketBuyCheckCache()
        let t0 = boxingDay
        XCTAssertTrue(cache.needsAsking(user: "u", gadgetId: "g", now: t0))
        cache.store(user: "u", gadgetId: "g", buyable: MarketAvailability.buyCheckAnswer(nil), now: t0)
        XCTAssertFalse(cache.needsAsking(user: "u", gadgetId: "g", now: t0.addingTimeInterval(59)))
        XCTAssertNil(cache.answer(user: "u", gadgetId: "g", now: t0.addingTimeInterval(59)))
        XCTAssertTrue(available(arenaGadget(), context(), server: cache.answer(user: "u", gadgetId: "g", now: t0)))
        XCTAssertTrue(cache.needsAsking(user: "v", gadgetId: "g", now: t0))
        XCTAssertTrue(cache.needsAsking(user: "u", gadgetId: "g", now: t0.addingTimeInterval(60)))
        // A verdict is kept five minutes.
        cache.store(user: "u", gadgetId: "g", buyable: true, now: t0)
        XCTAssertFalse(cache.needsAsking(user: "u", gadgetId: "g", now: t0.addingTimeInterval(299)))
        XCTAssertTrue(cache.needsAsking(user: "u", gadgetId: "g", now: t0.addingTimeInterval(300)))

        // The review's burst: 7 Arena-gated gadgets, the filter rebuilt 98 times in 10 s, every
        // reply rate-limited. Each gadget is asked once, not 98 times.
        let burst = MarketBuyCheckCache()
        var asked = 0
        for tap in 0..<98 {
            let now = t0.addingTimeInterval(Double(tap) * 0.1)
            for gadget in 0..<7 where burst.needsAsking(user: "u", gadgetId: "g\(gadget)", now: now) {
                asked += 1
                burst.store(user: "u", gadgetId: "g\(gadget)",
                            buyable: MarketAvailability.buyCheckAnswer(["error": "Too many requests"]), now: now)
            }
        }
        XCTAssertEqual(asked, 7)
    }

    /// A buy tap answered with no verdict (429, no reply) keeps a fresh "no": the gadget stays
    /// hidden instead of coming back for a minute. A later verdict still replaces it.
    func testNoVerdictKeepsFreshVerdict() {
        let cache = MarketBuyCheckCache()
        let t0 = boxingDay
        cache.store(user: "u", gadgetId: "g", buyable: false, now: t0)
        cache.store(user: "u", gadgetId: "g", buyable: nil, now: t0.addingTimeInterval(10))
        XCTAssertEqual(cache.answer(user: "u", gadgetId: "g", now: t0.addingTimeInterval(10)), false)
        XCTAssertFalse(available(arenaGadget(), context(), server: cache.answer(user: "u", gadgetId: "g", now: t0.addingTimeInterval(10))))
        XCTAssertNil(cache.answer(user: "u", gadgetId: "g", now: t0.addingTimeInterval(300)))
        cache.store(user: "u", gadgetId: "g", buyable: false, now: t0)
        cache.store(user: "u", gadgetId: "g", buyable: true, now: t0.addingTimeInterval(20))
        XCTAssertEqual(cache.answer(user: "u", gadgetId: "g", now: t0.addingTimeInterval(20)), true)
    }

    /// A 429 pauses all background asking for a minute (the limit is per IP, not per gadget);
    /// the Market waits out what's left of it before asking again.
    func testRateLimitPausesAllAsking() {
        let cache = MarketBuyCheckCache()
        let t0 = boxingDay
        XCTAssertNil(cache.pauseRemaining(now: t0))
        cache.noteRateLimited(now: t0)
        XCTAssertEqual(cache.pauseRemaining(now: t0.addingTimeInterval(45)), 15)
        XCTAssertNotNil(cache.pauseRemaining(now: t0.addingTimeInterval(59)))
        XCTAssertNil(cache.pauseRemaining(now: t0.addingTimeInterval(60)))
    }

    /// "Valid: …": the server's "activity reports" is counted in the app's own words (the
    /// language's plural form; English here), other units as sent.
    func testValidityText() {
        let saved = UserDefaults.standard.string(forKey: "Localizr_current_locale")
        defer { UserDefaults.standard.set(saved, forKey: "Localizr_current_locale") }
        UserDefaults.standard.set("en", forKey: "Localizr_current_locale")
        XCTAssertEqual(GadgetDisplay.validity(span: "3", unit: "activity reports"), "3 activity reports")
        XCTAssertEqual(GadgetDisplay.validity(span: "1", unit: "activity reports"), "1 activity report")
        XCTAssertEqual(GadgetDisplay.validity(span: " 12 ", unit: "Activity Reports"), "12 activity reports")
        XCTAssertEqual(GadgetDisplay.validity(span: "3.0", unit: "activity report"), "3 activity reports")
        XCTAssertEqual(GadgetDisplay.validity(span: "3\n", unit: "activity reports\n"), "3 activity reports")
        XCTAssertEqual(GadgetDisplay.validity(span: "7", unit: "days"), "7 days")
        XCTAssertEqual(GadgetDisplay.validity(span: "3", unit: ""), "3")
        XCTAssertNil(GadgetDisplay.validity(span: " ", unit: ""))
        // Every product in the live catalogue with a validity uses the unit that is translated.
        let units = Set(MarketAvailabilityTests.products.compactMap { (($0["benefits"] as? [String: Any])?["time_unit"] as? String) })
        XCTAssertEqual(units, ["activity reports"])
    }

    /// The Limited line's date: the language picked in Settings with the phone's region, Arabic
    /// with Western digits like the rest of the card.
    func testSaleDayFollowsTheAppLanguage() {
        let jan5 = GadgetDisplay.date("2027-01-05T12:00:00Z")!
        let uk = Locale(identifier: "en_GB")
        XCTAssertEqual(GadgetDisplay.saleDayLocale(language: Locale(identifier: "en"), phone: uk).identifier, "en_GB")
        XCTAssertEqual(GadgetDisplay.saleDayLocale(language: Locale(identifier: "pt-PT"), phone: uk).regionCode, "PT")
        XCTAssertEqual(GadgetDisplay.saleDay(jan5, locale: GadgetDisplay.saleDayLocale(language: Locale(identifier: "en"), phone: uk)), "5 Jan")
        let arabic = GadgetDisplay.saleDay(jan5, locale: GadgetDisplay.saleDayLocale(language: Locale(identifier: "ar"), phone: uk))
        // By scalar: the date may carry a direction mark next to the digit, which joins its character.
        XCTAssertTrue(arabic.contains("يناير"), arabic)
        XCTAssertTrue(arabic.unicodeScalars.contains("5") && !arabic.unicodeScalars.contains("٥"),
                      arabic.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " "))
        XCTAssertTrue(GadgetDisplay.saleDay(jan5, locale: Locale(identifier: "de_DE")).contains("Jan"))
        // The default follows the language picked in Settings.
        let saved = UserDefaults.standard.string(forKey: "Localizr_current_locale")
        defer { UserDefaults.standard.set(saved, forKey: "Localizr_current_locale") }
        UserDefaults.standard.set("ar", forKey: "Localizr_current_locale")
        XCTAssertTrue(GadgetDisplay.saleDay(jan5).contains("يناير"))
    }

    func testRequirementLinesReadNamesLoosely() {
        XCTAssertEqual(GadgetDisplay.requirement(item: "user rank", level: "30", count: "1", isAfit: false), "User Rank > 30")
        XCTAssertEqual(GadgetDisplay.requirement(item: "AFIT", level: "", count: "50000", isAfit: true), "AFIT balance >= 50000 AFIT")
    }
}
