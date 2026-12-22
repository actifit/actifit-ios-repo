//
//  SettingsLogic.swift
//  Actifit
//
//  The Settings screen's rules that don't need UIKit or Realm (unit tested).
//

import Foundation

enum SettingsLogic {

    enum Payout { case half, fullPower, liquid, decline }

    /// The payout as the report poster reads it (PostToSeemitViewModel2): with every flag off it
    /// posts 100% HP, which is how the old screen saved that choice.
    static func payout(fullPower: Bool, liquid: Bool, decline: Bool, half: Bool) -> Payout {
        if fullPower { return .fullPower }
        if liquid { return .liquid }
        if decline { return .decline }
        return half ? .half : .fullPower
    }

    /// The server document with this screen's choices on top. Every notification type is sent, off
    /// ones as false (the server only blocks a category that is false); everything else in the
    /// document (the website's and Android's keys) is kept, since the server replaces it whole.
    static func mergedServerSettings(_ base: [String: Any], blurt: Bool, notificationsActive: Bool,
                                     types: [(category: String, on: Bool)]) -> [String: Any] {
        var doc = base
        doc["post_target_bchain"] = blurt ? "BOTH" : "HIVE"   // as Android writes it; the website reads it
        doc["notifications_active"] = notificationsActive
        for t in types where !t.category.isEmpty { doc[t.category] = t.on }
        return doc
    }

    /// Missing means on, as the bot (it blocks only a category that is false) and Android read it.
    static func isOn(_ doc: [String: Any], _ key: String) -> Bool {
        return doc[key] as? Bool ?? true
    }

    /// GET /userSettings/:user answers {user, settings} or, with no document yet, {}. Anything else
    /// (an error, a settings value that isn't a document) is nil: the save must not replace it.
    static func serverDoc(_ reply: [String: Any]) -> [String: Any]? {
        if let doc = reply["settings"] as? [String: Any] { return doc }
        return reply.isEmpty ? [:] : nil
    }

    /// /updateSettings answers {success: true}; a refusal is {success: false, ...} or {error: ...}.
    static func saveSucceeded(_ reply: [String: Any]) -> Bool {
        return (reply["success"] as? Bool) == true
    }

    /// "HIVE|Blurt", "BOTH", ["HIVE", "BLURT"] and the like: any mention of Blurt, any case.
    /// nil when the value isn't there or can't be read.
    static func postsToBlurt(_ target: Any?) -> Bool? {
        if let s = target as? String {
            let t = s.lowercased()
            return t.contains("blurt") || t == "both" || t == "all"
        }
        if let list = target as? [Any] { return list.contains { ($0 as? String)?.lowercased().contains("blurt") == true } }
        return nil
    }
}
