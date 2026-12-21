//
//  BadgesViewController.swift
//  Actifit
//
//  "Badge progress" (Android's BadgeProgressActivity, v0.17.1): the limited badge on top while
//  it runs, then one card per evolving family with its next tier's art, a progress bar, the
//  row of every tier, and a Claim button when the next tier is claimable. Others' progress is
//  shown read-only.
//

import UIKit

/// The dashboard's "Badges to claim" card: shown only for the logged-in user when
/// /badgeClaimable counts at least one. "Claim now" opens Badge progress, where claiming works
/// as before. VoiceOver reads the whole card as one button.
final class BadgesToClaimCard: UIView {

    var onOpen: (() -> Void)?
    private let body = UILabel()
    /// Bumped per refresh so a slow earlier answer can't show a stale count.
    private var generation = 0

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true
        backgroundColor = .white
        layer.cornerRadius = 16
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.08
        layer.shadowRadius = 5
        layer.shadowOffset = CGSize(width: 0, height: 2)

        let title = UILabel()
        title.text = "🏅  " + BadgeText.cardTitle
        title.font = .systemFont(ofSize: 17, weight: .bold)
        title.textColor = UIColor(white: 0.13, alpha: 1)
        title.numberOfLines = 0
        body.font = .systemFont(ofSize: 15)
        body.textColor = UIColor(white: 0.25, alpha: 1)
        body.numberOfLines = 0

        let button = UIButton(type: .system)
        button.setTitle(BadgeText.cardClaimNow, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        button.setTitleColor(.white, for: .normal)
        button.backgroundColor = UIColor.primaryRedColor()
        button.layer.cornerRadius = 12
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        button.addTarget(self, action: #selector(open), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [title, body, button])
        stack.axis = .vertical
        stack.spacing = 10
        stack.setCustomSpacing(14, after: body)
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        // The whole card opens Badge progress, not just the button.
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(open)))
        isAccessibilityElement = true
        accessibilityTraits = UIAccessibilityTraitButton
        accessibilityIdentifier = "badgesToClaimCard"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Re-reads the count for the logged-in `user` (empty when logged out: no card).
    func refresh(user: String) {
        generation += 1
        let run = generation
        BadgesAPI.claimable(user: user) { [weak self] n in
            guard let self = self, run == self.generation else { return }
            self.show(n ?? 0)
        }
    }

    private func show(_ n: Int) {
        isHidden = n == 0
        guard n > 0 else { return }
        body.text = BadgeText.cardBody(n)
        // The body ends in its own full stop (".", "।"), so only the title gets one.
        accessibilityLabel = BadgeText.cardTitle + ". " + BadgeText.cardBody(n) + " " + BadgeText.cardClaimNow
    }

    @objc private func open() { onOpen?() }

    override func accessibilityActivate() -> Bool {
        open()
        return true
    }
}

/// Opens Badge progress from a badge_claim notification (actifit.io/<user>?tab=badges), only
/// for the logged-in user's own link; any other link opens as before.
enum BadgesDeepLink {
    /// The user whose link is waiting for the tab bar.
    private static var pendingUser: String?

    /// Returns false (and does nothing) when the URL is not the logged-in user's badges link.
    @discardableResult
    static func open(_ url: String?) -> Bool {
        // badgesUser is never empty, so a logged-out app never matches.
        guard let user = BadgeLogic.badgesUser(fromURL: url), user == arenaCurrentUser() else { return false }
        pendingUser = user
        deliver()
        return true
    }

    /// Called by the tab bar when it appears or a tab is tapped, as ArenaDeepLink.deliver.
    static func deliver() {
        guard let user = pendingUser, let tabs = TabbarController.current, tabs.viewIfLoaded?.window != nil else { return }
        // A logout or account switch since the tap, or my own Badges already open: nothing to do.
        // Someone else's Badges is a modal like any other: the link waits until it closes.
        if user != arenaCurrentUser() || (tabs.presentedViewController as? BadgesViewController)?.user == user {
            pendingUser = nil
            return
        }
        guard tabs.presentedViewController == nil || tabs.presentedViewController is MoreMenuViewController else { return }
        pendingUser = nil
        tabs.showBadges()
    }
}

/// Badge art from actifit.io, with a tier-coloured medal while it loads or if it is missing.
/// Locked art is shown in grey and dimmed.
final class BadgeArtView: UIView {

    private static let cache = NSCache<NSURL, UIImage>()
    private let imageView = UIImageView()
    private let placeholder = UIImageView(image: UIImage(systemName: "rosette"))
    private var url: URL?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        placeholder.contentMode = .scaleAspectFit
        placeholder.tintColor = .white
        imageView.contentMode = .scaleAspectFit
        for v in [placeholder, imageView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            placeholder.centerXAnchor.constraint(equalTo: centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: centerYAnchor),
            placeholder.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.55),
            placeholder.heightAnchor.constraint(equalTo: heightAnchor, multiplier: 0.55)
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.width / 2
    }

    func set(art: String, tier: BadgeTier, lit: Bool) {
        let c = tier.rgb
        let colour = UIColor(red: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: 1)
        alpha = lit ? 1 : 0.4
        url = BadgeLogic.artURL(art)
        imageView.image = nil
        backgroundColor = lit ? colour : UIColor(white: 0.78, alpha: 1)
        placeholder.isHidden = false
        guard let url = url else { return }
        if let img = BadgeArtView.cache.object(forKey: url as NSURL) {
            return show(img, lit: lit)
        }
        URLSession.shared.dataTask(with: url) { [weak self] data, response, _ in
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let data = data, let img = UIImage(data: data) else { return }
            BadgeArtView.cache.setObject(img, forKey: url as NSURL)
            DispatchQueue.main.async {
                guard let self = self, self.url == url else { return }
                self.show(img, lit: lit)
            }
        }.resume()
    }

    private func show(_ img: UIImage, lit: Bool) {
        imageView.image = lit ? img : BadgeArtView.grey(img)
        placeholder.isHidden = true
        backgroundColor = .clear
    }

    private static func grey(_ img: UIImage) -> UIImage {
        guard let input = CIImage(image: img), let f = CIFilter(name: "CIPhotoEffectMono") else { return img }
        f.setValue(input, forKey: kCIInputImageKey)
        guard let out = f.outputImage, let cg = CIContext().createCGImage(out, from: out.extent) else { return img }
        return UIImage(cgImage: cg, scale: img.scale, orientation: img.imageOrientation)
    }
}

final class BadgesViewController: UIViewController {

    let user: String
    /// Claims are offered only on the logged-in user's own progress.
    private let canClaim: Bool
    /// Called after a successful claim, so the opener can refresh its own count.
    var onClaimed: (() -> Void)?

    private let brandRed = UIColor.primaryRedColor()
    private let pageBg = UIColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1)
    private let onSurface = UIColor(red: 0.13, green: 0.13, blue: 0.13, alpha: 1)
    private let textSecondary = UIColor(red: 117/255, green: 117/255, blue: 117/255, alpha: 1)

    private let scroll = UIScrollView()
    private let content = UIStackView()
    private let refresh = UIRefreshControl()
    private let spinner = UIActivityIndicatorView(activityIndicatorStyle: .medium)
    private let message = UILabel()

    private var catalog: BadgeCatalog?
    private var progress: BadgeProgress?
    /// Bumped per load so a slow earlier answer can't overwrite a newer one.
    private var generation = 0
    /// Every `then` asked for, run by the newest load, so a pull-to-refresh during a claim
    /// can't drop the claim's result.
    private var waiting: [(Bool) -> Void] = []
    private var claimButtons: [UIButton] = []

    init(user: String) {
        self.user = user.byTrimming(string: "@").lowercased()
        let me = arenaCurrentUser()
        self.canClaim = !me.isEmpty && me == self.user
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = pageBg
        buildUI()
        spinner.startAnimating()
        load()
    }

    // MARK: - Data

    /// Fetches the catalog and progress. A failed refresh keeps the cards that are on screen;
    /// `reportFailure` then says so. `then` runs after rendering, with whether both loaded; if a
    /// newer load starts first, it runs after that one instead.
    private func load(reportFailure: Bool = false, then: ((Bool) -> Void)? = nil) {
        generation += 1
        let run = generation
        if let then = then { waiting.append(then) }
        var cat: BadgeCatalog?
        var prog: BadgeProgress?
        let group = DispatchGroup()
        group.enter()
        BadgesAPI.catalog { cat = $0; group.leave() }
        group.enter()
        BadgesAPI.progress(user: user) { prog = $0; group.leave() }
        group.notify(queue: .main) { [weak self] in
            guard let self = self, run == self.generation else { return }
            self.spinner.stopAnimating()
            self.refresh.endRefreshing()
            let hadCards = self.catalog != nil && self.progress != nil
            if let cat = cat { self.catalog = cat }
            if let prog = prog { self.progress = prog }
            self.render(failed: self.catalog == nil || self.progress == nil)
            let ok = cat != nil && prog != nil
            // A claim's result alert, if one is waiting, says more than "couldn't refresh".
            if !ok && hadCards && reportFailure && self.waiting.isEmpty {
                self.showAlertWith(title: nil, message: BadgeText.loadError)
            }
            let callbacks = self.waiting
            self.waiting = []
            callbacks.forEach { $0(ok) }
        }
    }

    @objc private func pulled() { load(reportFailure: true) }

    @objc private func messageTapped() {
        guard catalog == nil || progress == nil else { return }
        message.isHidden = true
        spinner.startAnimating()
        load()
    }

    /// Whether the last progress read shows `badge` as held.
    private func holds(_ badge: String) -> Bool {
        guard let catalog = catalog, let progress = progress else { return false }
        for f in catalog.families {
            if let t = f.tiers.first(where: { $0.badge == badge }) {
                return (progress.families[f.id]?.claimedLevel ?? 0) >= t.level
            }
        }
        if let l = catalog.limited.first(where: { $0.badge == badge }) {
            return progress.limited[l.id]?.claimed ?? false
        }
        return false
    }

    // MARK: - Rendering

    private func render(failed: Bool) {
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        claimButtons = []
        guard !failed, let catalog = catalog, let progress = progress else {
            message.text = BadgeText.loadError
            message.isHidden = false
            return
        }
        message.isHidden = true
        let now = Date()
        for badge in catalog.limited where BadgeLogic.showsLimited(badge, now: now) {
            content.addArrangedSubview(limitedCard(badge, progress.limited[badge.id], now: now))
        }
        for family in catalog.families {
            content.addArrangedSubview(familyCard(family, progress.families[family.id]))
        }
        let note = label(BadgeText.cosmetic, size: 13, colour: textSecondary)
        note.textAlignment = .center
        content.addArrangedSubview(note)
    }

    private func familyCard(_ family: BadgeFamily, _ p: FamilyProgress?) -> UIView {
        let c = BadgeLogic.card(family, p)
        let shown = family.tiers.first { $0.level == c.shownLevel } ?? family.tiers[0]
        let art = BadgeArtView()
        art.set(art: shown.art, tier: shown.tier, lit: c.artLit)
        art.accessibilityIdentifier = "badgeArt_" + family.id

        let unit = BadgeText.unit(family.id, family.unit)
        var rows: [UIView] = [label(family.name, size: 17, weight: .bold, colour: onSurface),
                              label(BadgeText.desc(family.id, family.desc), size: 13, colour: textSecondary)]
        if c.maxed {
            rows.append(label("✓ " + BadgeText.allTiers, size: 14, weight: .semibold, colour: brandRed))
        } else {
            rows.append(bar(c.fraction))
            rows.append(label(BadgeText.value(p?.value ?? 0, c.target, unit), size: 13, colour: onSurface))
        }
        let ready = BadgeLogic.readyLevels(family, p)
        if ready.count > 1 {
            rows.append(label(BadgeText.levelsReady(ready.count), size: 13, weight: .semibold, colour: brandRed))
        }
        rows.append(tierRow(family, claimedLevel: c.claimedLevel, readyLevels: ready))
        let text = UIStackView(arrangedSubviews: rows)
        text.axis = .vertical
        text.spacing = 6

        let top = UIStackView(arrangedSubviews: [art, text])
        top.spacing = 14
        top.alignment = .top
        art.widthAnchor.constraint(equalToConstant: 64).isActive = true
        art.heightAnchor.constraint(equalToConstant: 64).isActive = true

        var stack: [UIView] = [top]
        if c.claimable && canClaim {
            stack.append(claimButton(badge: shown.badge, id: family.id, name: family.name))
        }
        return card(stack, id: "badgeFamily_" + family.id)
    }

    private func limitedCard(_ badge: LimitedBadge, _ p: LimitedProgress?, now: Date) -> UIView {
        let claimed = p?.claimed ?? false
        let claimable = (p?.claimable ?? false) && !claimed && !badge.grantedOnPurchase
        let art = BadgeArtView()
        art.set(art: badge.art, tier: .gold, lit: claimable || claimed)
        art.widthAnchor.constraint(equalToConstant: 72).isActive = true
        art.heightAnchor.constraint(equalToConstant: 72).isActive = true

        let tag = label("✦ " + BadgeText.limitedTag.uppercased(), size: 11, weight: .bold, colour: brandRed)
        let unit = BadgeText.unit(badge.id, badge.unit)
        var rows: [UIView] = [tag, label(badge.name, size: 18, weight: .bold, colour: onSurface),
                              label(BadgeText.desc(badge.id, badge.desc), size: 13, colour: textSecondary)]
        let target = p?.target ?? badge.target
        if claimed {
            rows.append(label("✓ " + BadgeText.claimed, size: 14, weight: .semibold, colour: brandRed))
        } else if badge.grantedOnPurchase {
            rows.append(label(BadgeText.fromMarket, size: 13, weight: .semibold, colour: onSurface))
            if let d = badge.until, BadgeLogic.phase(badge, now: now) == .earning {
                rows.append(label(BadgeText.endsOn(d), size: 13, weight: .semibold, colour: onSurface))
            }
        } else {
            rows.append(bar(BadgeLogic.fraction(p?.value ?? 0, target)))
            rows.append(label(BadgeText.value(p?.value ?? 0, target, unit), size: 13, colour: onSurface))
            switch BadgeLogic.phase(badge, now: now) {
            case .earning:
                if let d = badge.until { rows.append(label(BadgeText.endsOn(d), size: 13, weight: .semibold, colour: onSurface)) }
            case .claimWindow:
                if let d = badge.claimUntil { rows.append(label(BadgeText.claimBy(d), size: 13, weight: .semibold, colour: onSurface)) }
            case .upcoming, .closed:
                break
            }
        }
        let text = UIStackView(arrangedSubviews: rows)
        text.axis = .vertical
        text.spacing = 6
        let top = UIStackView(arrangedSubviews: [art, text])
        top.spacing = 14
        top.alignment = .top
        var stack: [UIView] = [top]
        if claimable && canClaim { stack.append(claimButton(badge: badge.badge, id: badge.id, name: badge.name)) }
        let v = card(stack, id: "badgeLimited_" + badge.id)
        v.layer.borderWidth = 1.5
        v.layer.borderColor = brandRed.withAlphaComponent(0.35).cgColor
        return v
    }

    /// Every tier as a small medal: claimed ones in colour, the rest grey.
    private func tierRow(_ family: BadgeFamily, claimedLevel: Int, readyLevels: [Int]) -> UIView {
        let row = UIStackView()
        row.spacing = 6
        for t in family.tiers {
            let dot = BadgeArtView()
            dot.set(art: t.art, tier: t.tier, lit: t.level <= claimedLevel)
            dot.widthAnchor.constraint(equalToConstant: 22).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 22).isActive = true
            dot.isAccessibilityElement = true
            let state = t.level <= claimedLevel ? BadgeText.claimed : (readyLevels.contains(t.level) ? BadgeText.readyToClaim : nil)
            dot.accessibilityLabel = family.name + " " + t.tier.rawValue.capitalized + (state.map { ", " + $0 } ?? "")
            row.addArrangedSubview(dot)
        }
        row.addArrangedSubview(UIView())
        return row
    }

    private func bar(_ fraction: Double) -> UIView {
        let p = UIProgressView(progressViewStyle: .default)
        p.progress = Float(fraction)
        p.progressTintColor = brandRed
        p.trackTintColor = UIColor(white: 0.9, alpha: 1)
        p.layer.cornerRadius = 3
        p.clipsToBounds = true
        p.heightAnchor.constraint(equalToConstant: 6).isActive = true
        return p
    }

    private func claimButton(badge: String, id: String, name: String) -> UIButton {
        let b = UIButton(type: .system)
        // One claim at a time, as on Android: every Claim button waits while one is in flight.
        b.setTitle(BadgesAPI.isClaiming(badge) ? "…" : BadgeText.claim, for: .normal)
        b.isEnabled = !BadgesAPI.isClaimingAny
        claimButtons.append(b)
        b.setTitleColor(.white, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 16, weight: .bold)
        b.backgroundColor = brandRed
        b.layer.cornerRadius = 12
        b.heightAnchor.constraint(equalToConstant: 46).isActive = true
        b.accessibilityIdentifier = "badgeClaim_" + id
        b.accessibilityLabel = BadgeText.claim + ", " + name
        b.addAction(UIAction { [weak self, weak b] _ in
            guard let self = self, let b = b else { return }
            self.claim(badge: badge, name: name, button: b)
        }, for: .touchUpInside)
        return b
    }

    private func claim(badge: String, name: String, button: UIButton) {
        claimButtons.forEach { $0.isEnabled = false }
        button.setTitle("…", for: .normal)
        // If this screen is closed before the reply, the Profile still re-reads its badges.
        let onClaimed = self.onClaimed
        let mayHaveStored = { (reply: BadgeLogic.ClaimReply) in reply == .success || reply == .unknown }
        BadgesAPI.claim(user: user, badge: badge) { [weak self] reply in
            // The server is the truth in every case: re-read progress, then say what happened.
            guard let self = self else {
                if mayHaveStored(reply) { onClaimed?() }
                return
            }
            self.load { [weak self] _ in
                guard let self = self else {
                    if mayHaveStored(reply) { onClaimed?() }
                    return
                }
                let held = self.holds(badge)
                let message: String
                switch reply {
                case .success:
                    message = BadgeText.claimOk(name)
                case .refused(let reason):
                    message = BadgeLogic.refusalText(reason)
                case .auth:
                    message = BadgeText.loginAgain
                case .unknown:
                    // The reply was lost, but the claim may have been stored.
                    message = held ? BadgeText.claimOk(name) : BadgeText.errGeneric
                }
                if reply == .success || held { self.onClaimed?() }
                self.showAlertWith(title: nil, message: message)
            }
        }
    }

    // MARK: - Layout

    private func card(_ views: [UIView], id: String) -> UIView {
        let v = UIView()
        v.backgroundColor = .white
        v.layer.cornerRadius = 16
        v.accessibilityIdentifier = id
        let s = UIStackView(arrangedSubviews: views)
        s.axis = .vertical
        s.spacing = 12
        s.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(s)
        NSLayoutConstraint.activate([
            s.topAnchor.constraint(equalTo: v.topAnchor, constant: 14),
            s.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -14),
            s.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 14),
            s.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -14)
        ])
        return v
    }

    private func label(_ text: String, size: CGFloat, weight: UIFont.Weight = .regular, colour: UIColor) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = .systemFont(ofSize: size, weight: weight)
        l.textColor = colour
        l.numberOfLines = 0
        return l
    }

    private func buildUI() {
        let header = UIView()
        header.backgroundColor = .white
        header.translatesAutoresizingMaskIntoConstraints = false
        let back = UIButton(type: .system)
        back.setTitle("‹", for: .normal)
        back.titleLabel?.font = .systemFont(ofSize: 30, weight: .bold)
        back.setTitleColor(brandRed, for: .normal)
        back.accessibilityLabel = BadgeText.back
        back.accessibilityIdentifier = "badgesBack"
        back.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        back.translatesAutoresizingMaskIntoConstraints = false
        let title = UILabel()
        title.text = BadgeText.title
        title.font = .systemFont(ofSize: 20, weight: .bold)
        title.textColor = brandRed
        title.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(back)
        header.addSubview(title)
        view.addSubview(header)

        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        scroll.refreshControl = refresh
        refresh.addTarget(self, action: #selector(pulled), for: .valueChanged)
        view.addSubview(scroll)
        content.axis = .vertical
        content.spacing = 12
        content.isLayoutMarginsRelativeArrangement = true
        content.layoutMargins = UIEdgeInsets(top: 16, left: 16, bottom: 40, right: 16)
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(content)

        message.font = .systemFont(ofSize: 15)
        message.textColor = textSecondary
        message.textAlignment = .center
        message.numberOfLines = 0
        message.isHidden = true
        message.accessibilityIdentifier = "badgesMessage"
        message.isUserInteractionEnabled = true
        message.accessibilityTraits = UIAccessibilityTraitButton
        message.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(messageTapped)))
        for v in [spinner, message] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.topAnchor),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            back.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            back.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 12),
            back.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -10),
            back.widthAnchor.constraint(equalToConstant: 40),
            title.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            title.centerYAnchor.constraint(equalTo: back.centerYAnchor),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            message.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            message.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            message.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32)
        ])
    }

    @objc private func closeTapped() { dismiss(animated: true) }
}
