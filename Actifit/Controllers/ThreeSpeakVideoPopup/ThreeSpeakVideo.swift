//
//  ThreeSpeakVideo.swift
//  Actifit
//
//  3Speak videos through its embed service (embed2.3speak.tv), as Android's ThreeSpeakVideo.
//  Actifit's server hands out a one-time upload token (POST /video/uploadToken); the file goes
//  straight to 3Speak by TUS; the report links the video by its embed URL, which plays while
//  3Speak is still encoding. The report post takes the video's permlink, and that is how the
//  server links the two on 3Speak. Foundation only, so it is unit tested.
//

import Foundation

struct ThreeSpeakVideo: Codable, Equatable {
    static let embedBase = "https://embed2.3speak.tv"
    /// Uploads per account per rolling day; the server enforces it.
    static let dailyLimit = 10

    enum Status: String, Codable {
        case uploading, processing, published, failed, deleted
        /// 3Speak has no record of it: a token was issued but the file never arrived.
        case missing
        /// Already used in a report.
        case posted
        /// 3Speak couldn't be reached, or answered with a status we don't know.
        case unknown
    }

    var owner: String
    var permlink: String
    var embedURL: String
    var duration: Double = 0
    /// 3Speak's own picture of the video, or nil.
    var thumbnail: String?
    /// The frame sent from this phone, or nil. Only this one goes in the report's text.
    var frame: String?
    var status = Status.unknown
    var encodingProgress: Double = 0
    var created = ""
    /// The day of the report this video was sent with, in `sent` only.
    var sentFor: String?

    /// A row of GET /video/myUploads; nil without a permlink.
    init?(owner: String, row: [String: Any]) {
        guard let permlink = row["permlink"] as? String, !permlink.isEmpty, !owner.isEmpty else { return nil }
        self.owner = owner
        self.permlink = permlink
        let embed = row["embed_url"] as? String ?? ""
        embedURL = ThreeSpeakVideo.isPlayer(embed) ? embed : "https://play.3speak.tv/embed?v=\(owner)/\(permlink)"
        created = row["created"] as? String ?? ""
    }

    /// The link goes into the report and is searched for there, so only a real 3Speak one will do.
    private static func isPlayer(_ link: String) -> Bool {
        guard link.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URL(string: link), url.scheme == "https", let host = url.host else { return false }
        return host == "3speak.tv" || host.hasSuffix(".3speak.tv")
    }

    var statusURL: URL? { return URL(string: ThreeSpeakVideo.embedBase + "/video/" + permlink) }
    var watchURL: String { return "https://3speak.tv/watch?v=\(owner)/\(permlink)" }
    /// The report that used this video.
    var postURL: URL? { return URL(string: "https://actifit.io/@\(owner)/\(permlink)") }

    /// 3Speak's public status reply; nil when it couldn't be reached.
    mutating func apply(status reply: [String: Any]?) {
        guard let reply = reply else { status = .unknown; return }
        guard let name = reply["status"] as? String else { status = .missing; return }   // {"error":"Video not found"}
        status = Status(rawValue: name) ?? .unknown
        encodingProgress = ThreeSpeakVideo.number(reply["encodingProgress"])
        duration = ThreeSpeakVideo.number(reply["duration"])
        if let url = reply["thumbnail_url"] as? String, !url.isEmpty { thumbnail = url }
    }

    private static func number(_ value: Any?) -> Double {
        let n = (value as? NSNumber)?.doubleValue ?? Double(value as? String ?? "") ?? 0
        return n.isFinite ? min(max(0, n), 86_400) : 0   // a day; Int() crashes on a huge one
    }

    /// Only once 3Speak has the file, or right after this phone finished sending it (3Speak may
    /// still say "uploading" for a moment).
    func canAttach(uploadedHere: Bool) -> Bool {
        return status == .processing || status == .published || (uploadedHere && status == .uploading)
    }

    // MARK: Report text

    /// The embed URL on its own line (Hive sites turn it into a player), then a link for apps
    /// that don't. With a frame the link is the frame: a report's first image is its cover.
    var reportSnippet: String {
        let link = frame.map { "[![Watch on 3speak.tv](\($0))](\(watchURL))" } ?? "▶ [Watch on 3speak.tv](\(watchURL))"
        return embedURL + "\n\n" + link
    }

    func isIn(_ text: String) -> Bool { return text.contains(embedURL) }

    /// The report with the video at the top; not added twice.
    func addedToTop(of text: String) -> String {
        return isIn(text) ? text : reportSnippet + "\n\n" + text
    }

    /// The report without this video's lines.
    func removed(from text: String) -> String {
        guard text.contains(embedURL) || text.contains(watchURL) else { return text }
        return text.components(separatedBy: "\n")
            .filter { !$0.contains(embedURL) && !$0.contains(watchURL) }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Report post

    /// The fields the report post adds for its video: the json_metadata "video" object (PeakD
    /// and Ecency build the player from info.author and info.permlink), 3Speak's beneficiaries
    /// for regular accounts, and the permlink the post takes.
    func postFields(title: String) -> [String: Any] {
        let picture = frame ?? thumbnail
        var info: [String: Any] = [
            "platform": "3speak", "author": owner, "permlink": permlink, "title": title,
            "sourceMap": picture.map { [["type": "thumbnail", "url": $0]] } ?? []
        ]
        if duration > 0 { info["duration"] = duration }
        var video: [String: Any] = ["platform": "3speak", "url": embedURL, "reusable": false, "info": info]
        if let picture = picture { video["thumbnail"] = picture }
        let json = (try? JSONSerialization.data(withJSONObject: video)).flatMap { String(data: $0, encoding: .utf8) }
        return [
            "video": json ?? "",
            "spkPermlink": permlink,
            "spkBenefic": [["account": "encoder.pay", "weight": 100], ["account": "threespeakfund", "weight": 1000]]
        ]
    }

    /// Whether a condenser_api.get_content reply is the post with this video's permlink; nil when it isn't an answer.
    /// For no such post, nodes answer with an error that says so, or (older ones) an empty author.
    func isExistingPost(_ reply: [String: Any]?) -> Bool? {
        if let error = reply?["error"] as? [String: Any], let data = try? JSONSerialization.data(withJSONObject: error) {
            let text = String(data: data, encoding: .utf8) ?? ""
            return text.range(of: "Post \\S+ (does not exist|was deleted)", options: .regularExpression) == nil ? nil : false
        }
        guard let post = reply?["result"] as? [String: Any], let author = post["author"] as? String else { return nil }
        if author.isEmpty { return false }
        return author == owner && post["permlink"] as? String == permlink ? true : nil
    }

    // MARK: Draft

    /// The video picked for the report being written, kept with the draft text.
    static var saved: ThreeSpeakVideo? {
        get { return stored("threeSpeakVideo") }
        set { store(newValue, "threeSpeakVideo") }
    }

    /// The video of a report that was sent without a success reply: it may be on Hive anyway.
    static var sent: ThreeSpeakVideo? {
        get { return stored("threeSpeakSent") }
        set { store(newValue, "threeSpeakSent") }
    }

    private static func stored(_ key: String) -> ThreeSpeakVideo? {
        return UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(ThreeSpeakVideo.self, from: $0) }
    }

    private static func store(_ video: ThreeSpeakVideo?, _ key: String) {
        UserDefaults.standard.set(video.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
    }

    // MARK: Labels

    /// "0:08", "1:42", "12:05".
    static func durationLabel(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// The server's "2026-11-20T12:24:00.000Z".
    static func date(_ created: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f.date(from: String(created.prefix(19)))
    }

    /// How many of these count against the daily limit (the server's rolling 24 hours).
    static func uploadsInLastDay(_ videos: [ThreeSpeakVideo], now: Date = Date()) -> Int {
        return videos.filter { v in date(v.created).map { now.timeIntervalSince($0) < 86400 } ?? false }.count
    }
}

/// Copy under Android's vid_* and vids_* keys, English fallback here.
enum VideoText {
    static var title: String { return Copy.text("vids_sheet_title", "Your videos") }
    static func subtitle(_ used: Int) -> String {
        return Copy.format("vids_sheet_subtitle", "Hosted on 3Speak · %1$ld of %2$ld uploads today", used, ThreeSpeakVideo.dailyLimit)
    }
    static var gallery: String { return Copy.text("vids_from_gallery", "From gallery") }
    static var record: String { return Copy.text("vids_record", "Record") }
    static var recent: String { return Copy.text("vids_recent", "Recent uploads") }
    static var refresh: String { return Copy.text("vids_refresh", "Refresh list") }
    static var play: String { return Copy.text("vids_play", "Play video") }
    static var add: String { return Copy.text("vid_add", "Add") }
    static var added: String { return Copy.text("vid_added", "Added") }
    static var viewPost: String { return Copy.text("vid_view_post", "View post") }
    static var uploading: String { return Copy.text("vid_uploading_title", "Uploading your video") }
    static var starting: String { return Copy.text("vid_upload_starting", "Starting upload…") }
    static func bytes(_ sent: String, _ total: String) -> String {
        return Copy.format("vid_upload_bytes", "%1$@ of %2$@ MB", sent, total)
    }
    /// iOS stops the transfer soon after the app leaves the screen, so not Android's wording.
    static var uploadNote: String { return Copy.text("vid_uploading_note_ios", "You can close this screen. Keep Actifit open until the upload finishes.") }
    static var done: String { return Copy.text("vid_upload_done", "Video uploaded! You can add it to your report now. 3Speak finishes processing it in a few minutes.") }
    static var failed: String { return Copy.text("vid_upload_failed", "Video upload failed. Please check your connection and try again.") }
    static var unavailable: String { return Copy.text("vid_upload_unavailable", "Video upload is not available right now. Please try again later.") }
    static var oneAtATime: String { return Copy.text("vid_one_at_a_time", "One upload at a time") }
    static var noPicture: String { return Copy.text("vid_no_picture_ios", "This file can't be read as a video. Please pick another one.") }
    static var alreadyPosted: String { return Copy.text("vid_already_posted_ios", "This video is already in an earlier report, so it was taken out of this one. Tap Post again to post without it.") }
    static var cannotCheck: String { return Copy.text("vid_cannot_check_ios", "Could not check if this video is already in another report. Please try again in a moment.") }
    static var cannotCheckLast: String { return Copy.text("vid_cannot_check_last_ios", "Could not check if your last report went through. Please try again in a moment.") }
    static var loadFailed: String { return Copy.text("vids_list_load_failed", "Could not load your videos. Tap refresh to try again.") }
    static var emptyTitle: String { return Copy.text("vids_empty_title", "Show your workout") }
    static var emptyBody: String { return Copy.text("vids_empty_body", "Add a short clip to today’s report. It plays right inside your post on Hive.") }
    static var tips: [String] {
        return [Copy.text("vids_tip_short", "Short clips work best: under 2 minutes"),
                Copy.text("vids_tip_processing", "Ready to add while it’s still processing"),
                Copy.text("vids_tip_one_report", "Each video can go in one report")]
    }

    static func status(_ video: ThreeSpeakVideo) -> String {
        switch video.status {
        case .uploading: return Copy.text("vid_status_uploading", "Uploading")
        case .processing: return Copy.format("vid_status_processing", "Processing · %1$@%%", String(Int(min(100, video.encodingProgress))))
        case .published: return Copy.text("vid_status_ready", "Ready")
        case .failed: return Copy.text("vid_status_failed", "Failed")
        case .deleted: return Copy.text("vid_status_deleted", "Deleted")
        case .missing: return Copy.text("vid_status_missing", "Upload didn’t finish")
        case .posted: return Copy.text("vid_status_posted", "In a report")
        case .unknown: return Copy.text("vid_status_unknown", "Waiting for 3Speak")
        }
    }
}
