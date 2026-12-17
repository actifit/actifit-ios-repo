//
//  GadgetRules.swift
//  Actifit
//
//  The gadget operations, built exactly as the web builds them (components/Product.vue), and the
//  rules for reading the backend's confirm replies. Ported from Android's GadgetOps and
//  GadgetReply. Foundation only, so ActifitTests can pin them: the backend matches the signed
//  operation against the chain, so changing a string here changes what gets verified.
//

import Foundation

enum GadgetOps {

    static func buy(user: String, gadgetId: String) -> HiveOp {
        return .postingJson(account: user, id: "actifit",
                            json: "{\"transaction\": \"buy-gadget\", \"gadget\": \"\(gadgetId)\"}")
    }

    /// benefic: the friend receiving the boost, or empty.
    static func activate(user: String, gadgetId: String, benefic: String) -> HiveOp {
        let json = benefic.isEmpty
            ? "{\"transaction\": \"activate-gadget\" , \"gadget\": \"\(gadgetId)\"}"
            : "{\"transaction\": \"activate-gadget\" , \"gadget\": \"\(gadgetId)\", \"benefic\": \"\(benefic)\"}"
        return .postingJson(account: user, id: "actifit", json: json)
    }

    static func deactivate(user: String, gadgetId: String) -> HiveOp {
        return .postingJson(account: user, id: "actifit",
                            json: "{\"transaction\": \"deactivate-gadget\" , \"gadget\": \"\(gadgetId)\"}")
    }

    /// The AI workout fee; the backend charges the AFIT when it finds this on chain.
    static func generateWorkout(user: String) -> HiveOp {
        return .postingJson(account: user, id: "actifit", json: "{\"transaction\": \"generate-workout-wizard\"}")
    }

    /// amount: e.g. "12.346 HIVE" (see HiveAmount.format).
    static func buyWithHive(user: String, market: String, gadgetId: String, amount: String) -> HiveOp {
        return .transfer(from: user, to: market, amount: amount, memo: "buy-gadget:" + gadgetId)
    }
}

/// Reads the backend's reply to a gadget confirm call (buy / activate / deactivate).
enum GadgetReply {

    enum Kind: Equatable {
        case ok
        /// A key-rotation / try-again gate: show the server's own message.
        case gate
        case insufficientAfit
        /// Another AFIT action for this account is in flight; nothing was charged.
        case busy
        /// The product can't be bought (gone, not a gadget, bad price); nothing was charged.
        case unavailable
        /// Session missing or expired (the backend answers 200 with success:false).
        case session
        case failed
    }

    private static let gateCodes = ["KEY_ROTATION_REQUIRED", "KEY_ROTATION_HOLD", "KEY_ROTATION_RECOMMENDED", "TRY_AGAIN"]

    static func classify(_ reply: [String: Any]) -> Kind {
        // A refusal with a reason code (sale window, stock, a rule, an invalid friend): nothing
        // was charged. Its error text is shown as is (serverText).
        if let reason = reply["reason"] as? String, !reason.isEmpty, (reply["status"] as? String)?.lowercased() != "success" {
            return .unavailable
        }
        let err = reply["error"]
        let hasError = err != nil && !(err is NSNull) && !((err as? Bool) == false)
        return classify(hasError: hasError, error: err as? String ?? "", status: reply["status"] as? String ?? "",
                        success: reply["success"] as? Bool, code: reply["code"] as? String ?? "")
    }

    static func classify(hasError: Bool, error: String, status: String, success: Bool?, code: String) -> Kind {
        if gateCodes.contains(code) { return .gate }
        // Allowlist: every gadget route answers {status:'Success'} or {status:'success'} when it
        // worked. Anything else, including an empty object, is not a success.
        if !hasError && (status.lowercased() == "success" || (status.isEmpty && success == true)) { return .ok }
        let e = error.lowercased()
        if e.contains("not have enough afit funds") { return .insufficientAfit }
        if e.contains("afit transaction for this account is being processed") { return .busy }
        if ["product not found", "product is not an in-game gadget", "product cannot be bought",
            "product price is not valid"].contains(where: { e.hasPrefix($0) }) { return .unavailable }
        if success == false && !hasError && status != "error" { return .session }
        return .failed
    }

    /// Why the server won't sell or activate a gadget (/productBuyCheck and buy/activate replies),
    /// or nil for a reason this build doesn't know.
    static func refusal(_ reason: String) -> String? {
        switch reason {
        case "inactive": return Copy.text("gadget_refused_inactive", "This gadget isn't on sale.")
        case "not_started": return Copy.text("gadget_refused_not_started", "This gadget isn't on sale yet.")
        case "ended", "no_sale_window": return Copy.text("gadget_refused_ended", "This gadget's sale has ended.")
        case "sold_out": return Copy.text("gadget_refused_sold_out", "This gadget is sold out.")
        case "max_per_user": return Copy.text("gadget_refused_max_per_user", "You already have as many of this gadget as one person can.")
        case "requirements": return Copy.text("gadget_refused_requirements", "You don't meet this gadget's requirements yet.")
        case "requirements_unavailable":
            return Copy.text("gadget_refused_requirements_unavailable", "This gadget's requirements can't be checked right now. Try again later.")
        case "max_active": return Copy.text("gadget_refused_max_active", "You already have the most active gadgets allowed. Deactivate one first.")
        default: return nil
        }
    }

    /// The server's own words for a refusal: every client shows the reply's error as is.
    static func serverText(_ reply: [String: Any]) -> String? {
        guard let e = (reply["error"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !e.isEmpty else { return nil }
        return e
    }

    /// A HIVE buy refused after its payment was verified: the server refunds it.
    static func refundPending(_ reply: [String: Any]) -> Bool {
        return (reply["refund_pending"] as? Bool) == true
    }

    /// Gifting to yourself, ignoring case, "@" and spaces. The server refuses it without a
    /// reason code, so the app stops it before anything is signed.
    static func isSelfGift(user: String, friend: String) -> Bool {
        func norm(_ s: String) -> String {
            return s.lowercased().filter { $0 != "@" && !$0.isWhitespace }
        }
        let f = norm(friend)
        return !f.isEmpty && f == norm(user)
    }

    /// The server has already used this transaction id and won't process it again.
    static func alreadyProcessed(_ error: String) -> Bool {
        let e = error.lowercased()
        return e.contains("trx already exists") || e.contains("transaction already verified")
    }
}

/// How a gadget reads in the Market, and the holiday 2026 gadgets the app draws (Mobile 1 #78).
enum GadgetDisplay {

    /// One boost line, e.g. "+ 10 % AFIT rewards per report to you". A boost type this app
    /// doesn't know (a new seasonal one) shows without its type, never as raw text.
    static func boost(amount: String, type: String, unit: String, toFriend: Bool) -> String {
        let recipient = toFriend ? "to a friend" : "to you"
        let value = amount.trimmingCharacters(in: .whitespaces)
        let what = unit.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty, value != "<null>" else {
            return (what.isEmpty ? "Bonus" : what + " bonus") + " rewards per report " + recipient
        }
        let figure: String
        switch type {
        case "percent_reward", "percent": figure = value + " %"
        default: figure = value
        }
        return ["+", figure, what, "rewards per report", recipient].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Requirements the app can't evaluate itself (only the server knows), e.g. the Hold Strong
    /// Belt's {item: "Arena Challenge", count: 1}. They don't grey out the buy buttons:
    /// productBuyCheck refuses before payment if one isn't met.
    static func checkedByServer(item: String) -> Bool {
        return item == "Arena Challenge"
    }

    /// One requirement line, never a raw item name for the server-checked kinds.
    static func requirement(item: String, level: String, count: String, isAfit: Bool) -> String {
        if item == "User Rank" { return "User Rank > \(level)" }
        if isAfit { return "AFIT balance >= \(count) AFIT" }
        if item == "Arena Challenge" {
            let n = max(Int(count) ?? 1, 1)
            return n == 1 ? Copy.text("gadget_req_arena_one", "Finish 1 Arena challenge")
                          : Copy.format("gadget_req_arena_many", "Finish %1$ld Arena challenges", n)
        }
        return "At least \(count) \(item) - L\(level) Consumed"
    }

    /// A product's image field: a bare file name under actifit.io/img/gadgets/, or (the
    /// holiday 2026 icons) a full https URL, used as is.
    static func imageURL(_ field: String?) -> URL? {
        let s = (field ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        let lower = s.lowercased()
        if lower.hasPrefix("https://") || lower.hasPrefix("http://") { return URL(string: s) }
        return URL(string: "https://actifit.io/img/gadgets/" + s)
    }

    /// Activating needs a friend's name only for a copy the user bought (Mohammad, 2026-12-18):
    /// a received gift copy (source "gift") activates alone and can never be given on.
    static func needsFriend(friendRewarding: Bool, giftPair: Bool, hasOwnIdleCopy: Bool) -> Bool {
        return hasOwnIdleCopy && (friendRewarding || giftPair)
    }

    /// https://actifit.io/market (the gadget_gift notice's link).
    static func isMarketLink(_ url: String?) -> Bool {
        guard let s = url?.trimmingCharacters(in: .whitespacesAndNewlines), let c = URLComponents(string: s),
              ["http", "https"].contains(c.scheme?.lowercased() ?? ""),
              ["actifit.io", "www.actifit.io"].contains(c.host?.lowercased() ?? "") else { return false }
        return c.path == "/market" || c.path == "/market/"
    }

    /// sale_start / sale_end / until: an ISO time, or a bare date, both UTC.
    static func date(_ s: String?) -> Date? {
        if let d = ArenaLogic.parseDate(s) { return d }
        guard let s = s, s.count == 10 else { return nil }
        return dayFormat.date(from: s)
    }

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// On sale at `now`: start inclusive, end exclusive. A seasonal (specialevent) gadget is only
    /// sold inside its window; one without a window isn't sold at all (the server says
    /// no_sale_window).
    static func onSale(specialEvent: Bool, start: Date?, end: Date?, now: Date) -> Bool {
        if specialEvent && (start == nil || end == nil) { return false }
        if let s = start, now < s { return false }
        if let e = end, now >= e { return false }
        return true
    }

    /// The last day on sale, for "until <day>": sale_end itself is the first moment off sale.
    static func lastSaleMoment(_ end: Date) -> Date {
        return end.addingTimeInterval(-1)
    }

    /// The holiday snow rule, the same on every platform (Mohammad, 2026-12-17): snow shows while
    /// the user has any active holiday gadget, i.e. a product with specialevent: true.
    /// `own`: /activeGadgetsByUserApp's own[] (or the whole reply); `products`: /products.
    static func hasSeasonalActive(own: Any?, products: Any?) -> Bool {
        let list = ((own as? [String: Any])?["own"] ?? own) as? [[String: Any]] ?? []
        let seasonal = Set((products as? [[String: Any]] ?? []).compactMap { p -> String? in
            (p["specialevent"] as? Bool) == true ? p["_id"] as? String : nil
        })
        return list.contains { g in
            let status = g["status"] as? String
            return (status == nil || status == "active") && seasonal.contains(g["gadget"] as? String ?? "")
        }
    }

    /// Light snow on the Market while any holiday gadget is on sale.
    static func holidaySaleOn(_ products: [(specialEvent: Bool, start: Date?, end: Date?)], now: Date) -> Bool {
        return products.contains { $0.specialEvent && onSale(specialEvent: true, start: $0.start, end: $0.end, now: now) }
    }

    /// The Snow Globe: no reward effect, it frames the holder's profile and report card while
    /// /activeCosmetics lists it ([{id: "snow_globe", kind: "frame", until}]). Never by name.
    static func hasSnowGlobe(_ cosmetics: Any?, now: Date) -> Bool {
        guard let list = cosmetics as? [[String: Any]] else { return false }
        return list.contains { c in
            guard (c["id"] as? String) == "snow_globe" else { return false }
            if c["until"] == nil || c["until"] is NSNull { return true }
            guard let until = date(c["until"] as? String) else { return false }
            return now < until
        }
    }
}
