import XCTest

/// Retro review I3 (#53): payout mapping, the server settings merge, save replies, Blurt target.
final class SettingsLogicTests: XCTestCase {

    func testAllFlagsOffIsFullPowerAsThePosterReadsIt() {
        // The old screen saved "100% HP" with every flag off; the poster posts full_SP_Pay then.
        XCTAssertEqual(SettingsLogic.payout(fullPower: false, liquid: false, decline: false, half: false), .fullPower)
        XCTAssertEqual(SettingsLogic.payout(fullPower: false, liquid: false, decline: false, half: true), .half)
        XCTAssertEqual(SettingsLogic.payout(fullPower: true, liquid: false, decline: false, half: true), .fullPower)
        XCTAssertEqual(SettingsLogic.payout(fullPower: false, liquid: true, decline: false, half: true), .liquid)
        XCTAssertEqual(SettingsLogic.payout(fullPower: false, liquid: false, decline: true, half: true), .decline)
    }

    func testMergeKeepsOtherKeysAndSendsOffTypesAsFalse() {
        let base: [String: Any] = ["default_vote_weight": 50, "hide_small_balances": true, "show_full_token_list": false,
                                   "arena": false, "wallet": true, "post_target_bchain": "HIVE|Blurt"]
        let doc = SettingsLogic.mergedServerSettings(base, blurt: false, notificationsActive: true,
                                                     types: [("arena", true), ("wallet", false), ("", true)])
        XCTAssertEqual(doc["default_vote_weight"] as? Int, 50)
        XCTAssertEqual(doc["hide_small_balances"] as? Bool, true)
        XCTAssertEqual(doc["show_full_token_list"] as? Bool, false)
        XCTAssertEqual(doc["arena"] as? Bool, true)
        XCTAssertEqual(doc["wallet"] as? Bool, false)   // unticked: sent as false, not left out
        XCTAssertNil(doc[""])
        XCTAssertEqual(doc["post_target_bchain"] as? String, "HIVE")
        XCTAssertEqual(doc["notifications_active"] as? Bool, true)
        // A type the server lists but this screen doesn't: kept as the server had it.
        let kept = SettingsLogic.mergedServerSettings(["comments": false], blurt: true, notificationsActive: false, types: [])
        XCTAssertEqual(kept["comments"] as? Bool, false)
        XCTAssertEqual(kept["post_target_bchain"] as? String, "HIVE|Blurt")
    }

    func testOnlySuccessTrueIsSaved() {
        XCTAssertTrue(SettingsLogic.saveSucceeded(["success": true]))
        XCTAssertFalse(SettingsLogic.saveSucceeded(["success": false, "error": "Token is not valid"]))
        XCTAssertFalse(SettingsLogic.saveSucceeded(["error": true]))
        XCTAssertFalse(SettingsLogic.saveSucceeded([:]))
        XCTAssertFalse(SettingsLogic.saveSucceeded(["success": "true"]))
    }

    func testBlurtTargetAnyCaseOrForm() {
        XCTAssertEqual(SettingsLogic.postsToBlurt("HIVE|Blurt"), true)
        XCTAssertEqual(SettingsLogic.postsToBlurt("HIVE|BLURT"), true)
        XCTAssertEqual(SettingsLogic.postsToBlurt("BOTH"), true)
        XCTAssertEqual(SettingsLogic.postsToBlurt(["HIVE", "BLURT"]), true)
        XCTAssertEqual(SettingsLogic.postsToBlurt("HIVE"), false)
        XCTAssertEqual(SettingsLogic.postsToBlurt(["HIVE"]), false)
        XCTAssertNil(SettingsLogic.postsToBlurt(nil))
        XCTAssertNil(SettingsLogic.postsToBlurt(3))
    }
}
