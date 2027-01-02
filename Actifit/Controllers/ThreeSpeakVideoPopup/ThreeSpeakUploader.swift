//
//  ThreeSpeakUploader.swift
//  Actifit
//
//  Sends a video to 3Speak and lists the user's uploads (see ThreeSpeakVideo). One upload at a
//  time, kept here rather than in the screen so closing the screen doesn't stop it: its one-time
//  token is already spent. Main thread only, except where noted.
//

import AVFoundation
import TUSKit
import UIKit

final class ThreeSpeakUploader {
    static let shared = ThreeSpeakUploader()
    /// Posted when the running upload moves on or ends.
    static let changed = Notification.Name("ThreeSpeakUploaderChanged")

    struct Upload {
        let owner: String
        var sent = 0
        var total = 0
        var seconds: Double = 0
        var frame: UIImage?
    }

    private(set) var current: Upload? {
        didSet { NotificationCenter.default.post(name: ThreeSpeakUploader.changed, object: nil) }
    }
    /// Uploads finished in this run.
    private(set) var uploadedHere: Set<String> = []
    private var transfer: TusTransfer?

    /// Frames sent from this phone, by permlink: 3Speak's own thumbnail may be the report's image.
    private static let framesKey = "threeSpeakFrames"

    // MARK: - Upload

    /// `file` is taken over and deleted at the end.
    func start(file: URL, owner: String) {
        guard current == nil else { try? FileManager.default.removeItem(at: file); return }
        current = Upload(owner: owner)
        // iOS gives a few minutes at most after the app leaves the screen.
        var background = UIBackgroundTaskInvalid
        background = UIApplication.shared.beginBackgroundTask { UIApplication.shared.endBackgroundTask(background) }
        Task { @MainActor in
            let error = await self.run(file: file, owner: owner)
            try? FileManager.default.removeItem(at: file)
            self.transfer = nil
            self.current = nil
            if owner == arenaCurrentUser() { ThreeSpeakUploader.tell(error ?? VideoText.done) }
            UIApplication.shared.endBackgroundTask(background)
        }
    }

    /// On whatever screen is open by then, except the age block screen.
    private static func tell(_ message: String) {
        guard !AgeGate.mustBlock else { return }
        var top = UIApplication.shared.keyWindow?.rootViewController
        while let next = top?.presentedViewController, !(next is UIAlertController) { top = next }
        if let top = top { WorkoutUI.toast(top, message) }
    }

    /// nil when the video reached 3Speak, else what to tell the user.
    @MainActor
    private func run(file: URL, owner: String) async -> String? {
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int ?? 0
        guard size > 0 else { return VideoText.failed }
        // Checked before asking for a token: each one counts against the daily limit.
        guard let (seconds, frame) = await ThreeSpeakUploader.preview(of: file) else { return VideoText.noPicture }
        current?.total = size
        current?.seconds = seconds
        current?.frame = frame

        // The token goes to whoever is logged in now.
        guard owner == arenaCurrentUser() else { return VideoText.failed }
        let reply = await ThreeSpeakUploader.session("video/uploadToken", body: ["short": false])
        guard let token = reply?["token"] as? String, !token.isEmpty,
              let permlink = reply?["permlink"] as? String, !permlink.isEmpty,
              let server = URL(string: reply?["upload_url"] as? String ?? ThreeSpeakVideo.embedBase + "/uploads") else {
            guard let reply = reply else { return VideoText.failed }
            if SessionReply.isExpired(reply) { return GadgetText.sessionExpired }
            return reply["error"] as? String ?? VideoText.unavailable
        }

        let transfer = TusTransfer()
        self.transfer = transfer
        let sent = await transfer.send(file: file, to: server, token: token, seconds: seconds) { [weak self] bytes in
            self?.current?.sent = bytes
        }
        guard sent else { return VideoText.failed }
        uploadedHere.insert(permlink)
        // best effort: a missing frame never fails the upload
        if let frame = frame, let url = try? await ImageUploadManager().uploadImage(frame) {
            saveFrame(url, permlink: permlink)
        }
        return nil
    }

    /// `markdown` is ImageUploadManager's "![](url)", or "" when it failed.
    private func saveFrame(_ markdown: String, permlink: String) {
        let url = markdown.replacingOccurrences(of: "![](", with: "").replacingOccurrences(of: ")", with: "")
        guard !url.isEmpty else { return }
        var frames = UserDefaults.standard.dictionary(forKey: ThreeSpeakUploader.framesKey) ?? [:]
        frames[permlink] = url
        UserDefaults.standard.set(frames, forKey: ThreeSpeakUploader.framesKey)
    }

    /// The length in seconds, and the frame a quarter into the video at most 1280 points wide;
    /// nil when the file has no picture track.
    private static func preview(of file: URL) async -> (Double, UIImage?)? {
        return await withCheckedContinuation { c in
            DispatchQueue.global(qos: .userInitiated).async {
                let asset = AVURLAsset(url: file)
                guard !asset.tracks(withMediaType: .video).isEmpty else { return c.resume(returning: nil) }
                let seconds = asset.duration.seconds.isFinite ? asset.duration.seconds : 0
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 1280, height: 1280)
                let at = CMTime(seconds: seconds / 4, preferredTimescale: 600)
                let image = try? generator.copyCGImage(at: at, actualTime: nil)
                c.resume(returning: (seconds, image.map { UIImage(cgImage: $0) }))
            }
        }
    }

    // MARK: - List

    /// The user's recent uploads, newest first, each with 3Speak's status; nil when our server
    /// couldn't be reached.
    @MainActor
    func uploads(owner: String) async -> [ThreeSpeakVideo]? {
        guard let rows = await ThreeSpeakUploader.session("video/myUploads")?["uploads"] as? [[String: Any]] else { return nil }
        let frames = UserDefaults.standard.dictionary(forKey: ThreeSpeakUploader.framesKey) as? [String: String] ?? [:]
        let here = uploadedHere
        var videos = rows.compactMap { ThreeSpeakVideo(owner: owner, row: $0) }
        await withTaskGroup(of: (Int, ThreeSpeakVideo).self) { group in
            for (i, row) in videos.enumerated() {
                group.addTask {
                    var v = row
                    v.apply(status: await ThreeSpeakUploader.json(v.statusURL.map { URLRequest(url: $0) }))
                    v.frame = frames[v.permlink]
                    if v.canAttach(uploadedHere: here.contains(v.permlink)), await ThreeSpeakUploader.isPosted(v) == true {
                        v.status = .posted
                    }
                    return (i, v)
                }
            }
            for await (i, v) in group { videos[i] = v }
        }
        return videos
    }

    /// Whether a post already has this video's permlink; nil when no Hive node answered.
    static func isPosted(_ video: ThreeSpeakVideo) async -> Bool? {
        for node in FriendsAPI.hiveNodes.prefix(3) {
            guard let url = URL(string: node) else { continue }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.addBasicHeaderFields()
            request.appendBodyWith(json: ["jsonrpc": "2.0", "id": 1, "method": "condenser_api.get_content",
                                          "params": [video.owner, video.permlink]])
            if let answer = ThreeSpeakVideo.isExistingPost(await json(request)) { return answer }
        }
        return nil
    }

    // MARK: - Calls

    /// A call to Actifit's server with the session. An expired session is renewed once.
    private static func session(_ path: String, body: [String: Any]? = nil, mayRefresh: Bool = true) async -> [String: Any]? {
        var request = URLRequest(url: URL(string: "https://api.actifit.io/" + path)!)
        request.addBroadCastHeaderWhenAfitSent()
        if let body = body {
            request.httpMethod = "POST"
            request.appendBodyWith(json: body)
        }
        let reply = await json(request, timeout: 20, ageGate: true)
        guard mayRefresh, let doc = reply, SessionReply.isExpired(doc) else { return reply }
        let renewed = await withCheckedContinuation { c in TokenManager.shared.refreshToken { c.resume(returning: $0) } }
        return renewed ? await session(path, body: body, mayRefresh: false) : reply
    }

    /// A JSON object reply, whatever the HTTP status; nil for anything else.
    private static func json(_ request: URLRequest?, timeout: TimeInterval = 5, ageGate: Bool = false) async -> [String: Any]? {
        guard var request = request else { return nil }
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { return nil }
        if ageGate, AgeBracket.isRestricted(status: (response as? HTTPURLResponse)?.statusCode, data: data) {
            await MainActor.run { AgeGate.refuse() }
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

/// One file to one TUS server with its one-time token. A dropped connection is picked up where
/// it stopped. TUSKit calls back on its own queues; everything here moves to the main one.
private final class TusTransfer: TUSClientDelegate {
    private static let chunk = 1024 * 1024
    private static let maxRetries = 6
    /// Checks, 2 seconds apart, without progress before giving up: 3 minutes. Counted
    /// rather than timed, so a pause while iOS suspends the app doesn't end the upload.
    private static let maxIdleChecks = 90

    private var client: TUSClient?
    private var onProgress: ((Int) -> Void)?
    private var done: ((Bool) -> Void)?
    private var retries = 0
    private var sent = 0
    private var idleChecks = 0

    func send(file: URL, to server: URL, token: String, seconds: Double, progress: @escaping (Int) -> Void) async -> Bool {
        onProgress = progress
        return await withCheckedContinuation { c in
            done = { c.resume(returning: $0) }
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let client = try TUSClient(server: server, sessionIdentifier: "3speak", sessionConfiguration: .default,
                                               chunkSize: TusTransfer.chunk)
                    try client.reset()   // leftovers of an earlier run: their tokens are dead
                    client.start()
                    client.delegate = self
                    DispatchQueue.main.sync { self.client = client }
                    var context = ["filename": file.lastPathComponent]
                    if seconds > 0 { context["duration"] = String(Int(seconds.rounded())) }
                    let id = try client.uploadFileAt(filePath: file, customHeaders: ["Authorization": "Bearer " + token], context: context)
                    DispatchQueue.main.async { self.watch(id) }
                } catch {
                    DispatchQueue.main.async { self.finish(false) }
                }
            }
        }
    }

    /// When only the reply to the last chunk was lost, a retry finds the file complete and TUSKit
    /// drops its record without calling `didFinishUpload`. It drops it for no other reason.
    private func watch(_ id: UUID) {
        guard done != nil, let client = client else { return }
        if let stored = try? client.getStoredUploads(), !stored.contains(where: { $0.id == id }) { return finish(true) }
        idleChecks += 1
        guard idleChecks < TusTransfer.maxIdleChecks else { return finish(false) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.watch(id) }
    }

    private func finish(_ ok: Bool) {
        let done = self.done
        self.done = nil
        if !ok { try? client?.reset() }
        client = nil
        done?(ok)
    }

    func progressFor(id: UUID, context: [String: String]?, bytesUploaded: Int, totalBytes: Int, client: TUSClient) {
        DispatchQueue.main.async {
            guard bytesUploaded > self.sent else { return }
            self.sent = bytesUploaded
            self.retries = 0
            self.idleChecks = 0
            self.onProgress?(min(bytesUploaded, totalBytes))
        }
    }

    func didFinishUpload(id: UUID, url: URL, context: [String: String]?, client: TUSClient) {
        DispatchQueue.main.async { self.finish(true) }
    }

    func uploadFailed(id: UUID, error: Error, context: [String: String]?, client: TUSClient) {
        DispatchQueue.main.async {
            guard self.retries < TusTransfer.maxRetries else { return self.finish(false) }
            self.retries += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(2 * self.retries)) {
                guard self.done != nil else { return }
                if (try? client.retry(id: id)) != true { self.finish(false) }
            }
        }
    }

    func didStartUpload(id: UUID, context: [String: String]?, client: TUSClient) {}
    func fileError(error: TUSClientError, client: TUSClient) {}
    func totalProgress(bytesUploaded: Int, totalBytes: Int, client: TUSClient) {}
}
