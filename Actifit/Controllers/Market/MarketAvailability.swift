//
//  MarketAvailability.swift
//  Actifit
//
//  The Market's "Available to me" filter: a gadget shows when the user owns a copy they can
//  switch on or off, or can buy it now. "Can buy" is the website's rule (actifit-landingpage
//  utils/marketCatalog.js: isProductBuyable, getProductMarketState, eventSaleState) plus the
//  bot's per-person limit, as Android's filter (actifit/actifit #209). Foundation only, read
//  straight from the API's dictionaries, so ActifitTests can pin it on real product data.
//

import Foundation

enum MarketAvailability {

    /// UserDefaults key for the toggle (off by default).
    static let defaultsKey = "market_available"

    /// What the decision needs about the user. nil lists: they didn't load in this round, so the
    /// per-person count can't be trusted (the gadget is then never hidden for it; the server decides).
    struct Context {
        var userRank: Double
        var afitBalance: Double
        var nonConsumed: [[String: Any]]?
        var consumed: [[String: Any]]?
        var now: Date
        /// The copies the Market's cards show as owned: the last owned list that loaded, kept when a
        /// reload fails, so an owned copy never hides because a reload failed. nonConsumed by default.
        var owned: [[String: Any]]

        init(userRank: Double, afitBalance: Double, nonConsumed: [[String: Any]]?, consumed: [[String: Any]]?,
             now: Date, owned: [[String: Any]]? = nil) {
            self.userRank = userRank
            self.afitBalance = afitBalance
            self.nonConsumed = nonConsumed
            self.consumed = consumed
            self.now = now
            self.owned = owned ?? nonConsumed ?? []
        }
    }

    // MARK: Requirement names

    /// A requirement or gadget name compared the way the bot and the website do, and then some:
    /// case and spaces ignored ("User Rank", "user rank", "UserRank" are the same).
    static func key(_ name: String) -> String {
        return name.lowercased().filter { !$0.isWhitespace }
    }

    static func isRankRequirement(_ item: String) -> Bool { return key(item) == "userrank" }

    /// Finishing an Arena challenge (the Hold Strong Belt): only /productBuyCheck can tell.
    static func isArenaRequirement(_ item: String) -> Bool { return key(item) == "arenachallenge" }

    /// An AFIT-holding requirement: the server's form {item: "AFIT", count}, or an old AFIT key.
    static func isAfitRequirement(_ requirement: [String: Any]) -> Bool {
        if requirement["AFIT"] != nil { return true }
        return key(requirement["item"] as? String ?? "") == "afit"
    }

    /// A product's requirements that name an item ("" or [{}] means none).
    static func requirements(_ product: [String: Any]) -> [[String: Any]] {
        let list = product["requirements"] as? [[String: Any]] ?? []
        return list.filter { !((($0["item"] as? String) ?? "").trimmingCharacters(in: .whitespaces).isEmpty) }
    }

    /// A requirement's number (level or count), sent as a number or as text; nil if unreadable.
    static func number(_ value: Any?) -> Double? {
        guard let v = value, !(v is NSNull) else { return nil }
        if let n = v as? NSNumber { return n.doubleValue }
        return Double("\(v)".trimmingCharacters(in: .whitespaces))
    }

    /// Whether one requirement is met, as the website's isProductBuyable checks it. nil: only the
    /// server knows (Arena Challenge). An unreadable level or count is not met.
    static func requirementMet(item: String, level: Any?, count: Any?, isAfit: Bool, context: Context) -> Bool? {
        if isArenaRequirement(item) { return nil }
        if isRankRequirement(item) {
            guard let needed = number(level) else { return false }
            return context.userRank >= needed
        }
        if isAfit {
            guard let needed = number(count) else { return false }
            return context.afitBalance >= needed
        }
        guard let needed = number(count), let wanted = number(level) else { return false }
        let name = key(item)
        let used = (context.consumed ?? []).filter {
            key($0["gadget_name"] as? String ?? "") == name && number($0["gadget_level"]) == wanted
        }.count
        return Double(used) >= needed
    }

    static func requirementMet(_ requirement: [String: Any], context: Context) -> Bool? {
        return requirementMet(item: requirement["item"] as? String ?? "", level: requirement["level"],
                              count: requirement["count"], isAfit: isAfitRequirement(requirement), context: context)
    }

    /// Every requirement the app can check itself is met (the Arena one is left to the server).
    static func localRequirementsMet(_ product: [String: Any], context: Context) -> Bool {
        return requirements(product).allSatisfy { requirementMet($0, context: context) != false }
    }

    /// It has a requirement only /productBuyCheck can answer.
    static func needsServerCheck(_ product: [String: Any]) -> Bool {
        return requirements(product).contains { isArenaRequirement($0["item"] as? String ?? "") }
    }

    // MARK: Sale, stock, ownership

    /// On sale at `now`, by the server's rule (the website's eventSaleState): a reward-only gadget
    /// never is; an unreadable sale_start isn't; otherwise GadgetDisplay.onSale (start inclusive,
    /// end exclusive, a seasonal gadget needs an end).
    static func onSale(_ product: [String: Any], now: Date) -> Bool {
        if GadgetDisplay.flag(product["reward_only"]) { return false }
        let startText = product["sale_start"] as? String
        let start = GadgetDisplay.date(startText)
        if let s = startText, !s.isEmpty, start == nil { return false }
        return GadgetDisplay.onSale(specialEvent: (product["specialevent"] as? Bool) ?? false, start: start,
                                    end: GadgetDisplay.date(product["sale_end"] as? String), now: now)
    }

    /// No stock left. A missing count is not "sold out" (as the website and Android).
    static func soldOut(_ product: [String: Any]) -> Bool {
        guard let type = product["type"] as? String, type == "ingame" || type == "real",
              let count = number(product["count"]) else { return false }
        return count <= 0
    }

    /// The user holds a copy that isn't used up: the Market offers Activate or Deactivate for it.
    /// Read from the cards' list (Context.owned), never from a list that failed to reload.
    static func ownsSwitchableCopy(_ product: [String: Any], context: Context) -> Bool {
        guard let id = product["_id"] as? String else { return false }
        return context.owned.contains { ($0["gadget"] as? String) == id }
    }

    /// Copies counted against max_per_user, as the bot's purchase check counts them: every copy in
    /// any status but a received gift (so granted rewards count). Each row once by its _id (a copy
    /// used up between the two calls is in both lists). nil when a list didn't load.
    static func limitCopies(_ product: [String: Any], context: Context) -> Int? {
        guard let id = product["_id"] as? String,
              let live = context.nonConsumed, let used = context.consumed else { return nil }
        var seen = Set<String>()
        return (live + used).filter { row in
            guard (row["gadget"] as? String) == id, (row["source"] as? String) != "gift" else { return false }
            guard let rowId = row["_id"] else { return true }
            return seen.insert("\(rowId)").inserted
        }.count
    }

    static func atLimit(_ product: [String: Any], context: Context) -> Bool {
        let limit = GadgetDisplay.maxPerUser(product["max_per_user"])
        guard limit > 0, let copies = limitCopies(product, context: context) else { return false }
        return copies >= limit
    }

    // MARK: The decision

    /// Buyable as far as the app can tell: on sale, in stock, not reward-only, under the per-person
    /// limit, and every requirement it can check met. An AFIT balance below the price doesn't
    /// count (HIVE pays too); an AFIT requirement does.
    static func buyableHere(_ product: [String: Any], context: Context) -> Bool {
        return onSale(product, now: context.now) && !soldOut(product)
            && !atLimit(product, context: context) && localRequirementsMet(product, context: context)
    }

    /// Ask /productBuyCheck for this gadget: only for one with an Arena requirement that would
    /// otherwise show as buyable (the route allows 60 calls a minute per IP).
    static func shouldAskServer(_ product: [String: Any], context: Context) -> Bool {
        return needsServerCheck(product) && !ownsSwitchableCopy(product, context: context)
            && buyableHere(product, context: context)
    }

    /// The filter. serverSaysBuyable: /productBuyCheck's answer for a gadget that needs one; nil
    /// (not asked yet, or no answer) keeps it listed, since the buy is checked again anyway.
    static func isAvailable(_ product: [String: Any], context: Context, serverSaysBuyable: Bool?) -> Bool {
        if ownsSwitchableCopy(product, context: context) { return true }
        guard buyableHere(product, context: context) else { return false }
        return !needsServerCheck(product) || serverSaysBuyable != false
    }

    /// A /productBuyCheck reply: ok → true; "requirements_unavailable" (the server couldn't check)
    /// or no verdict → nil; any other refusal → false.
    static func buyCheckAnswer(_ reply: [String: Any]?) -> Bool? {
        guard let reply = reply, let ok = reply["ok"] as? Bool else { return nil }
        if ok { return true }
        return (reply["reason"] as? String) == "requirements_unavailable" ? nil : false
    }
}

/// /productBuyCheck answers kept for five minutes: the route allows 60 calls a minute per IP across
/// all gadgets. Keyed by user and gadget. No verdict (a rate-limit page,
/// "requirements_unavailable", no reply) is kept for a minute, so the gadget isn't asked again on
/// every sort tap or reload; it reads as no answer, which keeps the gadget listed.
final class MarketBuyCheckCache {
    static let shared = MarketBuyCheckCache()
    static let lifetime: TimeInterval = 5 * 60
    static let unknownLifetime: TimeInterval = 60
    /// After a 429 nothing is asked in the background for this long, whatever the gadget.
    static let rateLimitPause: TimeInterval = 60

    private var answers: [String: (buyable: Bool?, at: Date)] = [:]
    private var pausedUntil: Date?
    private let lock = NSLock()

    private func key(_ user: String, _ gadgetId: String) -> String { return user + "|" + gadgetId }

    /// The kept reply if it's still fresh (an expired one is dropped). Call with the lock held.
    private func fresh(_ k: String, now: Date) -> (buyable: Bool?, at: Date)? {
        guard let kept = answers[k] else { return nil }
        let life = kept.buyable == nil ? MarketBuyCheckCache.unknownLifetime : MarketBuyCheckCache.lifetime
        guard now.timeIntervalSince(kept.at) < life else {
            answers[k] = nil
            return nil
        }
        return kept
    }

    /// The server's verdict; nil when there is none (not asked, expired, or no verdict).
    func answer(user: String, gadgetId: String, now: Date = Date()) -> Bool? {
        lock.lock(); defer { lock.unlock() }
        return fresh(key(user, gadgetId), now: now)?.buyable ?? nil
    }

    /// Whether to ask the server: nothing fresh is kept, not even a recent "no verdict".
    func needsAsking(user: String, gadgetId: String, now: Date = Date()) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return fresh(key(user, gadgetId), now: now) == nil
    }

    /// No verdict never replaces a fresh verdict: a rate-limited buy tap would otherwise bring
    /// back, for a minute, a gadget the server had just said no to.
    func store(user: String, gadgetId: String, buyable: Bool?, now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        let k = key(user, gadgetId)
        if buyable == nil, fresh(k, now: now)?.buyable != nil { return }
        answers[k] = (buyable, now)
    }

    /// The bot answered 429: the limit is per IP across all gadgets, so the whole
    /// background asking stops for a minute, not just this gadget.
    func noteRateLimited(now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        pausedUntil = now.addingTimeInterval(MarketBuyCheckCache.rateLimitPause)
    }

    /// true when the response was a 429 (and the pause has started).
    func noteRateLimited(if response: URLResponse?) -> Bool {
        guard (response as? HTTPURLResponse)?.statusCode == 429 else { return false }
        noteRateLimited()
        return true
    }

    /// How long the pause after a 429 still lasts; nil when there is none.
    func pauseRemaining(now: Date = Date()) -> TimeInterval? {
        lock.lock(); defer { lock.unlock() }
        guard let until = pausedUntil, now < until else { return nil }
        return until.timeIntervalSince(now)
    }

    /// After a buy, activate or deactivate of this gadget: its answer may have changed.
    func forget(user: String, gadgetId: String) {
        lock.lock(); defer { lock.unlock() }
        answers[key(user, gadgetId)] = nil
    }
}
