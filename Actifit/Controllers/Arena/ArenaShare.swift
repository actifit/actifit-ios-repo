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

/// "Join me in this challenge": a link to the challenge that carries the sharer as the referrer,
/// the same link the website's Invite friends panel builds (utils/arenaInvite.js), with
/// utm_source=ios because the share sheet hides which app was picked.
enum ArenaInvite {
    static let base = "https://actifit.io/arena/"

    /// The series for a recurring challenge, so the link outlives this round (a bare series id
    /// opens its current round); the challenge itself otherwise.
    static func id(challengeId: String, parentId: String, recurrence: String) -> String {
        if parentId.isEmpty && recurrence.isEmpty { return challengeId }
        let s = parentId.isEmpty ? challengeId : parentId
        return String(s.split(separator: "@", omittingEmptySubsequences: false)[0])
    }

    /// The invite link, or nil when the id or the sharer is not valid (never a broken link).
    static func url(id: String, sharer: String) -> String? {
        let ref = sharer.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard isChallengeId(id), isHiveName(ref) else { return nil }
        let enc = encodeURIComponent(id)
        return base + enc + "?referrer=" + ref + "&utm_source=ios&utm_medium=social&utm_campaign=arena_invite&utm_content=" + enc
    }

    /// A slug, optionally a round: "hold-strong@2026-01-04".
    static func isChallengeId(_ id: String) -> Bool {
        return fullMatch(id, "^[A-Za-z0-9][A-Za-z0-9._-]{0,95}(@[0-9]{4}-[0-9]{2}-[0-9]{2})?$")
    }

    /// Hive's rules: 3-16 chars; each dot-separated part at least 3, starting with a letter,
    /// ending with a letter or digit, no "--".
    static func isHiveName(_ name: String) -> Bool {
        guard (3...16).contains(name.count) else { return false }
        return name.split(separator: ".", omittingEmptySubsequences: false).allSatisfy {
            fullMatch(String($0), "^[a-z][a-z0-9-]+[a-z0-9]$") && !$0.contains("--")
        }
    }

    // The whole string, so ICU's "$ before a final newline" can't let one through.
    private static func fullMatch(_ s: String, _ pattern: String) -> Bool {
        let ns = s as NSString
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return false }
        return m.range.location == 0 && m.range.length == ns.length
    }

    /// JavaScript's encodeURIComponent: everything but A-Z a-z 0-9 - _ . ! ~ * ' ( ) is escaped.
    static func encodeURIComponent(_ s: String) -> String {
        let keep = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        return s.addingPercentEncoding(withAllowedCharacters: keep) ?? s
    }
}

/// Free signup links (Android's Refer-a-friend dialog, made reachable again in Android #194).
/// After 5 rewarded reports a user can claim 5 free signup links to share. All three calls
/// need the session (x-acti-token):
///  - GET claimableFreeAccounts/:user  → {"status": true} when a claim is open
///  - POST claimFreeSignupAccounts/:user (body {}) → {"status": "success"}
///  - GET myFreeSignupLinks/?user=      → {"result": [{"code": "…"}, …]}
enum SignupLinks {
    /// https://actifit.io/signup?promo=CODE&referrer=USER, or nil (never a broken link).
    static func url(code: String, referrer: String) -> String? {
        let ref = referrer.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty, ArenaInvite.isHiveName(ref) else { return nil }
        return "https://actifit.io/signup?promo=" + ArenaInvite.encodeURIComponent(c) + "&referrer=" + ref
    }

    static func codes(_ json: Any?) -> [String] {
        guard let result = (json as? [String: Any])?["result"] as? [[String: Any]] else { return [] }
        return result.compactMap { ($0["code"] as? String).flatMap { $0.isEmpty ? nil : $0 } }
    }

    static func canClaim(_ json: Any?) -> Bool {
        return ((json as? [String: Any])?["status"] as? Bool) == true
    }

    static func claimed(_ json: Any?) -> Bool {
        return ((json as? [String: Any])?["status"] as? String)?.lowercased() == "success"
    }

    /// Why a claim was refused: the reason code in words when the bot sent one this build knows,
    /// else the server's own text, else nil.
    static func refusal(_ json: Any?) -> String? {
        guard let d = json as? [String: Any] else { return nil }
        if let code = d["reason"] as? String, let why = SignupLinksText.reason(code) { return why }
        for k in ["error", "message"] {
            if let s = (d[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { return s }
        }
        return nil
    }
}

enum SignupLinksText {
    static var title: String { return Copy.text("signup_links_title", "Free Signup Links!") }
    static var button: String { return Copy.text("signup_links_button", "Free signup links") }
    /// The bot's rule (earned_signups.js): more than 5 rewarded reports in the last 60 days, a Hive
    /// account at least 90 days old that wasn't itself created with a signup code.
    static var desc: String {
        return Copy.text("signup_links_rules", "Post 6 rewarded Actifit activity reports within 60 days to claim 5 free signup links for your friends. Your Hive account must be at least 90 days old and not created with a signup code. Once your links are used, post 6 more rewarded reports to claim again.")
    }
    static var available: String { return Copy.text("signup_links_available", "Available Free Signup Links") }
    static var claim: String { return Copy.text("signup_links_claim", "Claim Free Signups") }
    static var none: String { return Copy.text("signup_links_none", "You have no free signup links right now.") }
    static var copied: String { return Copy.text("signup_links_copied", "Copied Successfully!") }
    static var claimFailed: String { return Copy.text("signup_links_claim_failed", "Couldn't claim your links right now. Try again later.") }
    static var copyLink: String { return Copy.text("signup_links_copy", "Copy link") }
    static var shareLink: String { return Copy.text("signup_links_share", "Share link") }
    static var done: String { return Copy.text("friends_action_done", "Done") }

    /// A refused claim's reason code (bot earned_signups eligibility) in words, or nil.
    static func reason(_ code: String) -> String? {
        switch code {
        case "not_enough_reports":
            return Copy.text("signup_links_reason_reports", "You need 6 rewarded activity reports in the last 60 days to claim.")
        case "account_too_new":
            return Copy.text("signup_links_reason_too_new", "Your Hive account must be at least 90 days old to claim signup links.")
        case "promo_account":
            return Copy.text("signup_links_reason_promo", "Accounts created with a signup code can't claim signup links.")
        case "cooldown":
            return Copy.text("signup_links_reason_cooldown", "You claimed signup links recently. You can claim again later.")
        case "unused_codes":
            return Copy.text("signup_links_reason_unused", "Use your current signup links before claiming new ones.")
        case "signups_closed", "disabled":
            return Copy.text("signup_links_reason_closed", "Free signups are closed right now. Try again later.")
        case "account_unverified":   // the Hive account lookup failed: usually passes on a retry
            return claimFailed
        case "banned", "blocked":
            return Copy.text("signup_links_reason_account", "This account can't claim signup links.")
        default: return nil
        }
    }
    static func shareText(_ url: String) -> String {
        return Copy.text("signup_links_share_desc", "Actifit rewards you for tracking your daily activity, earning multiple crypto assets.")
            + " " + Copy.text("signup_links_share_join", "Join today & start earning NOW! _URL_").replacingOccurrences(of: "_URL_", with: url)
    }
}
