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
        for bad in ["", " ", "http://play.3speak.tv/x", "https://evil3speak.tv/x", "https://3speak.tv.evil.com/x", "https://play.3speak.tv.evil.com/x",
                    "https://play.3speak.tv/x\ny", "https://play.3speak.tv/x y", "x"] {
            XCTAssertEqual(video(["embed_url": bad]).embedURL, v.embedURL)
        }
        XCTAssertNil(ThreeSpeakVideo(owner: "alice", row: [:]))
        XCTAssertNil(ThreeSpeakVideo(owner: "alice", row: ["permlink": ""]))
        XCTAssertNil(ThreeSpeakVideo(owner: "", row: ["permlink": "abc123"]))
    }

    func testStatus() {
        var v = video()
        v.apply(status: ["status": "processing", "encodingProgress": 42.5, "duration": "12.4",
                         "thumbnail_url": NSNull()])
        XCTAssertEqual(v.status, .processing)
        XCTAssertEqual(v.encodingProgress, 42.5)
        XCTAssertEqual(v.duration, 12.4)
        XCTAssertNil(v.thumbnail)
        v.apply(status: ["error": "Video not found"])
        XCTAssertEqual(v.status, .missing)
        v.apply(status: nil)
        XCTAssertEqual(v.status, .unknown)
        v.apply(status: ["status": "something new", "duration": Double.infinity, "encodingProgress": -3])
        XCTAssertEqual(v.status, .unknown)
        XCTAssertEqual(v.duration, 0)
        XCTAssertEqual(v.encodingProgress, 0)
        v.apply(status: ["status": "published", "duration": 1e30, "thumbnail_url": "https://img.3speak.tv/t"])
        XCTAssertEqual(ThreeSpeakVideo.durationLabel(v.duration), "1440:00")
        XCTAssertEqual(v.thumbnail, "https://img.3speak.tv/t")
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
        v.thumbnail = "https://img.3speak.tv/t"   // never the report's first image
        XCTAssertEqual(v.reportSnippet, "https://play.3speak.tv/embed?v=alice/abc123\n\n"
            + "▶ [Watch on 3speak.tv](https://3speak.tv/watch?v=alice/abc123)")
        v.frame = "https://usermedia.actifit.io/f"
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
        v.thumbnail = "https://img.3speak.tv/t"
        XCTAssertTrue((v.postFields(title: "")["video"] as? String ?? "").contains("img.3speak.tv"))
        v.thumbnail = nil
        v.frame = "https://usermedia.actifit.io/f"
        v.duration = 8
        let f = v.postFields(title: "My report")
        v.thumbnail = "https://img.3speak.tv/t"   // the phone's own frame wins
        XCTAssertEqual(v.postFields(title: "My report")["video"] as? String, f["video"] as? String)
        XCTAssertEqual(f["spkPermlink"] as? String, "abc123")
        let shares = try XCTUnwrap(f["spkBenefic"] as? [[String: Any]])
        XCTAssertEqual(shares.map { $0["account"] as? String }, ["encoder.pay", "threespeakfund"])
        XCTAssertEqual(shares.map { $0["weight"] as? Int }, [100, 1000])
        let json = try XCTUnwrap(f["video"] as? String)
        let doc = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(doc["url"] as? String, v.embedURL)
        XCTAssertEqual(doc["platform"] as? String, "3speak")
        XCTAssertEqual(doc["thumbnail"] as? String, "https://usermedia.actifit.io/f")
        let info = try XCTUnwrap(doc["info"] as? [String: Any])
        XCTAssertEqual(info["title"] as? String, "My report")
        XCTAssertEqual(info["author"] as? String, "alice")
        XCTAssertEqual(info["permlink"] as? String, "abc123")
        XCTAssertEqual(info["duration"] as? Double, 8)
        XCTAssertEqual((info["sourceMap"] as? [[String: String]])?.first?["url"], "https://usermedia.actifit.io/f")
    }

    func testIsExistingPost() {
        XCTAssertEqual(video().isExistingPost(["result": ["author": "alice", "permlink": "abc123"]]), true)
        XCTAssertNil(video().isExistingPost(["result": ["author": "bob", "permlink": "abc123"]]))   // another post
        XCTAssertNil(video().isExistingPost(["result": ["author": "alice", "permlink": "other"]]))
        XCTAssertEqual(video().isExistingPost(["result": ["author": ""]]), false)
        // what hiveapi.actifit.io, api.hive.blog and the others send for a post that isn't there
        func refused(_ text: String) -> [String: Any] {
            return ["jsonrpc": "2.0", "id": 1, "error": ["code": -32602, "message": "Invalid parameters", "data": [
                "extension": ["assertion_expression": text], "message": "Assert Exception", "name": "assert_exception"]]]
        }
        XCTAssertEqual(video().isExistingPost(refused("Post alice/abc123 does not exist")), false)
        XCTAssertEqual(video().isExistingPost(refused("Post alice/abc123 was deleted 1 time(s)")), false)
        XCTAssertNil(video().isExistingPost(refused("Method does not exist")))
        XCTAssertNil(video().isExistingPost(["error": ["code": -32000]]))
        XCTAssertNil(video().isExistingPost(["error": "busy"]))
        XCTAssertNil(video().isExistingPost(["result": [String: Any]()]))
        XCTAssertNil(video().isExistingPost(nil))
    }

    func testLabelsAndDailyCount() {
        XCTAssertEqual(ThreeSpeakVideo.durationLabel(8.2), "0:08")
        XCTAssertEqual(ThreeSpeakVideo.durationLabel(725), "12:05")
        let now = ThreeSpeakVideo.date("2026-11-21T12:00:00.000Z")!
        XCTAssertEqual(now.timeIntervalSince1970, 1_795_262_400)
        let list = ["2026-11-21T11:00:00.000Z", "2026-11-20T12:00:01.000Z", "2026-11-20T11:59:59.000Z", "", "junk"]
            .map { video(["created": $0]) }
        XCTAssertEqual(ThreeSpeakVideo.uploadsInLastDay(list, now: now), 2)
    }

    func testSavedDraft() {
        defer { ThreeSpeakVideo.saved = nil; ThreeSpeakVideo.sent = nil }
        ThreeSpeakVideo.saved = video()
        XCTAssertEqual(ThreeSpeakVideo.saved, video())
        XCTAssertNil(ThreeSpeakVideo.sent)   // kept apart
        var sent = video()
        sent.sentFor = "2026-11-21"
        ThreeSpeakVideo.sent = sent
        ThreeSpeakVideo.saved = nil
        XCTAssertNil(ThreeSpeakVideo.saved)
        XCTAssertEqual(ThreeSpeakVideo.sent?.sentFor, "2026-11-21")
    }
}
