//
//  PhishingList.swift
//  Actifit
//
//  Accounts on @hiveio's public phishing blacklist: phishing and fake-airdrop spreaders,
//  mostly hacked accounts (@hiveio removes them once they are secured again). The Actifit API
//  reads the list from Hive (bridge.get_follow_list, observer hiveio, blacklisted) and serves
//  it to the website and the apps at /phishingAccounts as {"accounts":[...]}.
//
//  As on the website and Android: feeds leave listed authors out, and their comments, memos
//  and notifications are shown behind a warning (PhishingGuardView.swift). Until the list
//  arrives, or whenever it cannot be loaded, nothing is flagged (fail open).
//

import Foundation

enum PhishingList {

    /// The same API base as badges and Arena (ArenaAPI.baseURL, which the test target does not build).
    static let url = URL(string: "https://api.actifit.io/phishingAccounts")!
    static let refreshInterval: TimeInterval = 10 * 60
    static let retryInterval: TimeInterval = 60
    static let maxNames = 2000

    /// Posted on the main queue when the set of listed accounts changes.
    static let changed = Notification.Name("PhishingListChanged")

    /// Read from any thread (feeds filter on background tasks); written on the main queue.
    static var names: Set<String> {
        lock.lock(); defer { lock.unlock() }
        return stored
    }
    private static var stored: Set<String> = []
    private static let lock = NSLock()
    private static func store(_ list: Set<String>) {
        lock.lock(); stored = list; lock.unlock()
    }
    /// Main queue only, like the loads. (start() is in PhishingGuardView.swift, with the app's UIKit.)
    private static var loading = false
    private static var nextLoad = Date.distantPast

    static func isListed(_ account: String?) -> Bool {
        return contains(names, account)
    }

    /// The items whose author is not listed, in their order.
    static func withoutListed<T>(_ items: [T], author: (T) -> String?) -> [T] {
        let names = self.names   // one read for the whole list
        guard !names.isEmpty else { return items }
        return items.filter { !contains(names, author($0)) }
    }

    private static func contains(_ names: Set<String>, _ account: String?) -> Bool {
        guard let account = account, !names.isEmpty else { return false }
        var name = account.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if name.hasPrefix("@") { name.removeFirst() }
        return names.contains(name)
    }

    /// Fetches the list if a refresh (or, after a failure, a retry) is due. Cheap to call often.
    static func load(now: Date = Date()) {
        guard isLoadDue(at: now) else { return }
        loading = true
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { data, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            let parsed = ok ? data.flatMap(parse) : nil
            DispatchQueue.main.async {
                loading = false
                apply(parsed, now: Date())
            }
        }.resume()
    }

    /// The outcome of a load: a parsed list replaces the current one; a failure (nil) keeps
    /// it and asks again after a minute.
    static func apply(_ parsed: Set<String>?, now: Date) {
        guard let parsed = parsed else {
            nextLoad = now.addingTimeInterval(retryInterval)
            return
        }
        nextLoad = now.addingTimeInterval(refreshInterval)
        guard parsed != names else { return }
        store(parsed)
        NotificationCenter.default.post(name: changed, object: nil)
    }

    /// The account names in a reply, or nil when the reply is not the expected shape. The list
    /// is data: only valid Hive account names are kept, and at most `maxNames` of them.
    static func parse(_ data: Data) -> Set<String>? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let accounts = json["accounts"] as? [Any] else { return nil }
        var out = Set<String>()
        for case let name as String in accounts where isValidName(name) {
            out.insert(name)
            if out.count == maxNames { break }
        }
        return out
    }

    static func isValidName(_ s: String) -> Bool {
        return s.range(of: "^[a-z][a-z0-9.-]{1,14}[a-z0-9]\\z", options: .regularExpression) != nil
    }

    /// For tests.
    static func reset(_ list: Set<String> = []) {
        store(list)
        loading = false
        nextLoad = .distantPast
    }

    static func isLoadDue(at now: Date) -> Bool { return !loading && now >= nextLoad }
}

enum PhishingText {

    /// U+200E keeps "@" on the left of the name in right-to-left text (in the Arabic string).
    static func notice(_ author: String) -> String {
        return Copy.format("phishing_hidden_notice",
                           "Hidden: @hiveio lists @%1$@ as an account spreading phishing or scam links. The account may have been hacked.",
                           author)
    }

    /// A transfer memo: the warning instead of it when the sender is listed.
    static func memo(_ memo: String, from sender: String) -> String {
        return !sender.isEmpty && PhishingList.isListed(sender) ? notice(sender) : memo
    }

    static var show: String { return Copy.text("phishing_show_text", "Show text (links disabled)") }
    static var hide: String { return Copy.text("phishing_hide_text", "Hide text") }

    /// A flagged text, shown only on request: no markup, and its web addresses broken
    /// (hxxps://, example[.]com) so they are neither links nor safe to copy by mistake.
    /// Same steps as the website's defangedText.
    static func defanged(_ body: String) -> String {
        var s = body
        s = replace(s, "<[^>]*>?", " ")
        s = replace(s, "(h)tt(ps?)://", "$1xx$2://")
        s = replace(s, "([a-z0-9-])\\.(?=[a-z]{2,24}\\b)", "$1[.]")
        s = replace(s, "[ \\t]{2,}", " ")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replace(_ s: String, _ pattern: String, _ template: String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return s }
        return re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }
}
