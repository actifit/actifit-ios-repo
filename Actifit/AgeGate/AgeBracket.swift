//
//  AgeBracket.swift
//  Actifit
//
//  Turns the age range iOS reports (Declared Age Range lowerBound / upperBound, both inclusive)
//  into the one bracket the server accepts as `age_bracket`, as Android's AgeBracket does.
//  Foundation only, so it is unit tested.
//
//  The rule is the server's: a range maps to the LOWEST bracket it allows, so a range that
//  could be under 18 counts as under 18. Raw OS values never leave this file.
//

import Foundation

enum AgeBracket {
    static let under13 = "under_13"
    static let age13to15 = "13_15"
    static let age16to17 = "16_17"
    static let adult = "18_plus"

    /// The body field on signup and login calls and on /app/ageSignal.
    static let field = "age_bracket"
    /// The server's refusal: 403 {error:"age_restricted"}, or {reason:"age_restricted"} on signup.
    static let restricted = "age_restricted"

    /// The bracket for an OS range, or nil when the OS gave no range (no signal).
    static func fromRange(lower: Int?, upper: Int?) -> String? {
        if lower == nil && upper == nil { return nil }
        // With only an upper bound, the youngest age the range allows is 0.
        let youngest = max(0, lower ?? 0)
        if youngest < 13 { return under13 }
        if youngest < 16 { return age13to15 }
        if youngest < 18 { return age16to17 }
        return adult
    }

    static func isUnder18(_ bracket: String?) -> Bool {
        return bracket == under13 || bracket == age13to15 || bracket == age16to17
    }

    /// True for the four values the server accepts; anything else is never sent.
    static func isValid(_ bracket: String?) -> Bool {
        return isUnder18(bracket) || bracket == adult
    }

    /// Whether to ask iOS at all. `eligible` is Apple's answer to "do age features apply to
    /// this user here" (nil on iOS 26.0 and 26.1, which can't say). With the region switch off,
    /// only an eligible user is asked; with it on, everyone on iOS 26 or later is.
    static func shouldAsk(eligible: Bool?, everywhere: Bool) -> Bool {
        return everywhere || eligible == true
    }

    /// What "Create an account" does. The account is paid for on the signup page it opens, so
    /// this is the step before payment.
    enum BeforeSignup { case wait, stop, proceed }

    /// Until this run's check has answered, wait; under 18 (this run's bracket or the device
    /// flag) stops; 18+ or no signal (declined, unavailable, an error) carries on as before.
    static func beforeSignup(checked: Bool, flagged: Bool, bracket: String?) -> BeforeSignup {
        if flagged { return .stop }
        if !checked { return .wait }
        return isUnder18(bracket) ? .stop : .proceed
    }

    /// `body` with the bracket added; unchanged for no signal.
    static func adding(_ bracket: String?, to body: [String: Any]) -> [String: Any] {
        guard isValid(bracket), let bracket = bracket else { return body }
        var out = body
        out[field] = bracket
        return out
    }

    /// True when a server reply refuses this account or signup for age.
    static func isRestricted(status: Int?, data: Data?) -> Bool {
        guard status == 403, let data = data,
              let doc = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        return doc["error"] as? String == restricted || doc["reason"] as? String == restricted
    }

    static func kind(_ bracket: String) -> String {
        return isUnder18(bracket) ? "under18" : "adult"
    }

    /// Report to the server once per app build (the first launch after an install or update)
    /// and again when the kind of bracket changes; never for no signal.
    static func shouldReport(bracket: String?, build: String, reportedBuild: String?, reportedKind: String?) -> Bool {
        guard isValid(bracket), let bracket = bracket else { return false }
        return reportedBuild != build || reportedKind != kind(bracket)
    }
}
