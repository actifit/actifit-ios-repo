//
//  BadgesAPI.swift
//  Actifit
//
//  The evolving-badge endpoints (see BadgeWave.swift for the contract). Every completion runs
//  on the main queue.
//

import Foundation

enum BadgesAPI {

    private static let base = ArenaAPI.baseURL
    private static let readTimeout: TimeInterval = 15
    private static let claimTimeout: TimeInterval = 20

    /// The catalog changes only with a server release: kept for the app's lifetime.
    private static var cachedCatalog: BadgeCatalog?
    /// Claims in flight, by badge id, with everyone waiting on each.
    private static var inFlight: [String: [(BadgeLogic.ClaimReply) -> Void]] = [:]

    static func catalog(completion: @escaping (BadgeCatalog?) -> Void) {
        if let c = cachedCatalog { return DispatchQueue.main.async { completion(c) } }
        getJSON(base + "badgeCatalog") { json in
            let c = json.flatMap(BadgeCatalog.init)
            if let c = c, !c.families.isEmpty { cachedCatalog = c }
            completion(c)
        }
    }

    /// nil when the request failed or the server answered {status:"error"}.
    static func progress(user: String, completion: @escaping (BadgeProgress?) -> Void) {
        guard !user.isEmpty else { return DispatchQueue.main.async { completion(nil) } }
        getJSON(base + "badgeProgress/" + enc(user)) { json in
            completion(json.flatMap(BadgeProgress.init))
        }
    }

    /// Recent /badgeClaimable counts by user. Cleared by a claim, so the count goes down at once.
    private static var claimableCache: [String: (count: Int, at: Date)] = [:]
    private static let claimableTTL: TimeInterval = 5 * 60
    /// Bumped by every claim: a count requested before a claim is never cached after it.
    private static var claimEpoch = 0

    /// How many badges `user` can claim now (public /badgeClaimable). nil on an HTTP or network
    /// error or any reply but success; a 404 before bot 0.3.20 is one of those.
    static func claimable(user: String, completion: @escaping (Int?) -> Void) {
        let key = user.lowercased()
        guard !key.isEmpty else { return DispatchQueue.main.async { completion(nil) } }
        if let c = claimableCache[key], Date().timeIntervalSince(c.at) < claimableTTL {
            return DispatchQueue.main.async { completion(c.count) }
        }
        let epoch = claimEpoch
        getJSON(base + "badgeClaimable/" + enc(key)) { json in
            let n = BadgeLogic.claimableCount(json)
            if let n = n, epoch == claimEpoch { claimableCache[key] = (n, Date()) }
            completion(n)
        }
    }

    /// The badge ids `user` holds (public: any profile); nil when the request failed.
    static func held(user: String, completion: @escaping (Set<String>?) -> Void) {
        guard !user.isEmpty, let url = URL(string: base + "userBadges/" + enc(user)) else {
            return DispatchQueue.main.async { completion(nil) }
        }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: readTimeout)
        URLSession.shared.dataTask(with: request) { data, response, error in
            let ok = error == nil && (200..<300).contains((response as? HTTPURLResponse)?.statusCode ?? 0)
            let json = ok ? data.flatMap { try? JSONSerialization.jsonObject(with: $0) } : nil
            DispatchQueue.main.async { completion(json is [Any] ? BadgeLogic.heldIds(json) : nil) }
        }.resume()
    }

    static func isClaiming(_ badge: String) -> Bool { return inFlight[badge] != nil }
    static var isClaimingAny: Bool { return !inFlight.isEmpty }

    /// Claims `badge` for the logged-in `user`. A refused or missing session token is renewed
    /// once from the stored posting key and the claim sent again (nothing was stored on a
    /// refused token, so that is safe). Never retried blindly otherwise: a claim the server
    /// stored but whose reply was lost shows up on the next progress read instead. A second
    /// call for a badge already in flight just waits for that claim's reply.
    static func claim(user: String, badge: String, completion: @escaping (BadgeLogic.ClaimReply) -> Void) {
        if inFlight[badge] != nil {
            inFlight[badge]?.append(completion)
            return
        }
        inFlight[badge] = [completion]
        let finish: (BadgeLogic.ClaimReply) -> Void = { reply in
            // Whatever the reply, the next count is read fresh.
            claimableCache.removeAll()
            claimEpoch += 1
            let waiting = inFlight.removeValue(forKey: badge) ?? []
            waiting.forEach { $0(reply) }
        }
        let sendAfterRefresh = {
            TokenManager.shared.refreshToken { ok in
                if ok { send(user: user, badge: badge, mayRefresh: false, finish: finish) } else { finish(.auth) }
            }
        }
        if UserDefaults.standard.authToken.isEmpty {
            sendAfterRefresh()
        } else {
            send(user: user, badge: badge, mayRefresh: true, finish: finish, refresh: sendAfterRefresh)
        }
    }

    private static func send(user: String, badge: String, mayRefresh: Bool,
                             finish: @escaping (BadgeLogic.ClaimReply) -> Void, refresh: (() -> Void)? = nil) {
        guard let url = URL(string: base + "claimBadge/?user=" + enc(user) + "&badge=" + enc(badge)) else {
            return finish(.unknown)
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: claimTimeout)
        request.httpMethod = "GET"
        request.addBroadCastHeaderWhenAfitSent()   // x-acti-token: Bearer <session>
        URLSession.shared.dataTask(with: request) { data, _, _ in
            let json = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
            let reply = BadgeLogic.classifyClaim(json)
            let stored = BadgeLogic.storedByThisClaim(json)
            DispatchQueue.main.async {
                if reply == .auth, mayRefresh, let refresh = refresh { return refresh() }
                if stored { recordOnChain(user: user, badge: badge) }
                finish(reply)
            }
        }.resume()
    }

    /// Best effort, as on Android: the server's claim is the truth, so a failed (or skipped, with
    /// no posting key saved) Hive record is neither retried nor reported.
    private static func recordOnChain(user: String, badge: String) {
        guard !HiveBroadcaster.storedPostingKey.isEmpty else { return }
        let op = HiveOp.postingJson(account: user, id: "actifit", json: BadgeLogic.claimedJson(badge))
        HiveBroadcaster.broadcast([op], role: .posting) { _ in }
    }

    private static func getJSON(_ urlString: String, completion: @escaping ([String: Any]?) -> Void) {
        guard let url = URL(string: urlString) else { return DispatchQueue.main.async { completion(nil) } }
        // Claims must show at once, not behind a cached response.
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: readTimeout)
        URLSession.shared.dataTask(with: request) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = (error == nil && (200..<300).contains(status))
                ? data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } : nil
            DispatchQueue.main.async { completion(json) }
        }.resume()
    }

    private static func enc(_ s: String) -> String { return HiveURL.component(s) }
}
