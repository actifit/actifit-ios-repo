//
//  ArenaShare.swift
//  Actifit
//
//  "Share your check-in": an optional short post (a reply under the current ecency.waves or
//  peak.snaps container) after an Arena routine check-in. The arena marker in json_metadata lets
//  the Spotlight bot find a finisher's share of this round (it matches on arena.round_id).
//  Same text, metadata and permlink shape as Android's ArenaShare.java. Foundation only, so it
//  is unit tested; ArenaShareViewController does the fetching and signing.
//

import Foundation

enum ArenaShare {

    static let link = "actifit.io/arena"
    static let tags = "#actifit #actifitarena"

    /// Where the reply goes: under the container account's current thread post.
    enum Container: String, CaseIterable {
        case waves = "ecency.waves"
        case snaps = "peak.snaps"

        var label: String { return self == .waves ? "Ecency Waves" : "PeakD Snaps" }
        /// The permlink prefix of the container's thread posts (its other root posts, such as
        /// announcements, are not where replies go).
        var threadPrefix: String { return self == .waves ? "waves-" : "snap-container-" }
        var site: String { return self == .waves ? "https://ecency.com" : "https://peakd.com" }
    }

    /// The series a round belongs to: its parent_id, else the part of its id before "@".
    static func seriesId(parentId: String, roundId: String) -> String {
        if !parentId.isEmpty { return parentId }
        if let at = roundId.firstIndex(of: "@"), at > roundId.startIndex { return String(roundId[..<at]) }
        return roundId
    }

    /// `head`: the localized "Day n/total of the title ✅" (or "Session n/total"); `detail`:
    /// today's routine and level, may be empty; `joinMe`: the localized "join me".
    static func body(head: String, detail: String, joinMe: String) -> String {
        var s = head
        let d = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        if !d.isEmpty { s += " " + d }
        return s + " — " + joinMe + ": " + link + " " + tags
    }

    /// Today's routine for the text: its title, plus " (Level)" when it has more than one level.
    static func detail(title: String, levelLabel: String?) -> String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let level = levelLabel, !level.isEmpty else { return t }
        return t.isEmpty ? level : t + " (" + level + ")"
    }

    /// json_metadata for the reply. `day` is the n shown in the text. Keys sorted, so a retry of
    /// the same reply signs the same operation.
    static func metadata(seriesId: String, roundId: String, day: Int, appVersion: String?) -> String {
        var meta: [String: Any] = [
            "tags": ["hive-193552", "actifit", "actifitarena"],
            "app": "actifit",
            "arena": ["challenge_id": seriesId, "round_id": roundId, "day": day]
        ]
        if let v = appVersion, !v.isEmpty { meta["appVersion"] = v }
        guard let data = try? JSONSerialization.data(withJSONObject: meta, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return "{}" }
        return json
    }

    /// The same shape as the Waves screen's replies: "wave-actifit-<user><utc stamp>".
    static func permlink(_ c: Container, user: String, now: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMddHHmmssSSS'Z'"
        let p = (c == .waves ? "wave-" : "snap-") + "actifit-" + user.replacingOccurrences(of: ".", with: "-") + f.string(from: now)
        return p.replacingOccurrences(of: "[^a-zA-Z0-9-]", with: "", options: .regularExpression).lowercased()
    }

    /// The container's current thread among its newest root posts (newest first): the first
    /// whose permlink has the thread prefix, else the newest. No age check: a thread can stay
    /// open for weeks.
    static func pickContainerPost(_ posts: [[String: Any]], container: Container) -> (author: String, permlink: String)? {
        let roots: [(author: String, permlink: String)] = posts.compactMap { p in
            guard let a = p["author"] as? String, a == container.rawValue,
                  let pl = p["permlink"] as? String, !pl.isEmpty,
                  ((p["parent_author"] as? String) ?? "").isEmpty else { return nil }
            return (a, pl)
        }
        return roots.first { $0.permlink.hasPrefix(container.threadPrefix) } ?? roots.first
    }

    /// Where the posted reply can be seen: the container's own frontend.
    static func replyURL(_ c: Container, author: String, permlink: String) -> String {
        return c.site + "/@" + author + "/" + permlink
    }

    /// "This user already shared this round's day", so the button gives way after a share.
    static func sharedKey(user: String, roundId: String, day: String) -> String {
        return "arena_shared_" + user + "_" + roundId + "_" + day
    }

    /// A reply signed and sent but not known to be on chain. Saved before signing, so any later
    /// try (even after the app was closed) re-sends this permlink under this parent: on chain
    /// that can only edit the reply, never add a second one.
    struct Attempt: Codable, Equatable {
        let container: String
        let permlink: String
        let parentAuthor: String
        let parentPermlink: String
        let body: String
    }

    static func attempt(for sharedKey: String, in defaults: UserDefaults = .standard) -> Attempt? {
        return defaults.data(forKey: "arena_share_attempt_" + sharedKey).flatMap { try? JSONDecoder().decode(Attempt.self, from: $0) }
    }

    static func setAttempt(_ a: Attempt?, for sharedKey: String, in defaults: UserDefaults = .standard) {
        let key = "arena_share_attempt_" + sharedKey
        if let data = a.flatMap({ try? JSONEncoder().encode($0) }) { defaults.set(data, forKey: key) }
        else { defaults.removeObject(forKey: key) }
    }
}
