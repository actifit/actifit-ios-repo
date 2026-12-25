//
//  AgeGate.swift
//  Actifit
//
//  Actifit is for users 18 and over (Android's AgeGate, same rules). This asks iOS for the
//  Declared Age Range, sends only the bracket name to the server (`age_bracket`), and shows
//  AgeBlockedViewController when the bracket, or the server, says the user is under 18. No
//  signal (iOS before 26, declined, not available, an error) means carry on as before. The app
//  never asks for an age.
//
//  Kept on the device: an under-18 flag with the date it was first seen, and which kind of
//  bracket (adult / under 18) was last reported to the server for which build. The raw OS
//  values are never stored or sent; this run's bracket is kept in memory only.
//

import UIKit
#if canImport(DeclaredAgeRange)
import DeclaredAgeRange
#endif

enum AgeGate {
    /// The region switch. false: ask only where Apple says age features apply to this user
    /// (iOS 26.2 and later). true: ask on every iPhone with iOS 26 or later, which shows Apple's
    /// age-sharing sheet. Pending Mohammad's decision on regions.
    static let requestEverywhere = false

    /// Asking whether age features apply should be quick; the screen waits for it.
    private static let eligibilityTimeout: TimeInterval = 4
    /// Apple's sheet may be open, so the full check gets longer.
    private static let promptTimeout: TimeInterval = 30

    private static let flagKey = "ageUnder18"
    private static let seenKey = "ageUnder18Seen"
    private static let reportedKindKey = "ageReportedKind"
    private static let reportedBuildKey = "ageReportedBuild"

    // State below is used on the main queue only, except `bracket`, which login bodies read
    // from a background Task (hence the lock).
    private static let lock = NSLock()
    private static var current: String?
    private(set) static var checked = false
    private static var waiting: [(String?) -> Void] = []
    /// The newest caller, so Apple's sheet opens on a screen that is still there.
    private static weak var latestHost: UIViewController?
    /// The server is told once per run even when several screens hear the same answer.
    private static var underAgeHandled = false
    private static var blockedShown = false

    /// This run's bracket, or nil for no signal (or not checked yet).
    static var bracket: String? {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    static var isBlocked: Bool {
        return UserDefaults.standard.bool(forKey: flagKey)
    }

    // MARK: - The check

    /// Asks iOS for the bracket once per run. `done` runs on the main queue with the bracket, or
    /// nil for no signal. A call while a check is in flight waits for that one instead of
    /// asking again, and once this run has an answer it is reused. Call on the main queue.
    static func check(from host: UIViewController, done: @escaping (String?) -> Void) {
        latestHost = host
        if checked && waiting.isEmpty {
            let known = bracket
            DispatchQueue.main.async { done(known) }
            return
        }
        waiting.append(done)
        if waiting.count > 1 { return }

        var finished = false
        var timer: DispatchWorkItem?
        func arm(_ seconds: TimeInterval) {
            timer?.cancel()
            let t = DispatchWorkItem {
                guard !finished else { return }
                finished = true
                record(nil)
                answer(nil)
            }
            timer = t
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: t)
        }
        let once: (String?) -> Void = { found in
            DispatchQueue.main.async {
                if !finished {
                    finished = true
                    timer?.cancel()
                    record(found)
                    answer(found)
                } else if found != nil {
                    // iOS answered after the timeout (its sheet stayed open): still act on it
                    record(found)
                    if AgeBracket.isUnder18(found) { underAgeFound() }
                }
            }
        }
        arm(eligibilityTimeout)
        readSignal(first: host, extend: { arm(promptTimeout) }, done: once)
    }

    private static func readSignal(first: UIViewController, extend: @escaping () -> Void, done: @escaping (String?) -> Void) {
        #if canImport(DeclaredAgeRange)
        guard #available(iOS 26.0, *) else { return done(nil) }
        Task { @MainActor [weak first] in
            var eligible: Bool?
            if #available(iOS 26.2, *) {
                do {
                    eligible = try await AgeRangeService.shared.isEligibleForAgeFeatures
                } catch {
                    return done(nil)
                }
            }
            guard AgeBracket.shouldAsk(eligible: eligible, everywhere: requestEverywhere),
                  let host = promptHost(first: first) else { return done(nil) }
            extend()
            do {
                switch try await AgeRangeService.shared.requestAgeRange(ageGates: 13, 16, 18, in: host) {
                case .sharing(let range):
                    done(AgeBracket.fromRange(lower: range.lowerBound, upper: range.upperBound))
                case .declinedSharing:
                    done(nil)
                @unknown default:
                    done(nil)
                }
            } catch {
                done(nil)
            }
        }
        #else
        done(nil)
        #endif
    }

    /// The newest caller if it is still on screen, else the one that started the check, else
    /// nil (no screen for Apple's sheet: no signal).
    private static func promptHost(first: UIViewController?) -> UIViewController? {
        if let vc = latestHost, vc.viewIfLoaded?.window != nil { return vc }
        if let vc = first, vc.viewIfLoaded?.window != nil { return vc }
        return nil
    }

    private static func answer(_ found: String?) {
        let all = waiting
        waiting = []
        all.forEach { $0(found) }
    }

    /// Under 18 sets the flag (keeping the first date seen); only a positive 18+ from iOS
    /// clears it. No signal leaves it as it is. The server stays the authority for the account.
    private static func record(_ found: String?) {
        checked = true
        // a later no-signal (timeout, error) never wipes a bracket already seen this run
        if AgeBracket.isValid(found) {
            lock.lock(); current = found; lock.unlock()
        }
        if AgeBracket.isUnder18(found) {
            markUnder18()
        } else if found == AgeBracket.adult && isBlocked {
            UserDefaults.standard.removeObject(forKey: flagKey)
            UserDefaults.standard.removeObject(forKey: seenKey)
        }
    }

    private static func markUnder18() {
        guard !isBlocked else { return }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        UserDefaults.standard.set(true, forKey: flagKey)
        UserDefaults.standard.set(day.string(from: Date()), forKey: seenKey)
    }

    // MARK: - Entry points

    /// After the splash: a flagged device goes straight to the block screen; then this run's
    /// check runs on the first screen (Apple's sheet, if any, opens there).
    static func atLaunch(on root: UIViewController) {
        if isBlocked { showBlocked() }
        check(from: keyWindow()?.rootViewController ?? root) { found in
            if AgeBracket.isUnder18(found) {
                underAgeFound()
            } else if !isBlocked && User.current() != nil {
                reportIfNeeded()
            }
        }
    }

    /// "Create an account": the signup page takes the payment, so the age check answers first
    /// and an under-18 never reaches it. No signal opens it as before; the server's check on
    /// age_bracket stays the backstop.
    static func beforeSignup(from vc: UIViewController, proceed: @escaping () -> Void) {
        switch AgeBracket.beforeSignup(checked: checked, flagged: isBlocked, bracket: bracket) {
        case .stop:
            underAgeFound()
        case .proceed:
            proceed()
        case .wait:
            let spinner = showWaiting(on: vc)
            check(from: vc) { [weak vc] found in
                spinner.removeFromSuperview()
                guard let vc = vc, vc.viewIfLoaded?.window != nil else {
                    // left meanwhile: still tell the server and block
                    if AgeBracket.isUnder18(found) { underAgeFound() }
                    return
                }
                beforeSignup(from: vc, proceed: proceed) // checked now: stop or proceed
            }
        }
    }

    /// Logging in: the bracket goes with the login, so the check answers first.
    static func beforeLogin(from vc: UIViewController, proceed: @escaping () -> Void) {
        let spinner = showWaiting(on: vc)
        check(from: vc) { _ in
            spinner.removeFromSuperview()
            // an under-18 answer has set the flag by now
            if isBlocked {
                underAgeFound()
            } else {
                proceed()
            }
        }
    }

    /// Adds this run's bracket to a signup or login body; leaves it out for no signal.
    static func addingBracket(to body: [String: Any]) -> [String: Any] {
        return AgeBracket.adding(bracket, to: body)
    }

    // MARK: - Blocking

    /// The server refused this account or signup: sign out and show the screen. No device flag,
    /// so another account on the same phone (a parent's) can still log in.
    static func refuse() {
        onMain {
            signOut()
            showBlocked()
        }
    }

    /// iOS says this user is under 18: flag the device, tell the server so it can flag the
    /// account too (web included), sign out and show the screen.
    static func underAgeFound() {
        onMain {
            markUnder18()
            if !underAgeHandled {
                underAgeHandled = true
                tellServer()
            }
            signOut()
            showBlocked()
        }
    }

    /// Sends the under-18 bracket before signing out; the reply does not matter.
    private static func tellServer() {
        let token = UserDefaults.standard.authToken
        guard let found = bracket else { return }
        if !token.isEmpty {
            Task { _ = await HTTPClient().sendRequest(endpoint: AgeSignalEndpoint.report(token: token, body: [AgeBracket.field: found]), responseModel: AgeSignalReply.self) }
            return
        }
        // not logged in this run: a login carrying the bracket lets the server flag the account
        let username = UserDefaults.standard.username
        let key = UserDefaults.standard.privatePostingKey
        guard !username.isEmpty, !key.isEmpty else { return }
        Task { _ = await HTTPClient().loginAPI(username: username, ppKey: key) }
    }

    /// The same as Settings > Logout, plus the saved login for Face ID.
    private static func signOut() {
        User.deleteCurrentUser()
        UserDefaults.standard.setXcstkn = nil
        UserDefaults.standard.username = ""
        UserDefaults.standard.authToken = ""
        UserDefaults.standard.privatePostingKey = ""
        Keychain.clearUser()
    }

    static func showBlocked() {
        guard !blockedShown, let window = keyWindow() else { return }
        blockedShown = true
        window.rootViewController = AgeBlockedViewController()
        window.makeKeyAndVisible()
    }

    private static func keyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let key = scenes.flatMap({ $0.windows }).first(where: { $0.isKeyWindow }) { return key }
        return UIApplication.shared.delegate?.window ?? nil
    }

    private static func showWaiting(on vc: UIViewController) -> UIView {
        let cover = UIView(frame: vc.view.bounds)
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cover.backgroundColor = UIColor.black.withAlphaComponent(0.15)
        let spinner = UIActivityIndicatorView(activityIndicatorStyle: .large)
        spinner.center = CGPoint(x: cover.bounds.midX, y: cover.bounds.midY)
        spinner.autoresizingMask = [.flexibleTopMargin, .flexibleBottomMargin, .flexibleLeftMargin, .flexibleRightMargin]
        spinner.startAnimating()
        cover.addSubview(spinner)
        vc.view.addSubview(cover)
        return cover
    }

    private static func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    // MARK: - Reporting

    /// POST /app/ageSignal with the session, on the first launch after an install or update
    /// and when the kind of bracket changes. A 403 age refusal blocks (HTTPClient handles it).
    static func reportIfNeeded() {
        let token = UserDefaults.standard.authToken
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let defaults = UserDefaults.standard
        guard !token.isEmpty, let sent = bracket,
              AgeBracket.shouldReport(bracket: sent, build: build,
                                      reportedBuild: defaults.string(forKey: reportedBuildKey),
                                      reportedKind: defaults.string(forKey: reportedKindKey)) else { return }
        Task {
            let reply = await HTTPClient().sendRequest(endpoint: AgeSignalEndpoint.report(token: token, body: [AgeBracket.field: sent]),
                                                       responseModel: AgeSignalReply.self)
            if case .success = reply {
                defaults.set(build, forKey: reportedBuildKey)
                defaults.set(AgeBracket.kind(sent), forKey: reportedKindKey)
            }
        }
    }
}

struct AgeSignalReply: Decodable {
    let ok: Bool?
}

enum AgeSignalEndpoint: Endpoint {
    case report(token: String, body: [String: Any])

    var path: String { return "app/ageSignal" }
    var method: HTTPMethod { return .post }
    var header: [String: String]? {
        switch self {
        case .report(let token, _):
            return ["Content-Type": "application/json", "x-acti-token": "Bearer \(token)"]
        }
    }
    var body: [String: Any]? {
        switch self {
        case .report(_, let body): return body
        }
    }
    var baseURLType: BaseURLTypes { return .appURL }
}

/// The one screen an under-18 user sees: a neutral line, no age field, no retry, no appeal.
final class AgeBlockedViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let logo = UIImageView(image: UIImage(named: "circular_logo") ?? UIImage(named: "logo"))
        logo.contentMode = .scaleAspectFit
        let message = UILabel()
        message.text = Copy.text("age_blocked_message", "Actifit is for users 18 and over")
        message.font = UIFont.systemFont(ofSize: 20, weight: .semibold)
        message.textColor = .label
        message.textAlignment = .center
        message.numberOfLines = 0
        let stack = UIStackView(arrangedSubviews: [logo, message])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 24
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            logo.widthAnchor.constraint(equalToConstant: 96),
            logo.heightAnchor.constraint(equalToConstant: 96),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor, constant: -16)
        ])
    }
}
