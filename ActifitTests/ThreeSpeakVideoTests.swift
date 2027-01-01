import XCTest

final class ThreeSpeakVideoTests: XCTestCase {
    private func video(_ row: [String: Any] = [:]) -> ThreeSpeakVideo {
        return ThreeSpeakVideo(owner: "alice", row: ["permlink": "abc123"].merging(row) { $1 })!
    }

    func testRow() {
        let v = video(["created": "2026-11-20T12:24:00.000Z"])
        XCTAssertEqual(v.embedURL, "https://play.3speak.tv/embed?v=alice/abc123")
        XCTAssertEqual(v.statusURL?.absoluteString, "https://embed2.3speak.tv/video/abc123")
        XCTAssertEqual(v.status, .unknown)
        XCTAssertEqual(video(["embed_url": "https://play.3speak.tv/embed?v=alice/x"]).embedURL, "https://play.3speak.tv/embed?v=alice/x")
        XCTAssertNil(ThreeSpeakVideo(owner: "alice", row: [:]))
        XCTAssertNil(ThreeSpeakVideo(owner: "alice", row: ["permlink": ""]))
        XCTAssertNil(ThreeSpeakVideo(owner: "", row: ["permlink": "abc123"]))
    }

    func testStatus() {
        var v = video()
        v.apply(status: ["status": "processing", "encodingProgress": 42.5, "duration": "12.4",
                         "thumbnail_url": NSNull(), "originalFilename": "walk.mov"])
        XCTAssertEqual(v.status, .processing)
        XCTAssertEqual(v.encodingProgress, 42.5)
        XCTAssertEqual(v.duration, 12.4)
        XCTAssertNil(v.thumbnail)
        XCTAssertEqual(v.title, "walk.mov")
        v.apply(status: ["error": "Video not found"])
        XCTAssertEqual(v.status, .missing)
        v.apply(status: nil)
        XCTAssertEqual(v.status, .unknown)
        v.apply(status: ["status": "something new", "duration": Double.infinity, "encodingProgress": -3])
        XCTAssertEqual(v.status, .unknown)
        XCTAssertEqual(v.duration, 0)
        XCTAssertEqual(v.encodingProgress, 0)
    }

    func testCanAttach() {
        func can(_ s: ThreeSpeakVideo.Status, here: Bool) -> Bool {
            var v = video()
            v.status = s
            return v.canAttach(uploadedHere: here)
        }
        XCTAssertTrue(can(.processing, here: false))
        XCTAssertTrue(can(.published, here: false))
        XCTAssertTrue(can(.uploading, here: true))
        XCTAssertFalse(can(.uploading, here: false))
        for s in [ThreeSpeakVideo.Status.failed, .deleted, .missing, .posted, .unknown] { XCTAssertFalse(can(s, here: true)) }
    }

    func testReportText() {
        var v = video()
        v.thumbnail = "https://usermedia.actifit.io/f"
        let text = v.addedToTop(of: "My walk today")
        XCTAssertEqual(text, "https://play.3speak.tv/embed?v=alice/abc123\n\n"
            + "[![Watch on 3speak.tv](https://usermedia.actifit.io/f)](https://3speak.tv/watch?v=alice/abc123)\n\nMy walk today")
        XCTAssertEqual(v.addedToTop(of: text), text)
        XCTAssertTrue(v.isIn(text))
        XCTAssertEqual(v.removed(from: text), "My walk today")
        XCTAssertEqual(v.removed(from: v.addedToTop(of: "")), "")
        XCTAssertEqual(v.removed(from: " as typed \n"), " as typed \n")
    }

    func testPostFields() throws {
        var v = video()
        v.thumbnail = "https://usermedia.actifit.io/f"
        v.duration = 8
        v.title = "walk.mov"
        let f = v.postFields
        XCTAssertEqual(f["spkPermlink"] as? String, "abc123")
        let shares = try XCTUnwrap(f["spkBenefic"] as? [[String: Any]])
        XCTAssertEqual(shares.map { $0["account"] as? String }, ["encoder.pay", "threespeakfund"])
        XCTAssertEqual(shares.map { $0["weight"] as? Int }, [100, 1000])
        let json = try XCTUnwrap(f["video"] as? String)
        let doc = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(doc["url"] as? String, v.embedURL)
        let info = try XCTUnwrap(doc["info"] as? [String: Any])
        XCTAssertEqual(info["author"] as? String, "alice")
        XCTAssertEqual(info["permlink"] as? String, "abc123")
        XCTAssertEqual(info["duration"] as? Double, 8)
        XCTAssertEqual((info["sourceMap"] as? [[String: String]])?.first?["url"], "https://usermedia.actifit.io/f")
    }

    func testIsExistingPost() {
        XCTAssertEqual(ThreeSpeakVideo.isExistingPost(["result": ["author": "alice"]]), true)
        XCTAssertEqual(ThreeSpeakVideo.isExistingPost(["result": ["author": ""]]), false)
        XCTAssertNil(ThreeSpeakVideo.isExistingPost(["error": ["code": -32000]]))
        XCTAssertNil(ThreeSpeakVideo.isExistingPost(nil))
    }

    func testLabelsAndDailyCount() {
        XCTAssertEqual(ThreeSpeakVideo.durationLabel(8.2), "0:08")
        XCTAssertEqual(ThreeSpeakVideo.durationLabel(725), "12:05")
        let now = ThreeSpeakVideo.date("2026-11-21T12:00:00.000Z")!
        let list = ["2026-11-21T11:00:00.000Z", "2026-11-20T12:00:01.000Z", "2026-11-20T11:59:59.000Z", "", "junk"]
            .map { video(["created": $0]) }
        XCTAssertEqual(ThreeSpeakVideo.uploadsInLastDay(list, now: now), 2)
    }

    func testSavedDraft() {
        defer { ThreeSpeakVideo.saved = nil }
        ThreeSpeakVideo.saved = video()
        XCTAssertEqual(ThreeSpeakVideo.saved, video())
        ThreeSpeakVideo.saved = nil
        XCTAssertNil(ThreeSpeakVideo.saved)
    }
}
