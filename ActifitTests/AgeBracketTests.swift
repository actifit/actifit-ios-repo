import XCTest

/// The under-18 block (Android's AgeBracketTest and AgeGateTest): the bracket rule, the step
/// before the signup payment, the region switch, and what is sent to the server.
final class AgeBracketTests: XCTestCase {

    // MARK: - Before the signup payment

    func testUnder18StopsBeforePayment() {
        for bracket in [AgeBracket.under13, AgeBracket.age13to15, AgeBracket.age16to17] {
            XCTAssertEqual(AgeBracket.beforeSignup(checked: true, flagged: false, bracket: bracket), .stop, bracket)
        }
        // flagged on an earlier run: stopped even before this run's check answers
        XCTAssertEqual(AgeBracket.beforeSignup(checked: false, flagged: true, bracket: nil), .stop)
        XCTAssertEqual(AgeBracket.beforeSignup(checked: true, flagged: true, bracket: AgeBracket.adult), .stop)
    }

    func testAdultContinues() {
        XCTAssertEqual(AgeBracket.beforeSignup(checked: true, flagged: false, bracket: AgeBracket.adult), .proceed)
    }

    func testNoSignalContinues() {
        // declined, unavailable, older iOS, an error or a timeout all answer nil
        XCTAssertEqual(AgeBracket.beforeSignup(checked: true, flagged: false, bracket: nil), .proceed)
    }

    func testWaitsUntilTheCheckHasAnswered() {
        XCTAssertEqual(AgeBracket.beforeSignup(checked: false, flagged: false, bracket: nil), .wait)
    }

    // MARK: - The bracket rule

    func testRangeMapsToTheLowestBracketItAllows() {
        // the ranges Apple returns for ageGates 13, 16, 18
        XCTAssertEqual(AgeBracket.fromRange(lower: nil, upper: 12), AgeBracket.under13)
        XCTAssertEqual(AgeBracket.fromRange(lower: 13, upper: 15), AgeBracket.age13to15)
        XCTAssertEqual(AgeBracket.fromRange(lower: 16, upper: 17), AgeBracket.age16to17)
        XCTAssertEqual(AgeBracket.fromRange(lower: 18, upper: nil), AgeBracket.adult)
        // a range that could be under 18 counts as under 18
        XCTAssertEqual(AgeBracket.fromRange(lower: 13, upper: nil), AgeBracket.age13to15)
        XCTAssertEqual(AgeBracket.fromRange(lower: 16, upper: 20), AgeBracket.age16to17)
        XCTAssertEqual(AgeBracket.fromRange(lower: 0, upper: 17), AgeBracket.under13)
        XCTAssertEqual(AgeBracket.fromRange(lower: -3, upper: 5), AgeBracket.under13)
        XCTAssertEqual(AgeBracket.fromRange(lower: 21, upper: 40), AgeBracket.adult)
        // no range: no signal
        XCTAssertNil(AgeBracket.fromRange(lower: nil, upper: nil))
    }

    func testOnlyTheFourServerValuesAreValid() {
        XCTAssertTrue(AgeBracket.isUnder18("under_13"))
        XCTAssertTrue(AgeBracket.isUnder18("13_15"))
        XCTAssertTrue(AgeBracket.isUnder18("16_17"))
        XCTAssertFalse(AgeBracket.isUnder18("18_plus"))
        XCTAssertFalse(AgeBracket.isUnder18(nil))
        XCTAssertTrue(AgeBracket.isValid("18_plus"))
        for bad in ["", "18", "adult", "UNDER_13", "18_PLUS", "null"] {
            XCTAssertFalse(AgeBracket.isValid(bad), bad)
        }
    }

    // MARK: - The region switch

    func testRegionSwitch() {
        // off: only where Apple says age features apply
        XCTAssertTrue(AgeBracket.shouldAsk(eligible: true, everywhere: false))
        XCTAssertFalse(AgeBracket.shouldAsk(eligible: false, everywhere: false))
        XCTAssertFalse(AgeBracket.shouldAsk(eligible: nil, everywhere: false))
        // on: everyone on iOS 26 or later
        XCTAssertTrue(AgeBracket.shouldAsk(eligible: false, everywhere: true))
        XCTAssertTrue(AgeBracket.shouldAsk(eligible: nil, everywhere: true))
    }

    // MARK: - What the server gets

    func testBracketIsAddedOnlyWhenThereIsOne() {
        let login: [String: Any] = ["username": "a", "bchain": "HIVE"]
        XCTAssertEqual(AgeBracket.adding("16_17", to: login)["age_bracket"] as? String, "16_17")
        XCTAssertEqual(AgeBracket.adding("18_plus", to: login)["username"] as? String, "a")
        XCTAssertNil(AgeBracket.adding(nil, to: login)["age_bracket"])
        XCTAssertNil(AgeBracket.adding("17", to: login)["age_bracket"])
        XCTAssertEqual(AgeBracket.adding(nil, to: login).count, 2)
    }

    func testServerRefusalIsRecognised() {
        func data(_ s: String) -> Data { return s.data(using: .utf8)! }
        XCTAssertTrue(AgeBracket.isRestricted(status: 403, data: data(#"{"error":"age_restricted"}"#)))
        XCTAssertTrue(AgeBracket.isRestricted(status: 403, data: data(#"{"accountCreated":false,"reason":"age_restricted","retryable":false}"#)))
        // another 403, the same text on another status, or no body: not an age refusal
        XCTAssertFalse(AgeBracket.isRestricted(status: 403, data: data(#"{"error":"forbidden"}"#)))
        XCTAssertFalse(AgeBracket.isRestricted(status: 200, data: data(#"{"error":"age_restricted"}"#)))
        XCTAssertFalse(AgeBracket.isRestricted(status: 403, data: data("age_restricted")))
        XCTAssertFalse(AgeBracket.isRestricted(status: 403, data: nil))
        XCTAssertFalse(AgeBracket.isRestricted(status: nil, data: data(#"{"error":"age_restricted"}"#)))
    }

    func testReportOncePerBuildAndWhenTheKindChanges() {
        // first launch after an install: never reported
        XCTAssertTrue(AgeBracket.shouldReport(bracket: "18_plus", build: "146", reportedBuild: nil, reportedKind: nil))
        // same build, same kind: not again
        XCTAssertFalse(AgeBracket.shouldReport(bracket: "18_plus", build: "146", reportedBuild: "146", reportedKind: "adult"))
        XCTAssertFalse(AgeBracket.shouldReport(bracket: "13_15", build: "146", reportedBuild: "146", reportedKind: "under18"))
        // an update
        XCTAssertTrue(AgeBracket.shouldReport(bracket: "18_plus", build: "147", reportedBuild: "146", reportedKind: "adult"))
        // iOS now reports another kind
        XCTAssertTrue(AgeBracket.shouldReport(bracket: "16_17", build: "146", reportedBuild: "146", reportedKind: "adult"))
        // no signal: nothing to report
        XCTAssertFalse(AgeBracket.shouldReport(bracket: nil, build: "147", reportedBuild: nil, reportedKind: nil))
        XCTAssertFalse(AgeBracket.shouldReport(bracket: "x", build: "147", reportedBuild: nil, reportedKind: nil))
    }
}
