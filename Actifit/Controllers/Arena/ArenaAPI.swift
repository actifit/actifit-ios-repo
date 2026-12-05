//
//  ArenaAPI.swift
//  Actifit
//
//  The Arena (challenge engine) backend, ported from Android's ArenaApi.java.
//
//  Reads are public GETs. Writes are chain-first: a join/leave is a posting-auth
//  `custom_json` with id "actifit_arena", signed on the device and broadcast straight to Hive
//  (HiveBroadcaster); the backend no longer signs for the app. There is NO confirm call: the
//  backend tails the chain and applies the op a few seconds later, so callers keep the new
//  state optimistically (see ArenaPendingStore).
//
//  Every completion runs on the main queue.
//

import Foundation

enum ArenaAPI {

    static let baseURL = "https://api.actifit.io/"
    private static let readTimeout: TimeInterval = 15

    /// Public challenges, optionally filtered by one state and/or a participant.
    /// nil means the request failed, which is not the same as an empty list.
    static func listChallenges(state: String?, entity: String?, completion: @escaping ([ArenaChallenge]?) -> Void) {
        var query: [String] = []
        if let state = state { query.append("state=" + enc(state)) }
        if let entity = entity, !entity.isEmpty { query.append("entity=" + enc(entity)) }
        let url = baseURL + "arena/challenges" + (query.isEmpty ? "" : "?" + query.joined(separator: "&"))
        read(url) { data, _ in
            guard let data = data,
                  let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
                return completion(nil)
            }
            completion(arr.map { ArenaChallenge(json: $0) }.filter { !$0.id.isEmpty })
        }
    }

    /// One challenge with its participants; `viewer` marks whether they are in it.
    static func challenge(id: String, viewer: String, completion: @escaping (_ challenge: ArenaChallenge?, _ notFound: Bool) -> Void) {
        read(baseURL + "arena/challenges/" + enc(id)) { data, status in
            guard let data = data,
                  let doc = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let c = ArenaChallenge.fromDetail(doc, viewer: viewer) else {
                return completion(nil, status == 404)
            }
            completion(c, false)
        }
    }

    /// The standings board. The backend sends an empty body until one has been computed, so
    /// rows are empty in that case and nil only when the fetch itself failed.
    static func standings(id: String, completion: @escaping (_ rows: [ArenaStandingRow]?, _ computedAt: Date?) -> Void) {
        read(baseURL + "arena/standings?id=" + enc(id)) { data, _ in
            guard let data = data else { return completion(nil, nil) }
            guard let doc = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return completion([], nil)   // empty or malformed board: show the empty state
            }
            completion(ArenaChallenge.standings(from: doc), ArenaLogic.parseDate(doc["computed_at"] as? String))
        }
    }

    /// Badges a user has earned in public challenges, and the total count; empty on failure.
    static func badges(user: String, completion: @escaping (_ badges: [ArenaBadge], _ total: Int) -> Void) {
        read(baseURL + "arena/badges/" + enc(user) + "?limit=20") { data, _ in
            guard let data = data,
                  let doc = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return completion([], 0)
            }
            let badges = ArenaChallenge.badges(from: doc)
            completion(badges, max((doc["count"] as? NSNumber)?.intValue ?? 0, badges.count))
        }
    }

    /// The viewer's check-in status on a routine challenge, read uncached. nil when the request
    /// failed or the answer is not a status.
    static func checkinStatus(id: String, user: String, completion: @escaping (ArenaCheckinStatus?) -> Void) {
        guard !user.isEmpty else { return DispatchQueue.main.async { completion(nil) } }
        read(baseURL + "arena/challenges/" + enc(id) + "/checkins/" + enc(user)) { data, _ in
            guard let data = data,
                  let doc = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return completion(nil)
            }
            completion(ArenaCheckinStatus(json: doc))
        }
    }

    /// A challenge's routine content (GET arena/routines/:id), through ArenaRoutineStore.
    /// `fresh` is nil when the request failed; `etagMatched` when the server answered 304.
    static func routine(id: String, etag: String?,
                        completion: @escaping (_ fresh: (data: Data, etag: String?)?, _ etagMatched: Bool) -> Void) {
        guard let url = URL(string: baseURL + "arena/routines/" + enc(id)) else {
            return DispatchQueue.main.async { completion(nil, false) }
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: readTimeout)
        if let etag = etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        URLSession.shared.dataTask(with: request) { data, response, error in
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            let tag = http?.allHeaderFields.first { ($0.key as? String)?.lowercased() == "etag" }?.value as? String
            DispatchQueue.main.async {
                if error == nil && status == 304 { return completion(nil, true) }
                guard error == nil, (200..<300).contains(status), let data = data else { return completion(nil, false) }
                completion((data, tag), false)
            }
        }.resume()
    }

    /// The signed operation's json, written the same way every time.
    static func opJson(_ op: ArenaLogic.Op, challengeId: String) -> String {
        return ArenaLogic.opJson(op.rawValue, challengeId: challengeId)
    }

    /// Signs today's routine check-in and broadcasts it. Like join/leave the backend indexes it a
    /// few seconds later, so the caller polls checkinStatus for confirmation. Not kept in
    /// ArenaPendingStore (one pending op per user and challenge; a check-in would overwrite a
    /// pending join). A repeat on the same UTC day is a no-op on the backend, so a retry is safe.
    static func checkin(user: String, challengeId: String,
                        completion: @escaping (_ ok: Bool, _ ambiguous: Bool, _ message: String?) -> Void) {
        guard !user.isEmpty, !challengeId.isEmpty else {
            return DispatchQueue.main.async { completion(false, false, nil) }
        }
        let operation = HiveOp.postingJson(account: user, id: "actifit_arena", json: ArenaLogic.opJson(ArenaLogic.opCheckin, challengeId: challengeId))
        HiveBroadcaster.broadcast([operation], role: .posting) { r in
            completion(r.ok, r.ambiguous, r.error)
        }
    }

    /// Signs a join or leave on the device and broadcasts it. ok means it is on chain, not that
    /// the backend accepted it: a rejected op is silent, so the pending state just never
    /// confirms. ambiguous: it may still land, so the caller keeps the pending state. message is
    /// fit to show when !ok.
    static func send(_ op: ArenaLogic.Op, user: String, challengeId: String,
                     completion: @escaping (_ ok: Bool, _ ambiguous: Bool, _ message: String?) -> Void) {
        guard !user.isEmpty, !challengeId.isEmpty else {
            return DispatchQueue.main.async { completion(false, false, nil) }
        }
        let operation = HiveOp.postingJson(account: user, id: "actifit_arena", json: opJson(op, challengeId: challengeId))
        HiveBroadcaster.broadcast([operation], role: .posting) { r in
            completion(r.ok, r.ambiguous, r.error)
        }
    }

    /// Data is nil on a transport error or a non-2xx status.
    private static func read(_ urlString: String, completion: @escaping (_ data: Data?, _ status: Int?) -> Void) {
        guard let url = URL(string: urlString) else {
            return DispatchQueue.main.async { completion(nil, nil) }
        }
        // Membership and standings must reflect the server, not a cached response.
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: readTimeout)
        URLSession.shared.dataTask(with: request) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode
            let ok = error == nil && (status.map { (200..<300).contains($0) } ?? false)
            DispatchQueue.main.async { completion(ok ? (data ?? Data()) : nil, status) }
        }.resume()
    }

    /// Strict query/path encoding: rolled-over ids contain "@", which must not pass through raw.
    private static func enc(_ s: String) -> String { return HiveURL.component(s) }
}

/// Served routine content, kept on disk (Caches/arena_routines/<id>.json) with its ETag, so a
/// routine shows offline and a refresh costs a 304. Content changes are rare, so a copy fetched
/// this run is used without asking again. Main queue only.
enum ArenaRoutineStore {

    private static var memory: [String: ArenaRoutineDoc] = [:]
    private static var checked = Set<String>()
    private static var waiting: [String: [(ArenaRoutineDoc?) -> Void]] = [:]

    private static var folder: URL? {
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("arena_routines", isDirectory: true)
    }

    private static func file(_ id: String, _ ext: String) -> URL? {
        return folder?.appendingPathComponent(id + "." + ext)
    }

    /// What is on hand without the network: this run's copy, else the one on disk.
    static func cached(_ id: String) -> ArenaRoutineDoc? {
        if let doc = memory[id] { return doc }
        guard let url = file(id, "json"), let data = try? Data(contentsOf: url),
              let doc = parse(data, id: id) else { return nil }
        memory[id] = doc
        return doc
    }

    /// The routine, refreshed once per run. Falls back to the cached copy when the request
    /// fails; nil only when there is neither.
    static func load(_ id: String, completion: @escaping (ArenaRoutineDoc?) -> Void) {
        guard id.range(of: "^[a-z0-9_]{1,60}$", options: .regularExpression) != nil else {
            return DispatchQueue.main.async { completion(nil) }
        }
        if checked.contains(id), let doc = cached(id) {
            return DispatchQueue.main.async { completion(doc) }
        }
        // One request per id, however many screens ask at once.
        if waiting[id] != nil { waiting[id]?.append(completion); return }
        waiting[id] = [completion]
        let have = cached(id)
        let etag = have == nil ? nil : file(id, "etag").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        ArenaAPI.routine(id: id, etag: etag) { fresh, matched in
            var doc = have
            if let fresh = fresh, let parsed = parse(fresh.data, id: id) {
                doc = parsed
                save(id, fresh.data, etag: fresh.etag)
            }
            if fresh != nil || matched { checked.insert(id) }
            if let doc = doc { memory[id] = doc }
            let callbacks = waiting.removeValue(forKey: id) ?? []
            callbacks.forEach { $0(doc) }
        }
    }

    /// A document for another id (or one that doesn't parse) is never used.
    private static func parse(_ data: Data, id: String) -> ArenaRoutineDoc? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let doc = ArenaRoutineDoc(json: o), doc.id == id else { return nil }
        return doc
    }

    private static func save(_ id: String, _ data: Data, etag: String?) {
        guard let folder = folder, let json = file(id, "json"), let tag = file(id, "etag") else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: json, options: .atomic)
        if let etag = etag { try? etag.write(to: tag, atomically: true, encoding: .utf8) }
        else { try? FileManager.default.removeItem(at: tag) }
    }

    /// The level the viewer picked for a routine, nil until they pick one.
    static func level(_ id: String) -> String? {
        return UserDefaults.standard.string(forKey: "arenaRoutineLevel|" + id)
    }

    static func setLevel(_ level: String, for id: String) {
        UserDefaults.standard.set(level, forKey: "arenaRoutineLevel|" + id)
    }
}

/// Remembers a check-in being recorded (signed, not yet seen by the backend), per user and
/// challenge, so leaving and reopening the screen, or the app being closed, keeps showing
/// "Recording" instead of offering a second check-in. Dropped once confirmed, failed, or past
/// the poll limit.
enum ArenaCheckinStore {

    private static let defaultsKey = "arenaCheckinRecording"

    private static func key(_ user: String, _ challengeId: String) -> String {
        return user + "|" + challengeId
    }

    private static var all: [String: TimeInterval] {
        get { return UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: TimeInterval] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    /// When the recording check-in was started (taken before signing), if one is in flight.
    static func recordingSince(user: String, challengeId: String) -> Date? {
        return all[key(user, challengeId)].map { Date(timeIntervalSince1970: $0) }
    }

    static func put(user: String, challengeId: String, startedAt: Date) {
        all[key(user, challengeId)] = startedAt.timeIntervalSince1970
    }

    static func clear(user: String, challengeId: String) {
        all[key(user, challengeId)] = nil
    }
}

/// Remembers a join/leave the user just broadcast, per user and challenge. The backend only
/// indexes the op a few seconds later, so without this the "Joined" state would vanish the
/// moment the screen is reopened.
enum ArenaPendingStore {

    private static let defaultsKey = "arenaPending"

    private static func key(_ user: String, _ challengeId: String) -> String {
        return user + "|" + challengeId
    }

    private static var all: [String: [String: Any]] {
        get { return UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: [String: Any]] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    static func put(user: String, challengeId: String, op: ArenaLogic.Op, at: Date = Date()) {
        all[key(user, challengeId)] = ["op": op.rawValue, "at": at.timeIntervalSince1970]
    }

    static func get(user: String, challengeId: String) -> (op: ArenaLogic.Op, at: Date)? {
        guard let entry = all[key(user, challengeId)],
              let op = (entry["op"] as? String).flatMap(ArenaLogic.Op.init(rawValue:)),
              let at = entry["at"] as? TimeInterval else { return nil }
        return (op, Date(timeIntervalSince1970: at))
    }

    static func clear(user: String, challengeId: String) {
        all[key(user, challengeId)] = nil
    }

    /// Membership as far as we can tell, without consuming the stored op.
    static func membership(user: String, challenge: ArenaChallenge) -> ArenaLogic.Membership {
        guard !user.isEmpty else { return .notJoined }
        let p = get(user: user, challengeId: challenge.id)
        return ArenaLogic.membership(serverJoined: challenge.serverJoined, op: p?.op, at: p?.at ?? Date(), now: Date())
    }

    /// Drops the stored op once the server has caught up with it or it has gone unconfirmed
    /// past the TTL. Returns true when it expired, so the caller can say so.
    static func settle(user: String, challenge: ArenaChallenge) -> Bool {
        guard let p = get(user: user, challengeId: challenge.id) else { return false }
        let expired = ArenaLogic.pendingExpired(serverJoined: challenge.serverJoined, op: p.op, at: p.at, now: Date())
        if expired || ArenaLogic.pendingConfirmed(serverJoined: challenge.serverJoined, op: p.op) {
            clear(user: user, challengeId: challenge.id)
        }
        return expired
    }
}
