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
import CoreGraphics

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

/// When a purchase still on record (GadgetService) has gone through.
enum GadgetPurchase {
    /// The bought count to record when it couldn't be read.
    static let unknownCount = -1

    /// Copies of gadgetId the user bought (received gifts and granted rewards don't count), from
    /// the bot's non-consumed and consumed lists. Fetched one after the other, a copy used up in between is in both, so
    /// each row counts once by its _id.
    static func boughtCopies(_ rows: [[String: Any]], gadgetId: String) -> Int {
        var seen = Set<String>()
        return rows.filter { row in
            guard (row["gadget"] as? String) == gadgetId, !GadgetDisplay.isGivenCopy(row) else { return false }
            guard let id = row["_id"] else { return true }
            return seen.insert("\(id)").inserted
        }.count
    }

    /// Whether a purchase signed with ownedBefore bought copies has gone through, now that the
    /// user has ownedNow. nil (a record from before the count was kept): any owned copy settles it.
    static func settled(ownedBefore: Int?, ownedNow: Int) -> Bool {
        guard let before = ownedBefore else { return ownedNow > 0 }
        return before >= 0 && ownedNow > before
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
    static func boost(amount: String, type: String, unit: String, toFriend: Bool, condition: String? = nil) -> String {
        let line = boostLine(amount: amount, type: type, unit: unit, toFriend: toFriend)
        return conditionText(condition).map { line + ", " + $0 } ?? line
    }

    /// A boost's boost_condition as words (Ember Streak, holiday phase 3). An unknown condition
    /// shows nothing rather than its raw value.
    static func conditionText(_ condition: String?) -> String? {
        switch condition {
        case "arena_checkin_day"?: return Copy.text("gadget_boost_arena_checkin_day", "only on days you check in to the Arena")
        default: return nil
        }
    }

    /// The line comes from boost_match_note, the template Android uses in every language.
    private static func boostLine(amount: String, type: String, unit: String, toFriend: Bool) -> String {
        let template = Copy.text("boost_match_note", "+ _AMOUNT_ _TYPE_ _UNIT_ rewards per report _RECIPIENT_")
        let recipient = toFriend ? Copy.text("to_friend", "to a friend") : Copy.text("to_you", "to you")
        return boostLine(template: template, amount: amount, type: type, unit: unit, recipient: recipient)
    }

    /// Fills in one template as Android's SingleProductModel.boostLine does: the known percent types
    /// add "%", any other type adds nothing, and without an amount "+ _AMOUNT_" is dropped
    /// ("AFIT rewards per report to you").
    static func boostLine(template: String, amount: String, type: String, unit: String, recipient: String) -> String {
        let value = amount.trimmingCharacters(in: .whitespaces)
        let hasValue = !value.isEmpty && value != "<null>" && value != "null"
        let figure = !hasValue ? "" : (type == "percent_reward" || type == "percent") ? value + " %" : value
        let what = unit.trimmingCharacters(in: .whitespaces)
        let line = (hasValue ? template : template.replacingOccurrences(of: "+ _AMOUNT_", with: ""))
            .replacingOccurrences(of: "_AMOUNT_", with: figure)
            .replacingOccurrences(of: "_TYPE_", with: "")
            .replacingOccurrences(of: "_UNIT_", with: what)
            .replacingOccurrences(of: "_RECIPIENT_", with: recipient)
            .split(separator: " ").joined(separator: " ")
        // With neither amount nor unit the line starts on a word: "Rewards per report to you".
        guard !hasValue, what.isEmpty, let first = line.first else { return line }
        return String(first).uppercased() + String(line.dropFirst())
    }

    /// "Includes: Snowshoes, Skis" under a bundle (Android's gadget_bundle_includes).
    static func bundleLine(_ names: [String]) -> String {
        return Copy.format("gadget_bundle_includes", "Includes: %1$@", names.joined(separator: ", "))
    }

    /// Requirements the app can't evaluate itself (only the server knows), e.g. the Hold Strong
    /// Belt's {item: "Arena Challenge", count: 1}. They don't grey out the buy buttons:
    /// productBuyCheck refuses before payment if one isn't met.
    static func checkedByServer(item: String) -> Bool {
        return MarketAvailability.isArenaRequirement(item)
    }

    /// One requirement line, never a raw item name for the server-checked kinds.
    static func requirement(item: String, level: String, count: String, isAfit: Bool) -> String {
        if MarketAvailability.isRankRequirement(item) {
            return Copy.text("user_rank_reqt_short", "User Rank > _VAL_").replacingOccurrences(of: "_VAL_", with: level)
        }
        if isAfit { return Copy.text("user_afit_balance", "AFIT balance >= _VAL_ AFIT").replacingOccurrences(of: "_VAL_", with: count) }
        if MarketAvailability.isArenaRequirement(item) {
            let n = max(Int(count) ?? 1, 1)
            return n == 1 ? Copy.text("gadget_req_arena_one", "Finish 1 Arena challenge")
                          : Copy.format("gadget_req_arena_many", "Finish %1$ld Arena challenges", n)
        }
        return Copy.format("gadget_req_consumed", "At least %1$@ %2$@ - L%3$@ Consumed", count, item, level)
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

    // MARK: Market sort (Mohammad, 2026-12-18, same as Android #196)

    enum MarketSort: String {
        case seasonal, priceLow, priceHigh, name
        static let all: [MarketSort] = [.seasonal, .priceLow, .priceHigh, .name]
    }

    static func sortLabel(_ sort: MarketSort) -> String {
        switch sort {
        case .seasonal: return Copy.text("market_sort_seasonal", "Seasonal first")
        case .priceLow: return Copy.text("market_sort_price_low", "Lowest price")
        case .priceHigh: return Copy.text("market_sort_price_high", "Highest price")
        case .name: return Copy.text("market_sort_name", "A–Z")
        }
    }

    /// What the Market sorts on. seasonalOnSale: a specialevent gadget inside its sale window
    /// (an owned seasonal copy kept after the sale ended is not promoted).
    struct SortKey {
        let seasonalOnSale: Bool
        let level: Int
        let price: Double
        let name: String
    }

    /// Seasonal first: on-sale seasonal gadgets, then by level, then name. Prices: by AFIT
    /// price, ties by level. A–Z: by name ignoring case, ties by level. Stable.
    static func sorted<T>(_ items: [T], by sort: MarketSort, key: (T) -> SortKey) -> [T] {
        let keyed = items.enumerated().map { (index: $0.offset, item: $0.element, key: key($0.element)) }
        func byName(_ a: SortKey, _ b: SortKey) -> ComparisonResult {
            return a.name.lowercased() == b.name.lowercased() ? .orderedSame
                : (a.name.lowercased() < b.name.lowercased() ? .orderedAscending : .orderedDescending)
        }
        return keyed.sorted { x, y in
            let a = x.key, b = y.key
            switch sort {
            case .seasonal:
                if a.seasonalOnSale != b.seasonalOnSale { return a.seasonalOnSale }
                if a.level != b.level { return a.level < b.level }
                let n = byName(a, b)
                if n != .orderedSame { return n == .orderedAscending }
            case .priceLow, .priceHigh:
                if a.price != b.price { return sort == .priceLow ? a.price < b.price : a.price > b.price }
                if a.level != b.level { return a.level < b.level }
            case .name:
                let n = byName(a, b)
                if n != .orderedSame { return n == .orderedAscending }
                if a.level != b.level { return a.level < b.level }
            }
            return x.index < y.index
        }.map { $0.item }
    }

    // MARK: Snow crystals (Mohammad: no dots or circles, spread across the full width)

    /// One snowflake around (0, 0): six arms of length r, each with a V branch 60% of the
    /// way out (branch length 0.35r, at ±45°).
    static func crystalSegments(r: CGFloat) -> [(CGPoint, CGPoint)] {
        var segments: [(CGPoint, CGPoint)] = []
        for k in 0..<6 {
            let a = CGFloat(k) * .pi / 3
            segments.append((.zero, CGPoint(x: r * cos(a), y: r * sin(a))))
            let base = CGPoint(x: 0.6 * r * cos(a), y: 0.6 * r * sin(a))
            for side: CGFloat in [-1, 1] {
                let b = a + side * .pi / 4
                segments.append((base, CGPoint(x: base.x + 0.35 * r * cos(b), y: base.y + 0.35 * r * sin(b))))
            }
        }
        return segments
    }

    static func crystalStroke(r: CGFloat) -> CGFloat { return max(1, 0.16 * r) }

    /// How far the Snow Globe flakes' outline reaches past the white stroke, each side (pt, dp on Android).
    static let crystalOutline: CGFloat = 1

    /// Flake i of n: one per column slice (jitter 0..<1 inside it), so neither side is bare.
    static func columnX(_ i: Int, of n: Int, jitter: CGFloat, width: CGFloat) -> CGFloat {
        return (CGFloat(i) + min(max(jitter, 0), 0.999)) / CGFloat(max(n, 1)) * width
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
        // As the bot's saleCheck: a special-event gadget needs an end; a missing start means "now".
        if specialEvent && end == nil { return false }
        if let s = start, now < s { return false }
        if let e = end, now >= e { return false }
        return true
    }

    /// The last day on sale, for "until <day>": sale_end itself is the first moment off sale.
    static func lastSaleMoment(_ end: Date) -> Date {
        return end.addingTimeInterval(-1)
    }

    // MARK: Card lines (Mohammad, 2026-12-18; same order as Android: Limited, limit, gift, badge, Includes)

    static func limitedLine(lastDay: String?) -> String {
        guard let day = lastDay else { return "❄️ Limited" }
        return "❄️ " + Copy.format("gadget_limited_until", "Limited, until %1$@", day)
    }

    /// "5 Jan" for the Limited line, in the phone's time zone and the language picked in Settings
    /// (the formatter's own default is the phone's language, so Arabic text got an English date).
    static func saleDay(_ date: Date, locale: Locale = saleDayLocale()) -> String {
        if saleDayFormat?.id != locale.identifier {
            let f = DateFormatter()
            f.locale = locale
            f.setLocalizedDateFormatFromTemplate("d MMM")
            saleDayFormat = (locale.identifier, f)
        }
        return saleDayFormat!.formatter.string(from: date)
    }

    /// Kept for the last locale used (cells ask on the main thread).
    private static var saleDayFormat: (id: String, formatter: DateFormatter)?

    /// The language picked in Settings with the phone's region, so English picked in the UK still
    /// reads "5 Jan", not "Jan 5"; Arabic with Western digits, like the counts and prices on the card.
    static func saleDayLocale(language: Locale = Copy.locale, phone: Locale = .current) -> Locale {
        let code = language.languageCode ?? "en"
        var id = code
        if let region = language.regionCode ?? phone.regionCode { id += "_" + region }
        if code == "ar" { id += "@numbers=latn" }
        return Locale(identifier: id)
    }

    /// benefits.time_span + time_unit for "Valid: …". The server's unit is English text; the one it
    /// sends ("activity reports", or singular) is translated, with the language's plural form. Any
    /// other unit shows as sent. nil when there's nothing to show.
    static func validity(span: String, unit: String) -> String? {
        let span = span.trimmingCharacters(in: .whitespacesAndNewlines), unit = unit.trimmingCharacters(in: .whitespacesAndNewlines)
        if let n = validityCount(span), ["activityreport", "activityreports"].contains(MarketAvailability.key(unit)) {
            return Copy.plural("gadget_validity_reports", n, one: "%1$ld activity report", other: "%1$ld activity reports", n)
        }
        let text = [span, unit].filter { !$0.isEmpty }.joined(separator: " ")
        return text.isEmpty ? nil : text
    }

    /// benefits.time_span as a whole count ("3", "3.0", 3); nil when it isn't one.
    static func validityCount(_ span: String) -> Int? {
        guard let d = MarketAvailability.number(span.trimmingCharacters(in: .whitespacesAndNewlines)),
              d >= 0, d == d.rounded(), d < Double(Int32.max) else { return nil }
        return Int(d)
    }

    /// max_per_user, 0 when the gadget has no limit. Copies received as a gift don't count
    /// toward it (bot #285).
    static func maxPerUser(_ value: Any?) -> Int {
        if let n = value as? Int { return max(n, 0) }
        if let s = value as? String, let n = Int(s.trimmingCharacters(in: .whitespaces)) { return max(n, 0) }
        return 0
    }

    static func limitLine(_ maxPerUser: Int) -> String? {
        guard maxPerUser > 0 else { return nil }
        return "👤 " + Copy.format("gadget_max_per_user", "Limit: %1$ld per person", maxPerUser)
    }

    static func giftLine() -> String {
        return "🎁 " + Copy.text("gadget_gift_pair_note", "Gift: when you activate a copy you bought, the friend you name gets their own copy")
    }

    /// reward_only products (Sleigh Bell, Spotlight Star) are given, never sold: no buy button.
    static func rewardOnlyLine() -> String {
        return "🎁 " + Copy.text("gadget_reward_only", "Reward, not sold")
    }

    /// A JSON flag sent as true/1, or as the text "true"/"1".
    static func flag(_ value: Any?) -> Bool {
        if let b = value as? Bool { return b }
        if let s = value as? String { return ["true", "1"].contains(s.trimmingCharacters(in: .whitespaces).lowercased()) }
        return false
    }

    /// A boost's figure: boost_amount, else boost_min_amount when the amount is missing, null or
    /// empty (as Android); "" when neither has one.
    static func boostAmount(_ boost: [String: Any]) -> String {
        for key in ["boost_amount", "boost_min_amount"] {
            guard let v = boost[key], !(v is NSNull) else { continue }
            let s = "\(v)".trimmingCharacters(in: .whitespaces)
            if !s.isEmpty { return s }
        }
        return ""
    }

    /// A copy the user didn't pay for: a received gift (source "gift") or a granted reward
    /// (source "reward"). It doesn't count as bought and is never given on to a friend.
    static func isGivenCopy(_ row: [String: Any]) -> Bool {
        let source = row["source"] as? String
        return source == "gift" || source == "reward"
    }

    static func badgeLine(_ productName: String) -> String {
        return "🏅 " + Copy.format("gadget_grants_badge", "Comes with the limited %1$@ badge", productName)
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
