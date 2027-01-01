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
//  Kept on the device: an under-18 flag with the date it was first seen (in a file left out
//  of backups, so it never follows the user to a new iPhone; deleting the app removes it), and
//  which kind of bracket (adult / under 18) was last reported to the server for which build, so
//  the report is sent once per build. The raw OS values are never stored or sent; this run's
//  bracket is kept in memory only.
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
    /// The server refused this account this run (no device flag for that).
    private static var refusedThisRun = false
    /// This run's launch check let the app through; until then `whenCleared` holds its work.
    private static var cleared = false
    /// This run's check gave up waiting (Apple's sheet left open, a slow network): permission
    /// alerts then wait for iOS's own answer, which may still say under 18.
    private static var timedOut = false
    private static var heldUntilCleared: [() -> Void] = []

    /// This run's bracket, or nil for no signal (or not checked yet).
    static var bracket: String? {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    /// The device flag: iOS said under 18 on this phone.
    static var isBlocked: Bool {
        guard let file = flagFile else { return false }
        return FileManager.default.fileExists(atPath: file.path)
    }

    /// Whether the block screen must be up: the device flag, or a server refusal this run.
    /// Anything that sets the window's root checks this first.
    static var mustBlock: Bool {
        return isBlocked || refusedThisRun
    }

    private static var flagFile: URL? {
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ageUnder18")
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
                timedOut = true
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
                } else {
                    // iOS answered after the timeout (its sheet stayed open): still act on it
                    record(found)
                    if AgeBracket.isUnder18(found) { underAgeFound() } else if !mustBlock { letThrough() }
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
    /// The sheet opens on the topmost screen it shows, since UIKit won't present from a screen
    /// that is already presenting (a launch popup, for example).
    private static func promptHost(first: UIViewController?) -> UIViewController? {
        guard var vc = [latestHost, first].compactMap({ $0 }).first(where: { $0.viewIfLoaded?.window != nil }) else { return nil }
        while let shown = vc.presentedViewController, !shown.isBeingDismissed { vc = shown }
        return vc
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
        } else if found == AgeBracket.adult, isBlocked, let file = flagFile {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private static func markUnder18() {
        guard !isBlocked, var file = flagFile else { return }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let data = Data(day.string(from: Date()).utf8) // the date first seen
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? data.write(to: file, options: .atomic)) != nil else { return }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
    }

    // MARK: - Entry points

    /// After the splash (which shows the block screen instead when `mustBlock`): this run's
    /// check runs on the first screen (Apple's sheet, if any, opens there).
    static func atLaunch(on root: UIViewController) {
        check(from: keyWindow()?.rootViewController ?? root) { found in
            if AgeBracket.isUnder18(found) {
                underAgeFound()
            } else if mustBlock {
                return
            } else if keyWindow()?.rootViewController is AgeBlockedViewController {
                // flagged on an earlier run, and iOS now says 18+ (the flag is cleared)
                (UIApplication.shared.delegate as? AFAppDelegate)?.swapToMainRoot()
            } else {
                // Let through: only now ask for permissions, so an under-18 is never asked
                // (after a timeout, only once iOS answers)
                if !timedOut { letThrough() }
                if User.current() != nil { reportIfNeeded() }
            }
        }
    }

    /// Runs `work` once this run's launch check has let the app through, at once if it already
    /// has. For anything that shows an iOS permission alert (Health, Motion): iOS shows an alert
    /// left unanswered again on later launches, which would cover the block screen. Dropped when
    /// the app is blocked. Call on the main queue.
    static func whenCleared(_ work: @escaping () -> Void) {
        if mustBlock { return }
        if cleared { return work() }
        heldUntilCleared.append(work)
    }

    static var isCleared: Bool {
        return cleared && !mustBlock
    }

    private static func letThrough() {
        guard !cleared else { return }
        (UIApplication.shared.delegate as? AFAppDelegate)?.askForNotifications()
        cleared = true
        let held = heldUntilCleared
        heldUntilCleared = []
        held.forEach { $0() }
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
                // left meanwhile, or Apple's sheet still up after the timeout
                guard let vc = vc, vc.viewIfLoaded?.window != nil, vc.presentedViewController == nil else {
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
            refusedThisRun = true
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

    /// Sends the under-18 bracket before signing out; the reply does not matter. A login
    /// carrying the bracket comes first, since it needs no session (the saved one may have
    /// expired); the session report is for when no posting key is saved.
    private static func tellServer() {
        guard let found = bracket else { return }
        let username = UserDefaults.standard.username
        let key = UserDefaults.standard.privatePostingKey
        let token = UserDefaults.standard.authToken
        if !username.isEmpty, !key.isEmpty {
            Task { _ = await HTTPClient().loginAPI(username: username, ppKey: key) }
        } else if !token.isEmpty {
            Task { _ = await HTTPClient().sendRequest(endpoint: AgeSignalEndpoint.report(token: token, body: [AgeBracket.field: found]), responseModel: AgeSignalReply.self) }
        }
    }

    /// The same as Settings > Logout, plus the saved login for Face ID, the active key and the
    /// funds password (as Android's SessionReset).
    private static func signOut() {
        User.deleteCurrentUser()
        UserDefaults.standard.setXcstkn = nil
        UserDefaults.standard.username = ""
        UserDefaults.standard.authToken = ""
        UserDefaults.standard.privatePostingKey = ""
        UserDefaults.standard.activeKey = ""
        UserDefaults.standard.removeObject(forKey: UserDefaultKeys.fundsPassword.rawValue)
        Keychain.clearUser()
    }

    /// Shown every time it is asked for and isn't already up, so a later root swap can't hide it.
    static func showBlocked() {
        guard let window = keyWindow(), !(window.rootViewController is AgeBlockedViewController) else { return }
        window.rootViewController = AgeBlockedViewController()
        window.makeKeyAndVisible()
        // The loader is on the window, and the screen that would have hidden it may be gone.
        ActifitLoader.hide()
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
            // the server answers 200 {success:false} for an expired session: not reported
            if case .success(let answer) = reply, answer.ok == true {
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

/// The one screen an under-18 user sees: a neutral line, no age field, no retry. Someone blocked
/// by mistake gets our public support channels: the email address, which opens a new email (or is
/// copied without a mail app), and Discord and Telegram, which open outside the app.
final class AgeBlockedViewController: UIViewController {
    static let supportEmail = "info@actifit.io"
    static let discordURL = URL(string: "https://links.actifit.io/discord")!
    static let telegramURL = URL(string: "https://t.me/actifit")!
    /// Discord and Telegram side by side; stacked at accessibility text sizes so neither is cut off.
    private let channels = UIStackView()
    private let scroll = UIScrollView()
    /// Puts the address back after "copied"; a new tap replaces it so each message gets its 2 s.
    private var restoreTitle: DispatchWorkItem?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let logo = UIImageView(image: UIImage(named: "circular_logo") ?? UIImage(named: "logo"))
        logo.contentMode = .scaleAspectFit
        let message = UILabel()
        message.text = Copy.text("age_blocked_message", "Actifit is for users 18 and over")
        // title3 is 20 pt at the default size, as before, and grows with Dynamic Type like the lines below
        message.font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: UIFont.systemFont(ofSize: 20, weight: .semibold))
        message.adjustsFontForContentSizeCategory = true
        message.textColor = .label
        message.textAlignment = .center
        message.numberOfLines = 0
        let contact = UILabel()
        contact.text = Copy.text("age_blocked_contact", "Blocked by mistake? Contact us:")
        contact.font = UIFont.preferredFont(forTextStyle: .subheadline)
        contact.adjustsFontForContentSizeCategory = true
        contact.textColor = .secondaryLabel
        contact.textAlignment = .center
        contact.numberOfLines = 0
        let email = UIButton(type: .system)
        email.setTitle(Self.supportEmail, for: .normal)
        email.titleLabel?.font = UIFont.preferredFont(forTextStyle: .headline)
        email.titleLabel?.adjustsFontForContentSizeCategory = true
        email.titleLabel?.numberOfLines = 0
        // never word wrapping: it would hyphenate the address ("info@acti- / fit.io")
        email.titleLabel?.lineBreakMode = .byCharWrapping
        email.titleLabel?.textAlignment = .center
        email.addTarget(self, action: #selector(emailTapped(_:)), for: .touchUpInside)
        channels.addArrangedSubview(linkButton("Discord", #selector(discordTapped)))
        channels.addArrangedSubview(linkButton("Telegram", #selector(telegramTapped)))
        channels.alignment = .center
        channels.spacing = 24
        layoutChannels()
        let stack = UIStackView(arrangedSubviews: [logo, message, contact, email, channels])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 24
        stack.setCustomSpacing(8, after: contact)
        stack.setCustomSpacing(12, after: email)
        stack.translatesAutoresizingMaskIntoConstraints = false
        // Large text on a small iPhone makes the stack taller than the screen: it scrolls then, so
        // the contact links (the only way out for an adult blocked by mistake) stay reachable.
        // Otherwise the content is at least screen high and the stack sits centred, as before.
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let content = UIView()
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(content)
        content.addSubview(stack)
        // the ">=" below only sets a floor; this holds the content at the smallest height that fits
        let fill = content.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        fill.priority = .defaultLow
        NSLayoutConstraint.activate([
            fill,
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            content.heightAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.heightAnchor),
            logo.widthAnchor.constraint(equalToConstant: 96),
            logo.heightAnchor.constraint(equalToConstant: 96),
            // a system button keeps a one-line height when its title wraps (320 pt wide, largest text)
            email.heightAnchor.constraint(greaterThanOrEqualTo: email.titleLabel!.heightAnchor),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            stack.topAnchor.constraint(greaterThanOrEqualTo: content.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor, constant: -16)
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        flashIfOverflowing()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        layoutChannels()
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            view.layoutIfNeeded()
            flashIfOverflowing()
        }
    }

    /// A hint that more is below when the links don't all fit.
    private func flashIfOverflowing() {
        if scroll.contentSize.height > scroll.bounds.height { scroll.flashScrollIndicators() }
    }

    private func layoutChannels() {
        channels.axis = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .vertical : .horizontal
    }

    private func linkButton(_ title: String, _ action: Selector) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = UIFont.preferredFont(forTextStyle: .headline)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.addTarget(self, action: action, for: .touchUpInside)
        return button
    }

    @objc private func discordTapped() { UIApplication.shared.open(Self.discordURL, options: [:]) }

    @objc private func telegramTapped() { UIApplication.shared.open(Self.telegramURL, options: [:]) }

    /// Opens a new email to support; with no mail app, copies the address and says so briefly.
    @objc private func emailTapped(_ sender: UIButton) {
        guard let url = URL(string: "mailto:\(Self.supportEmail)") else { return }
        UIApplication.shared.open(url, options: [:]) { [weak self, weak sender] opened in
            guard !opened, let self = self, let sender = sender else { return }
            UIPasteboard.general.string = Self.supportEmail
            let copied = Copy.text("age_blocked_copied", "Email address copied")
            sender.setTitle(copied, for: .normal)
            UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, copied)  // the app builds as Swift 4
            self.restoreTitle?.cancel()
            let restore = DispatchWorkItem { [weak sender] in sender?.setTitle(Self.supportEmail, for: .normal) }
            self.restoreTitle = restore
            DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: restore)
        }
    }
}
