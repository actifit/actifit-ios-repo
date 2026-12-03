//
//  PhishingTests.swift
//  ActifitTests
//

import XCTest

/// @hiveio's phishing list (PhishingList.swift): reading the server's reply, the fail-open
/// timing, and the defanged text. The defanging cases are the website's (PR #596).
final class PhishingTests: XCTestCase {

    override func setUp() { PhishingList.reset() }
    override func tearDown() { PhishingList.reset() }

    private func data(_ s: String) -> Data { return s.data(using: .utf8)! }

    func testReadsTheServersList() {
        XCTAssertEqual(PhishingList.parse(data(#"{"accounts":["hive.airdrop","karenb54"]}"#)), ["hive.airdrop", "karenb54"])
        XCTAssertEqual(PhishingList.parse(data(#"{"accounts":[]}"#)), [])
    }

    func testAcceptsOnlyAccountNames() {
        let list = PhishingList.parse(data(#"{"accounts":["ok.name",7,null,"UPPER","a","<b>x</b>","x y","-dash","name-","abcdefghijklmnopq","hive-notice"]}"#))
        XCTAssertEqual(list, ["ok.name", "hive-notice"])
    }

    func testAnUnexpectedReplyIsAFailure() {
        XCTAssertNil(PhishingList.parse(data("<html>Gone</html>")))
        XCTAssertNil(PhishingList.parse(data(#"{"error":"x"}"#)))
        XCTAssertNil(PhishingList.parse(data(#"{"accounts":"hive.notice"}"#)))
        XCTAssertNil(PhishingList.parse(data(#"["hive.notice"]"#)))
    }

    func testKeepsAtMostTheCap() {
        let names = (0..<2500).map { "\"user\($0)\"" }.joined(separator: ",")
        XCTAssertEqual(PhishingList.parse(data("{\"accounts\":[\(names)]}"))?.count, PhishingList.maxNames)
    }

    func testFlagsListedAuthors() {
        PhishingList.reset(["hive.airdrop"])
        XCTAssertTrue(PhishingList.isListed("hive.airdrop"))
        XCTAssertTrue(PhishingList.isListed("@Hive.Airdrop "))
        XCTAssertFalse(PhishingList.isListed("actifit"))
        XCTAssertFalse(PhishingList.isListed(nil))
        XCTAssertFalse(PhishingList.isListed(""))
    }

    func testFeedsLeaveListedAuthorsOutInOrder() {
        PhishingList.reset(["karenb54"])
        let posts = ["a", "karenb54", "b", "KarenB54", "c"]
        XCTAssertEqual(PhishingList.withoutListed(posts) { $0 }, ["a", "b", "c"])
    }

    func testNothingIsFlaggedBeforeTheListArrives() {
        XCTAssertFalse(PhishingList.isListed("hive.airdrop"))
        XCTAssertEqual(PhishingList.withoutListed(["hive.airdrop"]) { $0 }, ["hive.airdrop"])
    }

    func testAFailureKeepsTheListAndRetriesAfterAMinute() {
        let now = Date()
        PhishingList.apply(["hive.notice"], now: now)
        PhishingList.apply(nil, now: now)
        XCTAssertTrue(PhishingList.isListed("hive.notice"))
        XCTAssertFalse(PhishingList.isLoadDue(at: now.addingTimeInterval(59)))
        XCTAssertTrue(PhishingList.isLoadDue(at: now.addingTimeInterval(60)))
    }

    func testASuccessRefreshesAfterTenMinutes() {
        let now = Date()
        PhishingList.apply(["hive.notice"], now: now)
        XCTAssertFalse(PhishingList.isLoadDue(at: now.addingTimeInterval(599)))
        XCTAssertTrue(PhishingList.isLoadDue(at: now.addingTimeInterval(600)))
    }

    func testAnnouncesOnlyAChangedList() {
        var count = 0
        let token = NotificationCenter.default.addObserver(forName: PhishingList.changed, object: nil, queue: nil) { _ in count += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        PhishingList.apply(["hive.notice"], now: Date())
        PhishingList.apply(["hive.notice"], now: Date())
        PhishingList.apply(nil, now: Date())
        PhishingList.apply([], now: Date())
        XCTAssertEqual(count, 2)
        XCTAssertFalse(PhishingList.isListed("hive.notice"))
    }

    func testDefangedStripsMarkupAndBreaksAddresses() {
        let out = PhishingText.defanged(#"Claim <a href="https://evil.example/x">here</a> at https://hive-airdrop.example or www.evil.example <img src=x onerror=alert(1)>"#)
        XCTAssertNil(out.range(of: "[<>]", options: .regularExpression))
        XCTAssertNil(out.range(of: "https?://", options: [.regularExpression, .caseInsensitive]))
        XCTAssertTrue(out.contains("hxxps://hive-airdrop[.]example"))
        XCTAssertTrue(out.contains("www[.]evil[.]example"))
    }

    func testDefangedBreaksGluedAndBareAddresses() {
        let out = PhishingText.defanged("_https://phish.example/x_ or 1https://a.io or hive-claim.net/airdrop. Price 1.5 HIVE.")
        XCTAssertNil(out.range(of: "https?://", options: [.regularExpression, .caseInsensitive]))
        XCTAssertTrue(out.contains("phish[.]example"))
        XCTAssertTrue(out.contains("hive-claim[.]net/airdrop"))
        XCTAssertTrue(out.contains("Price 1.5 HIVE."))
    }

    func testDefangedMarkdownLinksAndImages() {
        let out = PhishingText.defanged("![claim](HTTPS://cdn.evil.example/a.png) [Get it](http://airdrop.example)")
        XCTAssertNil(out.range(of: "https?://", options: [.regularExpression, .caseInsensitive]))
        XCTAssertTrue(out.contains("HxxPS://cdn[.]evil[.]example/a[.]png"))
        XCTAssertTrue(out.contains("hxxp://airdrop[.]example"))
    }

    func testRejectsANameWithATrailingNewline() {
        XCTAssertFalse(PhishingList.isValidName("abc\n"))
        XCTAssertEqual(PhishingList.parse(data(#"{"accounts":["abc\n","abc"]}"#)), ["abc"])
    }

    func testHidesOnlyMemosFromListedSenders() {
        PhishingList.reset(["hive.notice"])
        XCTAssertTrue(PhishingText.memo("claim at https://x.example", from: "hive.notice").hasPrefix("Hidden: @hiveio lists @hive.notice"))
        XCTAssertEqual(PhishingText.memo("thanks", from: "friend"), "thanks")
        XCTAssertEqual(PhishingText.memo("my own memo", from: ""), "my own memo")   // outgoing
    }

    /// Notifications name the reader in `user` and the account that acted in `action_taker`
    /// (the live /allNotifications shape): the warning goes by the one who acted.
    func testNotificationsKeepTheAccountThatActed() throws {
        let json = #"[{"user":"vevita","action_taker":"hive.notice","type":"new_comment","details":"User \"hive.notice\" left you a comment","date":"2026-12-03","url":"https://actifit.io/x"}]"#
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase   // as BaseNetworkService decodes
        let n = try decoder.decode([NotificationModel].self, from: data(json))
        XCTAssertEqual(n.first?.actionTaker, "hive.notice")
        PhishingList.reset(["hive.notice"])
        XCTAssertTrue(PhishingList.isListed(n.first?.actionTaker))
        XCTAssertFalse(PhishingList.isListed(n.first?.user))
    }

    func testNoticeNamesTheAccount() {
        XCTAssertEqual(PhishingText.notice("karenb54"),
                       "Hidden: @hiveio lists @karenb54 as an account spreading phishing or scam links. The account may have been hacked.")
    }
}
