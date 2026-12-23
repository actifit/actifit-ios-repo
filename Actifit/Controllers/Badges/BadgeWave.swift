//
//  BadgeWave.swift
//  Actifit
//
//  The evolving badges (wave 1: On Fire, Million Stepper, Explorer, ... plus the limited
//  Endorphin Rush) from actifit-bot's badges.js: the catalog and progress models, the display
//  rules and the copy. Foundation only, so BadgeWaveTests can cover it. Matches Android's
//  "Badge progress" screen (v0.17.1).
//
//  Server contract:
//  - GET /badgeCatalog: families with ordered tiers (level, badge id, target, tier, art path)
//    and limited badges with their windows.
//  - GET /badgeProgress/:user: per family value, claimedLevel and next {level, badge, target,
//    claimable} (null when every tier is claimed); per limited badge value, target, open,
//    claimed, claimable. Stats are cached for 10 minutes on the server.
//  - GET /claimBadge/?user=&badge= with x-acti-token. The server re-checks eligibility.
//  Badges are cosmetic: claiming one never pays AFIT.
//

import Foundation

enum BadgeTier: String {
    case bronze, silver, gold, platinum, diamond

    /// Frame colour as RGB, shared by the placeholder medal and the tier dots.
    var rgb: (r: Double, g: Double, b: Double) {
        switch self {
        case .bronze: return (0.80, 0.50, 0.20)
        case .silver: return (0.66, 0.69, 0.73)
        case .gold: return (0.96, 0.72, 0.10)
        case .platinum: return (0.30, 0.71, 0.85)
        case .diamond: return (0.55, 0.40, 0.90)
        }
    }
}

struct BadgeTierInfo {
    let level: Int
    let badge: String
    let target: Double
    let tier: BadgeTier
    let art: String

    init?(json: [String: Any]) {
        // A tier with no target, or one of 0 or less, would count as reached at once.
        guard let badge = json["badge"] as? String, !badge.isEmpty,
              let level = (json["level"] as? NSNumber)?.intValue,
              let target = (json["target"] as? NSNumber)?.doubleValue, target.isFinite, target > 0 else { return nil }
        self.level = level
        self.badge = badge
        self.target = target
        self.tier = BadgeTier(rawValue: (json["tier"] as? String ?? "").lowercased()) ?? .bronze
        self.art = json["art"] as? String ?? ""
    }
}

struct BadgeFamily {
    let id: String
    let name: String
    let desc: String
    let unit: String
    /// Sorted by level.
    let tiers: [BadgeTierInfo]

    init?(json: [String: Any]) {
        guard let id = json["id"] as? String, !id.isEmpty else { return nil }
        let raw = json["tiers"] as? [[String: Any]] ?? []
        let tiers = raw.compactMap(BadgeTierInfo.init).sorted { $0.level < $1.level }
        // Like Android, skip the family unless every tier is valid and the levels run 1, 2, 3...
        // with no repeat or gap, or the claimed level could not be trusted to mean a tier.
        // (Tiers may arrive in any order here; they are sorted first.)
        guard !tiers.isEmpty, tiers.count == raw.count,
              tiers.map({ $0.level }) == Array(1...tiers.count) else { return nil }
        self.id = id
        self.name = json["name"] as? String ?? id
        self.desc = json["desc"] as? String ?? ""
        self.unit = json["unit"] as? String ?? ""
        self.tiers = tiers
    }
}

struct LimitedBadge {
    let id: String
    let badge: String
    let name: String
    let desc: String
    let unit: String
    let target: Double
    /// Hidden before this moment.
    let from: Date?
    /// Reports count until this moment.
    let until: Date?
    /// The badge can be claimed until this moment.
    let claimUntil: Date?
    let art: String
    /// Comes with a Market gadget (granted: "purchase", e.g. the Yule Log): never claimed, so
    /// it has no progress bar or Claim button.
    let grantedOnPurchase: Bool

    init?(json: [String: Any]) {
        guard let id = json["id"] as? String, !id.isEmpty else { return nil }
        self.id = id
        self.grantedOnPurchase = (json["granted"] as? String) == "purchase"
        self.badge = json["badge"] as? String ?? id
        self.name = json["name"] as? String ?? id
        self.desc = json["desc"] as? String ?? ""
        self.unit = json["unit"] as? String ?? ""
        self.target = (json["target"] as? NSNumber)?.doubleValue ?? 0
        self.from = ArenaLogic.parseDate(json["from"] as? String)
        self.until = ArenaLogic.parseDate(json["until"] as? String)
        self.claimUntil = ArenaLogic.parseDate(json["claim_until"] as? String)
        self.art = json["art"] as? String ?? ""
    }
}

struct BadgeCatalog {
    let families: [BadgeFamily]
    let limited: [LimitedBadge]

    init?(json: [String: Any]) {
        guard let fams = json["families"] as? [[String: Any]] else { return nil }
        families = fams.compactMap(BadgeFamily.init)
        limited = (json["limited"] as? [[String: Any]] ?? []).compactMap(LimitedBadge.init)
    }

    /// A wave badge someone holds, as the profile shows it.
    struct Held: Equatable {
        let badge: String
        /// "Explorer II", or the limited edition's name.
        let name: String
        let desc: String
        let art: String
        let tier: BadgeTier
    }

    /// The wave badges among `ids` (from /userBadges), in catalog order: every held tier of each
    /// family, then the limited editions. Other ids (the older badges) are left out.
    func held(_ ids: Set<String>) -> [Held] {
        var out: [Held] = []
        for f in families {
            for t in f.tiers where ids.contains(t.badge) {
                out.append(Held(badge: t.badge, name: f.name + " " + BadgeLogic.roman(t.level),
                                desc: BadgeText.desc(f.id, f.desc), art: t.art, tier: t.tier))
            }
        }
        for l in limited where ids.contains(l.badge) {
            out.append(Held(badge: l.badge, name: l.name, desc: BadgeText.desc(l.id, l.desc), art: l.art, tier: .gold))
        }
        return out
    }
}

struct FamilyProgress {
    let id: String
    let value: Double
    let claimedLevel: Int
    /// The next tier to earn; nil once every tier is claimed.
    let nextLevel: Int?
    let nextClaimable: Bool

    init?(json: [String: Any]) {
        guard let id = json["id"] as? String, !id.isEmpty else { return nil }
        self.id = id
        self.value = (json["value"] as? NSNumber)?.doubleValue ?? 0
        self.claimedLevel = (json["claimedLevel"] as? NSNumber)?.intValue ?? 0
        let next = json["next"] as? [String: Any]
        self.nextLevel = (next?["level"] as? NSNumber)?.intValue
        self.nextClaimable = next?["claimable"] as? Bool ?? false
    }
}

struct LimitedProgress {
    let id: String
    let value: Double
    let target: Double
    let open: Bool
    let claimed: Bool
    let claimable: Bool

    init?(json: [String: Any]) {
        guard let id = json["id"] as? String, !id.isEmpty else { return nil }
        self.id = id
        self.value = (json["value"] as? NSNumber)?.doubleValue ?? 0
        self.target = (json["target"] as? NSNumber)?.doubleValue ?? 0
        self.open = json["open"] as? Bool ?? false
        self.claimed = json["claimed"] as? Bool ?? false
        self.claimable = json["claimable"] as? Bool ?? false
    }
}

struct BadgeProgress {
    let families: [String: FamilyProgress]
    let limited: [String: LimitedProgress]

    /// nil for {status:"error"} or anything that isn't a progress reply.
    init?(json: [String: Any]) {
        guard json["status"] as? String == "success" else { return nil }
        var f: [String: FamilyProgress] = [:]
        for p in (json["families"] as? [[String: Any]] ?? []).compactMap(FamilyProgress.init) { f[p.id] = p }
        var l: [String: LimitedProgress] = [:]
        for p in (json["limited"] as? [[String: Any]] ?? []).compactMap(LimitedProgress.init) { l[p.id] = p }
        families = f
        limited = l
    }
}

enum BadgeLogic {

    static let siteBase = "https://actifit.io"

    /// The catalog's art paths are site-relative ("/img/badges/x.png").
    static func artURL(_ path: String) -> URL? {
        guard !path.isEmpty else { return nil }
        if path.hasPrefix("http") { return URL(string: path) }
        return URL(string: siteBase + (path.hasPrefix("/") ? "" : "/") + path)
    }

    /// How one family card reads.
    struct FamilyCard: Equatable {
        /// The tier the art and the bar are about: the next one, or the top one when maxed.
        let shownLevel: Int
        let target: Double
        let maxed: Bool
        let claimable: Bool
        /// Coloured art: the shown tier is claimable now, or every tier is claimed.
        let artLit: Bool
        /// 0...1
        let fraction: Double
        let claimedLevel: Int
    }

    static func card(_ family: BadgeFamily, _ progress: FamilyProgress?) -> FamilyCard {
        let claimed = min(max(progress?.claimedLevel ?? 0, 0), family.tiers.last?.level ?? 0)
        let value = progress?.value ?? 0
        // The server's next tier wins; without it, the first tier above what is claimed.
        let next = progress?.nextLevel.flatMap { lvl in family.tiers.first { $0.level == lvl } }
            ?? (progress == nil ? family.tiers.first : family.tiers.first { $0.level > claimed })
        guard let shown = next else {
            let top = family.tiers.last!
            return FamilyCard(shownLevel: top.level, target: top.target, maxed: true, claimable: false,
                              artLit: true, fraction: 1, claimedLevel: claimed)
        }
        let claimable = progress?.nextClaimable ?? false
        return FamilyCard(shownLevel: shown.level, target: shown.target, maxed: false, claimable: claimable,
                          artLit: claimable, fraction: fraction(value, shown.target), claimedLevel: claimed)
    }

    /// The tiers reached but not claimed yet, lowest first. /badgeClaimable counts each of them,
    /// while the card offers one claim at a time (the next tier), so a family with 20 of 10
    /// reached and nothing claimed holds two of the dashboard's count.
    static func readyLevels(_ family: BadgeFamily, _ progress: FamilyProgress?) -> [Int] {
        guard let p = progress, p.nextClaimable else { return [] }
        // As the bot counts them (badge_claims.js familyClaimable): up from the claimed tier,
        // stopping at the first one not reached.
        var reached: [Int] = []
        for t in family.tiers where t.level > p.claimedLevel {
            guard t.target <= p.value else { break }
            reached.append(t.level)
        }
        // The server said the next tier is claimable: it counts even if the catalog disagrees.
        return reached.isEmpty ? (p.nextLevel.map { [$0] } ?? []) : reached
    }

    static func fraction(_ value: Double, _ target: Double) -> Double {
        guard target > 0 else { return value > 0 ? 1 : 0 }
        return min(max(value / target, 0), 1)
    }

    enum LimitedPhase: Equatable {
        /// Not started yet: not shown.
        case upcoming
        /// Reports still count (until `until`).
        case earning
        /// Reports no longer count; a reached target can still be claimed (until `claimUntil`).
        case claimWindow
        case closed
    }

    static func phase(_ badge: LimitedBadge, now: Date) -> LimitedPhase {
        if let from = badge.from, now < from { return .upcoming }
        if let until = badge.until, now <= until { return .earning }
        if let end = badge.claimUntil, now <= end { return .claimWindow }
        return badge.until == nil && badge.claimUntil == nil ? .earning : .closed
    }

    /// As on Android, the limited card shows from `from` until `claim_until`.
    static func showsLimited(_ badge: LimitedBadge, now: Date) -> Bool {
        let phase = self.phase(badge, now: now)
        return phase == .earning || phase == .claimWindow
    }

    /// The Hive record of a claim, as Android and the website write it (custom_json "actifit").
    static func claimedJson(_ badge: String) -> String {
        return "{\"claimed_badge\":" + HiveJSON.string(badge) + "}"
    }

    /// GET /badgeClaimable/:user ({status:"success", count, badges}), the one count every
    /// platform shows. nil for any other reply: the caller shows no nudge rather than a wrong one.
    static func claimableCount(_ json: [String: Any]?) -> Int? {
        guard json?["status"] as? String == "success", let n = (json?["count"] as? NSNumber)?.intValue else { return nil }
        return max(0, n)
    }

    /// The user in an actifit.io/<user>?tab=badges link (a badge_claim notification), else nil.
    static func badgesUser(fromURL url: String?) -> String? {
        guard let s = url?.trimmingCharacters(in: .whitespacesAndNewlines),
              let c = URLComponents(string: s), ["http", "https"].contains(c.scheme?.lowercased() ?? ""),
              ["actifit.io", "www.actifit.io"].contains(c.host?.lowercased() ?? ""),
              c.queryItems?.contains(where: { $0.name == "tab" && $0.value == "badges" }) == true else { return nil }
        let parts = c.path.split(separator: "/")
        guard parts.count == 1 else { return nil }
        let user = String(parts[0]).trimmingCharacters(in: CharacterSet(charactersIn: "@")).lowercased()
        return user.isEmpty ? nil : user
    }

    /// The Profile entry's fallback count from /badgeProgress, used only while /badgeClaimable
    /// is unreachable (before bot 0.3.20). Drop once that is live everywhere.
    static func claimableCount(_ progress: BadgeProgress) -> Int {
        return progress.families.values.filter { $0.nextClaimable }.count
            + progress.limited.values.filter { $0.claimable && !$0.claimed }.count
    }

    enum ClaimReply: Equatable {
        case success
        /// The server refused; reason is one of requirements, previous_level, closed,
        /// already_claimed, or nil for a generic failure.
        case refused(String?)
        /// The session token was missing or refused: log in again, then retry once.
        case auth
        /// No reply or not JSON: the claim may or may not have been stored.
        case unknown
    }

    static func classifyClaim(_ json: [String: Any]?) -> ClaimReply {
        guard let json = json else { return .unknown }
        if json["status"] as? String == "success" { return .success }   // incl. already:true
        if json["status"] as? String == "error" {
            let reason = json["reason"] as? String
            return reason == "already_claimed" ? .success : .refused(reason)
        }
        if SessionReply.isExpired(json) { return .auth }
        // Any other refusal ("User mismatch", "Invalid token payload"): logging in again won't help.
        if json["success"] as? Bool == false || json["error"] != nil { return .refused(nil) }
        return .unknown
    }

    /// Whether this claim stored the badge, so it gets its on-chain record. An `already` reply
    /// was recorded the first time.
    static func storedByThisClaim(_ json: [String: Any]?) -> Bool {
        return json?["status"] as? String == "success" && json?["already"] as? Bool != true
    }

    /// The message for a refusal.
    static func refusalText(_ reason: String?) -> String {
        switch reason {
        case "requirements"?: return BadgeText.errRequirements
        case "previous_level"?: return BadgeText.errPreviousLevel
        case "closed"?: return BadgeText.errClosed
        default: return BadgeText.errGeneric
        }
    }

    /// Tier levels as Android writes them ("Explorer II").
    static func roman(_ n: Int) -> String {
        let table: [(Int, String)] = [(10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")]
        var n = n, s = ""
        for (v, r) in table { while n >= v { s += r; n -= v } }
        return s.isEmpty ? String(n) : s
    }

    /// The badge ids in a /userBadges reply ([{badge, ...}]).
    static func heldIds(_ json: Any?) -> Set<String> {
        return Set((json as? [[String: Any]] ?? []).compactMap { $0["badge"] as? String })
    }

    /// Whole numbers with the language's grouping ("1,000,000").
    static func number(_ v: Double, locale: Locale = Copy.locale) -> String {
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: v.rounded(.down))) ?? String(Int(v))
    }
}

/// The backend's replies for a missing, expired or purged session (checkHdrs): {success:false,
/// message:"Token is not valid" | "Auth token is not provided"}, or {error:"Authentication
/// failed. Key not found"} after a login elsewhere or a key-rotation purge. Logging in again
/// fixes these and nothing else. Shared by TokenManager.noteReply and the badge claim.
enum SessionReply {
    static func isExpired(_ doc: [String: Any]) -> Bool {
        let message = (doc["message"] as? String ?? "").lowercased()
        let error = (doc["error"] as? String ?? "").lowercased()
        return (doc["success"] as? Bool == false
                && (message.contains("token is not valid") || message.contains("auth token is not provided")))
            || error.contains("authentication failed. key not found")
    }
}

/// Copy under Android's badges_* keys (Localizable.strings), English fallback here. Family
/// names, descriptions and units come from the catalog in English, as on Android.
enum BadgeText {
    static var back: String { return Copy.text("a11y_back", "Back") }
    static var title: String { return Copy.text("badges_progress_title", "Badge progress") }
    static var entry: String { return Copy.text("badges_progress_entry", "Badge progress") }
    static var claim: String { return Copy.text("badges_claim", "Claim") }
    static var claimed: String { return Copy.text("badges_claimed", "Claimed") }
    static var allTiers: String { return Copy.text("badges_all_tiers", "All tiers earned") }
    static var errRequirements: String { return Copy.text("badges_err_requirements", "Not there yet: keep going!") }
    static var errPreviousLevel: String { return Copy.text("badges_err_previous_level", "Claim the earlier tier first.") }
    static var errClosed: String { return Copy.text("badges_err_closed", "This limited badge has closed.") }
    static var errGeneric: String { return Copy.text("badges_err_generic", "Couldn't claim the badge. Please try again.") }
    static var loadError: String { return Copy.text("badges_load_error", "Couldn't load badges. Tap to try again.") }
    static var readyToClaim: String { return Copy.text("badge_state_claimable", "ready to claim") }

    static func claimOk(_ name: String) -> String {
        return Copy.format("badges_claim_ok", "Badge claimed: %1$@", name)
    }

    /// The catalog's unit and description, translated when the app knows the badge id.
    static func unit(_ id: String, _ catalog: String) -> String { return Copy.text("badges_unit_" + id, catalog) }
    static func desc(_ id: String, _ catalog: String) -> String { return Copy.text("badges_desc_" + id, catalog) }
    static var loginAgain: String { return Copy.text("badges_login_again", "Your session has expired. Please log in again.") }
    static var fromMarket: String { return Copy.text("badges_from_market", "Comes with a holiday gadget in the Market.") }
    static var limitedTag: String { return Copy.text("badges_limited", "Limited edition") }
    static var cosmetic: String { return Copy.text("badges_cosmetic_note", "Badges are for bragging rights: they never pay AFIT.") }

    /// "5 / 5 types": capped at the target, as on Android.
    static func value(_ value: Double, _ target: Double, _ unit: String) -> String {
        return Copy.format("badges_progress_value", "%1$@ / %2$@ %3$@",
                           BadgeLogic.number(min(value, target)), BadgeLogic.number(target), unit)
    }

    static func endsOn(_ date: Date) -> String {
        return Copy.format("badges_limited_ends", "Ends %1$@", shortDate(date))
    }

    static func claimBy(_ date: Date) -> String {
        return Copy.format("badges_limited_claim_by", "Claim by %1$@", shortDate(date))
    }

    /// The profile section of held badges: "Badges (3)".
    static func header(_ n: Int) -> String {
        return Copy.plural("badges_header", n, one: "Badge (%1$ld)", other: "Badges (%1$ld)", n)
    }

    /// The dashboard's "Badges to claim" card.
    static var cardTitle: String { return Copy.text("badges_card_title", "Badges to claim") }
    static var cardClaimNow: String { return Copy.text("badges_card_claim_now", "Claim now") }
    static func cardBody(_ n: Int) -> String {
        return Copy.plural("badges_card_body", n, one: "You have a badge ready to claim.",
                           other: "You have %1$ld badges ready to claim.", n)
    }

    /// Under a family card with more than one tier reached.
    static func levelsReady(_ n: Int) -> String {
        return Copy.plural("badges_levels_ready", n, one: "%1$ld level ready: claim one at a time.",
                           other: "%1$ld levels ready: claim them one at a time.", n)
    }

    static func toClaim(_ n: Int) -> String {
        return Copy.plural("badges_to_claim", n, one: "%1$ld to claim", other: "%1$ld to claim", n)
    }

    /// "Dec 31", in UTC: the windows end at 23:59:59Z, which is a day later east of UTC.
    static func shortDate(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Copy.locale
        f.timeZone = TimeZone(identifier: "UTC")
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return f.string(from: d)
    }
}
