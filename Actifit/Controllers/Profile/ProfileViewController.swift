//
//  ProfileViewController.swift
//  Actifit
//
//  Native "Living Fitness Identity" profile — iOS port of Android ProfileActivity.
//  Reuses the ported AuraView + CompanionUtil. Replaces the old web-profile
//  Safari open. Self profile pulls today/streak/lifetime from the local Realm
//  activity store; rank + recent reports come from the Actifit API.
//

import UIKit

final class ProfileViewController: UIViewController {

    private let username: String
    private let isSelf: Bool

    // MARK: Data
    private var rankValue: String = "—"
    private var companionIndex = 0
    private var todaySteps = 0
    private var streak = 0
    private var lifetimeSteps = 0
    private var latestSteps = 0
    private var reportsCount = 0
    private struct RecentReport { let title: String; let steps: Int; let author: String; let permlink: String }
    private var recent: [RecentReport] = []

    // MARK: Tokens
    private let brandRed = UIColor.primaryRedColor()
    private let pageBg = UIColor(red: 245/255, green: 245/255, blue: 245/255, alpha: 1)
    private let textSecondary = UIColor(red: 117/255, green: 117/255, blue: 117/255, alpha: 1)
    private let onSurface = UIColor(red: 0.13, green: 0.13, blue: 0.13, alpha: 1)
    private let separator = UIColor(red: 224/255, green: 224/255, blue: 224/255, alpha: 1)

    // MARK: UI
    private let auraView = AuraView()
    /// Snow while this athlete has an active holiday gadget; the glass globe too with a Snow Globe.
    private let snowGlobe = HolidaySnowView()
    private var hasHolidayGadget = false
    /// Whether loadSnowGlobe has answered, so the share screen can start on the right card.
    private var holidayChecked = false
    private let avatarView = UIImageView()
    private let metricsLegend = UILabel()
    private let tierLabel = UILabel()
    private let usernameLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let companionHint = UILabel()
    private let tile1 = ProfileViewController.statTile()
    private let tile2 = ProfileViewController.statTile()
    private let tile3 = ProfileViewController.statTile()
    private let recentStack = UIStackView()
    private let recentEmpty = UILabel()
    private let badgesHeader = UILabel()
    private let badgesStack = UIStackView()
    private let badgesCard = UIView()
    private let badgeProgressButton = UIButton(type: .system)
    private let waveHeader = UILabel()
    private let waveStack = UIStackView()
    private let waveScroll = UIScrollView()
    private let friendButton = UIButton(type: .system)
    private let mutualHeader = UILabel()
    private let mutualStack = UIStackView()
    private let mutualScroll = UIScrollView()
    /// nil until the viewer's friend lists have loaded (or after a failed load).
    private var friendState: FriendState?
    /// Bumped per refresh, so a slow earlier answer can't overwrite a newer button state.
    private var friendGeneration = 0
    /// The logged-in user looking at this profile ("" for a guest).
    private let viewer = arenaCurrentUser()
    /// Friend actions only make sense on someone else's profile, for a logged-in viewer.
    private var showsFriendship: Bool { return !isSelf && !viewer.isEmpty && viewer != username }

    init(username: String, isSelf: Bool) {
        self.username = username.byTrimming(string: "@").lowercased()
        self.isSelf = isSelf
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = pageBg
        buildUI()
        if isSelf { computeSelfStats() }
        applyHero()
        loadRank()
        loadRecentActivity()
        loadAvatar()
        loadSnowGlobe()
        loadArenaBadges()
        loadBadgeCount()
        loadHeldBadges()
        if showsFriendship {
            refreshFriendState()
            loadMutualFriends()
        }
    }

    // MARK: - Layout

    private func buildUI() {
        // Header bar
        let header = UIView()
        header.backgroundColor = .white
        header.translatesAutoresizingMaskIntoConstraints = false
        let back = UIButton(type: .system)
        back.setTitle("‹", for: .normal)
        back.titleLabel?.font = .systemFont(ofSize: 30, weight: .bold)
        back.setTitleColor(brandRed, for: .normal)
        back.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        back.translatesAutoresizingMaskIntoConstraints = false
        let title = UILabel()
        title.text = "Profile"; title.font = .systemFont(ofSize: 20, weight: .bold); title.textColor = brandRed
        title.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(back); header.addSubview(title)
        let sep = UIView(); sep.backgroundColor = separator; sep.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(sep)
        view.addSubview(header)

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        view.addSubview(scroll)

        let content = UIStackView()
        content.axis = .vertical; content.spacing = 12; content.alignment = .fill
        content.isLayoutMarginsRelativeArrangement = true
        content.layoutMargins = UIEdgeInsets(top: 16, left: 16, bottom: 40, right: 16)
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(content)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.topAnchor),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            back.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 12),
            back.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -10),
            back.widthAnchor.constraint(equalToConstant: 40),
            title.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            title.centerYAnchor.constraint(equalTo: back.centerYAnchor),
            back.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            sep.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            sep.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            sep.heightAnchor.constraint(equalToConstant: 1),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            content.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
        ])

        // Hero: aura rings + companion, avatar badge overlaid lower-right
        let heroContainer = UIView()
        heroContainer.translatesAutoresizingMaskIntoConstraints = false
        auraView.translatesAutoresizingMaskIntoConstraints = false
        heroContainer.addSubview(auraView)
        avatarView.translatesAutoresizingMaskIntoConstraints = false
        avatarView.contentMode = .scaleAspectFill
        avatarView.clipsToBounds = true
        avatarView.layer.cornerRadius = 23
        avatarView.layer.borderWidth = 2
        avatarView.layer.borderColor = UIColor.white.cgColor
        avatarView.backgroundColor = separator
        snowGlobe.translatesAutoresizingMaskIntoConstraints = false
        snowGlobe.isHidden = true
        heroContainer.addSubview(snowGlobe)
        heroContainer.addSubview(avatarView)
        NSLayoutConstraint.activate([
            auraView.topAnchor.constraint(equalTo: heroContainer.topAnchor),
            auraView.bottomAnchor.constraint(equalTo: heroContainer.bottomAnchor),
            auraView.centerXAnchor.constraint(equalTo: heroContainer.centerXAnchor),
            auraView.widthAnchor.constraint(equalToConstant: 240),
            auraView.heightAnchor.constraint(equalToConstant: 240),
            snowGlobe.topAnchor.constraint(equalTo: auraView.topAnchor),
            snowGlobe.bottomAnchor.constraint(equalTo: auraView.bottomAnchor),
            snowGlobe.leadingAnchor.constraint(equalTo: auraView.leadingAnchor),
            snowGlobe.trailingAnchor.constraint(equalTo: auraView.trailingAnchor),
            avatarView.widthAnchor.constraint(equalToConstant: 46),
            avatarView.heightAnchor.constraint(equalToConstant: 46),
            avatarView.trailingAnchor.constraint(equalTo: auraView.trailingAnchor, constant: -18),
            avatarView.bottomAnchor.constraint(equalTo: auraView.bottomAnchor, constant: -18)
        ])
        if isSelf {
            auraView.isUserInteractionEnabled = true
            auraView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(pickCompanion)))
        }

        metricsLegend.font = .systemFont(ofSize: 15); metricsLegend.textColor = textSecondary
        metricsLegend.textAlignment = .center; metricsLegend.numberOfLines = 0

        tierLabel.font = .systemFont(ofSize: 15, weight: .bold); tierLabel.textAlignment = .center
        tierLabel.numberOfLines = 0

        usernameLabel.font = .systemFont(ofSize: 24, weight: .bold); usernameLabel.textColor = onSurface
        usernameLabel.textAlignment = .center; usernameLabel.text = "@\(username)"

        subtitleLabel.font = .systemFont(ofSize: 16); subtitleLabel.textColor = textSecondary
        subtitleLabel.textAlignment = .center; subtitleLabel.text = "Rank —"

        companionHint.font = .systemFont(ofSize: 11); companionHint.textColor = textSecondary
        companionHint.textAlignment = .center; companionHint.text = "✎ Tap to change animal"
        companionHint.isHidden = !isSelf

        let tilesRow = UIStackView(arrangedSubviews: [tile1.container, tile2.container, tile3.container])
        tilesRow.axis = .horizontal; tilesRow.distribution = .fillEqually; tilesRow.spacing = 8

        // Share (self only)
        let share = UIButton(type: .system)
        share.setTitle("Share my card", for: .normal)
        share.setTitleColor(.white, for: .normal)
        share.titleLabel?.font = .systemFont(ofSize: 16, weight: .bold)
        share.backgroundColor = brandRed
        share.layer.cornerRadius = 12
        share.heightAnchor.constraint(equalToConstant: 48).isActive = true
        share.addTarget(self, action: #selector(shareCard), for: .touchUpInside)
        share.isHidden = !isSelf

        let recentHeader = UILabel()
        recentHeader.text = "Recent activity"; recentHeader.font = .systemFont(ofSize: 16, weight: .bold)
        recentHeader.textColor = onSurface

        recentStack.axis = .vertical; recentStack.spacing = 0
        recentEmpty.text = "No recent activity reports yet."
        recentEmpty.font = .systemFont(ofSize: 14); recentEmpty.textColor = textSecondary
        recentEmpty.textAlignment = .center; recentEmpty.isHidden = true

        // Arena badges: hidden until the user has earned at least one.
        badgesHeader.font = .systemFont(ofSize: 16, weight: .bold); badgesHeader.textColor = onSurface
        badgesHeader.isHidden = true
        badgesStack.axis = .vertical
        badgesCard.backgroundColor = .white; badgesCard.layer.cornerRadius = 16
        badgesCard.isHidden = true
        badgesStack.isLayoutMarginsRelativeArrangement = true
        badgesStack.layoutMargins = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        badgesStack.translatesAutoresizingMaskIntoConstraints = false
        badgesCard.addSubview(badgesStack)
        NSLayoutConstraint.activate([
            badgesStack.topAnchor.constraint(equalTo: badgesCard.topAnchor),
            badgesStack.leadingAnchor.constraint(equalTo: badgesCard.leadingAnchor),
            badgesStack.trailingAnchor.constraint(equalTo: badgesCard.trailingAnchor),
            badgesStack.bottomAnchor.constraint(equalTo: badgesCard.bottomAnchor)
        ])

        // Evolving badges (wave 1): opens Badge progress; the count of claimable ones is added
        // on the user's own profile once progress has loaded.
        badgeProgressButton.contentHorizontalAlignment = .leading
        badgeProgressButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .bold)
        badgeProgressButton.setTitleColor(onSurface, for: .normal)
        badgeProgressButton.backgroundColor = .white
        badgeProgressButton.layer.cornerRadius = 16
        badgeProgressButton.contentEdgeInsets = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        badgeProgressButton.heightAnchor.constraint(equalToConstant: 54).isActive = true
        badgeProgressButton.accessibilityIdentifier = "profileBadgeProgress"
        badgeProgressButton.addTarget(self, action: #selector(openBadgeProgress), for: .touchUpInside)
        setBadgeProgressTitle(claimable: 0)
        // Wave badges held (anyone's profile), as tiles; hidden until there is one.
        waveHeader.font = .systemFont(ofSize: 16, weight: .bold); waveHeader.textColor = onSurface
        waveHeader.isHidden = true
        waveStack.axis = .horizontal; waveStack.spacing = 10; waveStack.alignment = .top
        waveStack.translatesAutoresizingMaskIntoConstraints = false
        waveScroll.showsHorizontalScrollIndicator = false
        waveScroll.isHidden = true
        waveScroll.accessibilityIdentifier = "profileWaveBadges"
        waveScroll.addSubview(waveStack)
        NSLayoutConstraint.activate([
            waveScroll.heightAnchor.constraint(equalToConstant: 132),
            waveStack.topAnchor.constraint(equalTo: waveScroll.contentLayoutGuide.topAnchor),
            waveStack.leadingAnchor.constraint(equalTo: waveScroll.contentLayoutGuide.leadingAnchor),
            waveStack.trailingAnchor.constraint(equalTo: waveScroll.contentLayoutGuide.trailingAnchor),
            waveStack.bottomAnchor.constraint(equalTo: waveScroll.contentLayoutGuide.bottomAnchor),
            waveStack.heightAnchor.constraint(equalTo: waveScroll.frameLayoutGuide.heightAnchor)
        ])

        // Friend button and mutual friends (someone else's profile only).
        friendButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .bold)
        friendButton.setTitleColor(.white, for: .normal)
        friendButton.layer.cornerRadius = 12
        friendButton.heightAnchor.constraint(equalToConstant: 48).isActive = true
        friendButton.addTarget(self, action: #selector(friendTapped), for: .touchUpInside)
        friendButton.isHidden = !showsFriendship
        friendButton.isEnabled = false
        friendButton.backgroundColor = textSecondary
        friendButton.setTitle("…", for: .normal)
        friendButton.accessibilityIdentifier = "profileFriendButton"
        mutualHeader.font = .systemFont(ofSize: 16, weight: .bold); mutualHeader.textColor = onSurface
        mutualHeader.isHidden = true
        mutualStack.axis = .horizontal; mutualStack.spacing = 12; mutualStack.alignment = .top
        mutualStack.translatesAutoresizingMaskIntoConstraints = false
        mutualScroll.showsHorizontalScrollIndicator = false
        mutualScroll.isHidden = true
        mutualScroll.addSubview(mutualStack)
        NSLayoutConstraint.activate([
            mutualScroll.heightAnchor.constraint(equalToConstant: 76),
            mutualStack.topAnchor.constraint(equalTo: mutualScroll.contentLayoutGuide.topAnchor),
            mutualStack.leadingAnchor.constraint(equalTo: mutualScroll.contentLayoutGuide.leadingAnchor),
            mutualStack.trailingAnchor.constraint(equalTo: mutualScroll.contentLayoutGuide.trailingAnchor),
            mutualStack.bottomAnchor.constraint(equalTo: mutualScroll.contentLayoutGuide.bottomAnchor),
            mutualStack.heightAnchor.constraint(equalTo: mutualScroll.frameLayoutGuide.heightAnchor)
        ])

        [heroContainer, metricsLegend, tierLabel, usernameLabel, subtitleLabel, companionHint,
         spacer(8), tilesRow, share, friendButton, mutualHeader, mutualScroll, spacer(8),
         badgeProgressButton, waveHeader, waveScroll, badgesHeader, badgesCard, recentHeader, recentCard()].forEach { content.addArrangedSubview($0) }
        content.setCustomSpacing(4, after: tierLabel)
        content.setCustomSpacing(2, after: usernameLabel)
    }

    private func recentCard() -> UIView {
        let card = UIView()
        card.backgroundColor = .white
        card.layer.cornerRadius = 16
        let v = UIStackView(arrangedSubviews: [recentStack, recentEmpty])
        v.axis = .vertical
        v.isLayoutMarginsRelativeArrangement = true
        v.layoutMargins = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        v.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(v)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: card.topAnchor),
            v.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            v.bottomAnchor.constraint(equalTo: card.bottomAnchor)
        ])
        return card
    }

    private func spacer(_ h: CGFloat) -> UIView {
        let v = UIView(); v.translatesAutoresizingMaskIntoConstraints = false
        v.heightAnchor.constraint(equalToConstant: h).isActive = true
        return v
    }

    private struct Tile { let container: UIView; let value: UILabel; let label: UILabel }
    private static func statTile() -> Tile {
        let value = UILabel(); value.font = .systemFont(ofSize: 20, weight: .bold)
        value.textColor = UIColor(red: 0.13, green: 0.13, blue: 0.13, alpha: 1)
        value.adjustsFontSizeToFitWidth = true; value.minimumScaleFactor = 0.6
        value.textAlignment = .center; value.text = "—"
        let label = UILabel(); label.font = .systemFont(ofSize: 13)
        label.textColor = UIColor(red: 117/255, green: 117/255, blue: 117/255, alpha: 1)
        label.textAlignment = .center; label.numberOfLines = 2
        let stack = UIStackView(arrangedSubviews: [value, label]); stack.axis = .vertical; stack.spacing = 4
        stack.alignment = .center
        let container = UIView()
        container.backgroundColor = .white
        container.layer.cornerRadius = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(greaterThanOrEqualToConstant: 96),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8)
        ])
        return Tile(container: container, value: value, label: label)
    }

    // MARK: - Hero / stats

    private func applyHero() {
        companionIndex = CompanionUtil.resolveCompanion(username: username, isSelf: isSelf)
        let steps = isSelf ? todaySteps : latestSteps
        let level = isSelf ? CompanionUtil.levelFromStreak(streak) : CompanionUtil.levelFromRank(rankValue)
        let hour = Calendar.current.component(.hour, from: Date())
        let wilting = CompanionUtil.isWilting(streak: streak, todaySteps: steps, hourOfDay: hour)
        let distKm = Double(steps) * 0.762 / 1000.0
        let cal = Double(steps) * 0.04
        auraView.setCompanion(companionIndex)
        auraView.setActivityRings(steps: CGFloat(steps) / 10000.0,
                                  distance: CGFloat(distKm) / 8.0,
                                  calories: CGFloat(cal) / 500.0,
                                  level: level, wilting: wilting)
        metricsLegend.text = "🚶 \(compact(steps)) steps · 📏 \(String(format: "%.2f", distKm)) km · 🔥 \(Int(cal)) kcal"
        let name = CompanionUtil.name(companionIndex)
        tierLabel.attributedText = NSAttributedString(
            string: "\(CompanionUtil.emoji(companionIndex)) \(name.uppercased()) · \(CompanionUtil.tierName(level).uppercased())",
            attributes: [.kern: 1.5, .foregroundColor: CompanionUtil.color(companionIndex),
                         .font: UIFont.systemFont(ofSize: 15, weight: .bold)])
        applyTiles()
    }

    private func applyTiles() {
        if isSelf {
            tile1.value.text = compact(todaySteps); tile1.label.text = "Today"
            tile2.value.text = "\(streak)"; tile2.label.text = "Day streak"
            tile3.value.text = compact(lifetimeSteps); tile3.label.text = "Lifetime steps"
        } else {
            tile1.value.text = compact(latestSteps); tile1.label.text = "Latest"
            tile2.value.text = rankValue; tile2.label.text = "Rank"
            tile3.value.text = "\(reportsCount)"; tile3.label.text = "Reports"
        }
    }

    private func computeSelfStats() {
        let activities = Activity.all()
        lifetimeSteps = activities.reduce(0) { $0 + $1.steps }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd"
        var byDay: [String: Int] = [:]
        for a in activities { let k = f.string(from: a.date); byDay[k] = max(byDay[k] ?? 0, a.steps) }
        let cal = Calendar.current
        todaySteps = byDay[f.string(from: Date())] ?? 0
        // consecutive days (ending today, or yesterday if today not yet reached) with >= 5000
        var count = 0
        var day = Date()
        for i in 0..<366 {
            let s = byDay[f.string(from: day)] ?? 0
            if s >= CompanionUtil.ACTIVE_THRESHOLD {
                count += 1
            } else if i == 0 {
                // today may be incomplete — don't break the streak on day 0
            } else {
                break
            }
            day = cal.date(byAdding: .day, value: -1, to: day) ?? day
        }
        streak = count
    }

    // MARK: - Networking

    private func loadRank() {
        API().getRank(username: username, completion: { [weak self] response, _ in
            guard let self = self, let str = response as? String,
                  let data = str.data(using: .utf8),
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let rank = json["user_rank"] else { return }
            DispatchQueue.main.async {
                self.rankValue = "\(rank)"
                self.subtitleLabel.text = "Rank \(self.rankValue)"
                if !self.isSelf { self.applyHero() } else { self.applyTiles() }
            }
        }, failure: { _ in })
    }

    private func loadRecentActivity() {
        API().getTrackedActivity(username: username, completion: { [weak self] response, _ in
            guard let self = self, let str = response as? String,
                  let data = str.data(using: .utf8),
                  let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return }
            var rows: [RecentReport] = []
            for post in arr.prefix(12) {
                let author = post["author"] as? String ?? self.username
                let permlink = post["permlink"] as? String ?? ""
                let meta = post["json_metadata"] as? [String: Any] ?? [:]
                let steps = self.firstInt(meta["step_count"])
                let type = self.firstString(meta["activity_type"]) ?? "Activity"
                let dateStr = self.firstString(meta["activityDate"]) ?? ""
                rows.append(RecentReport(title: "\(type) · \(self.prettyDate(dateStr))", steps: steps, author: author, permlink: permlink))
            }
            DispatchQueue.main.async {
                self.reportsCount = arr.count
                self.latestSteps = rows.first?.steps ?? 0
                self.recent = rows
                self.renderRecent()
                if !self.isSelf { self.applyHero() }
            }
        }, failure: { _ in })
    }

    private func setBadgeProgressTitle(claimable: Int) {
        let base = "🏅  " + BadgeText.entry
        badgeProgressButton.setTitle(claimable > 0 ? base + "  ·  " + BadgeText.toClaim(claimable) + "  ›" : base + "  ›",
                                     for: .normal)
        badgeProgressButton.setTitleColor(claimable > 0 ? brandRed : onSurface, for: .normal)
    }

    /// The claimable count on the user's own profile (others can view, not claim).
    private func loadBadgeCount() {
        guard isSelf, username == viewer else { return }
        // The same /badgeClaimable count as the dashboard card, web and Android. While that
        // endpoint is unreachable (before bot 0.3.20) fall back to the /badgeProgress count.
        BadgesAPI.claimable(user: username) { [weak self] n in
            if let n = n { self?.setBadgeProgressTitle(claimable: n); return }
            BadgesAPI.progress(user: self?.username ?? "") { [weak self] p in
                guard let self = self, let p = p else { return }
                self.setBadgeProgressTitle(claimable: BadgeLogic.claimableCount(p))
            }
        }
    }

    @objc private func openBadgeProgress() {
        let vc = BadgesViewController(user: username)
        vc.onClaimed = { [weak self] in self?.loadBadgeCount(); self?.loadHeldBadges() }
        present(vc, animated: true)
    }

    /// Wave badges the user holds (public /userBadges, filtered to the catalog), in catalog
    /// order, as on Android's profile badge strip. Kept apart from the Arena badges.
    private func loadHeldBadges() {
        let group = DispatchGroup()
        var catalog: BadgeCatalog?
        var ids: Set<String>?
        group.enter(); BadgesAPI.catalog { catalog = $0; group.leave() }
        group.enter(); BadgesAPI.held(user: username) { ids = $0; group.leave() }
        group.notify(queue: .main) { [weak self] in
            guard let self = self, let held = catalog?.held(ids ?? []), !held.isEmpty else { return }
            self.held = held
            self.waveStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            held.enumerated().forEach { self.waveStack.addArrangedSubview(self.heldTile($1, index: $0)) }
            self.waveHeader.text = BadgeText.header(held.count)
            self.waveHeader.isHidden = false
            self.waveScroll.isHidden = false
        }
    }

    private func heldTile(_ b: BadgeCatalog.Held, index: Int) -> UIView {
        let art = BadgeArtView()
        art.set(art: b.art, tier: b.tier, lit: true)
        art.widthAnchor.constraint(equalToConstant: 56).isActive = true
        art.heightAnchor.constraint(equalToConstant: 56).isActive = true
        let name = UILabel()
        name.text = b.name; name.font = .systemFont(ofSize: 13, weight: .semibold); name.textColor = onSurface
        name.textAlignment = .center; name.numberOfLines = 2
        let state = UILabel()
        state.text = "✓ " + BadgeText.claimed; state.font = .systemFont(ofSize: 12, weight: .semibold)
        state.textColor = UIColor(red: 0.18, green: 0.55, blue: 0.24, alpha: 1)
        let stack = UIStackView(arrangedSubviews: [art, name, state])
        stack.axis = .vertical; stack.alignment = .center; stack.spacing = 4
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
        stack.backgroundColor = .white; stack.layer.cornerRadius = 14
        stack.widthAnchor.constraint(equalToConstant: 104).isActive = true
        stack.isAccessibilityElement = true
        stack.accessibilityTraits = UIAccessibilityTraitButton
        stack.accessibilityLabel = b.name + ", " + BadgeText.claimed
        stack.accessibilityIdentifier = "profileWaveBadge_" + b.badge
        stack.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(heldTileTapped(_:))))
        stack.tag = index
        return stack
    }

    private var held: [BadgeCatalog.Held] = []

    @objc private func heldTileTapped(_ g: UITapGestureRecognizer) {
        guard let i = g.view?.tag, held.indices.contains(i) else { return }
        showAlertWith(title: held[i].name, message: held[i].desc)
    }

    /// Badges earned in Arena challenges. A badge name is free text chosen by a challenge
    /// creator, so anything not official is marked "Community".
    private func loadArenaBadges() {
        ArenaAPI.badges(user: username) { [weak self] badges, total in
            guard let self = self, !badges.isEmpty else { return }
            self.badgesHeader.text = ArenaText.badgesHeader(total)
            self.badgesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for b in badges {
                let row = UILabel()
                row.text = "🏅 " + ArenaText.badgeRow(b.name, b.challengeTitle, community: !b.official)
                row.font = .systemFont(ofSize: 14); row.textColor = self.onSurface; row.numberOfLines = 0
                let wrap = UIStackView(arrangedSubviews: [row])
                wrap.isLayoutMarginsRelativeArrangement = true
                wrap.layoutMargins = UIEdgeInsets(top: 10, left: 0, bottom: 10, right: 0)
                self.badgesStack.addArrangedSubview(wrap)
            }
            self.badgesHeader.isHidden = false
            self.badgesCard.isHidden = false
        }
    }

    // MARK: - Friendship

    /// Reads the viewer's friends and pending requests, then labels the button to match.
    private func refreshFriendState() {
        friendButton.isEnabled = false
        friendGeneration += 1
        let gen = friendGeneration
        var friends: [String]?
        var requests: (received: [String], sent: [String])?
        var pending = 2
        let finish = { [weak self] in
            pending -= 1
            guard pending == 0, let self = self, gen == self.friendGeneration else { return }
            // If either read failed the state is unknown: don't guess an action, offer a retry.
            guard let friends = friends, let requests = requests else {
                self.friendState = nil
                self.friendButton.setTitle(FriendsText.stateUnknown, for: .normal)
                self.friendButton.backgroundColor = self.textSecondary
                self.friendButton.isEnabled = true
                return
            }
            let state = FriendsLogic.state(of: self.username, friends: friends, received: requests.received, sent: requests.sent)
            self.friendState = state
            let title: String
            let color: UIColor
            switch state {
            case .friends: title = FriendsText.profileFriends; color = self.textSecondary
            case .received: title = FriendsText.profileAccept; color = .primaryGreenColor()
            case .sent: title = FriendsText.profilePending; color = self.textSecondary
            case .none: title = FriendsText.profileAdd; color = self.brandRed
            }
            self.friendButton.setTitle(title, for: .normal)
            self.friendButton.backgroundColor = color
            self.friendButton.isEnabled = true
        }
        FriendsAPI.friends(of: viewer) { friends = $0; finish() }
        FriendsAPI.requests(of: viewer) { requests = $0; finish() }
    }

    @objc private func friendTapped() {
        // Unknown state (a failed read): the button is a retry, never a guessed action.
        guard let state = friendState else { return refreshFriendState() }
        switch state {
        case .friends:
            let alert = UIAlertController(title: nil, message: FriendsText.confirmUnfriend(username), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: FriendsText.unfriend, style: .destructive) { [weak self] _ in self?.performFriend(.unfriend) })
            alert.addAction(UIAlertAction(title: FriendsText.close, style: .cancel))
            present(alert, animated: true)
        case .received: performFriend(.accept)
        case .sent: performFriend(.cancelRequest)
        case .none: performFriend(.add)
        }
    }

    private func performFriend(_ action: FriendsAPI.Action) {
        friendButton.isEnabled = false
        FriendsAPI.perform(action, me: viewer, target: username) { [weak self] ok, message in
            guard let self = self else { return }
            self.showToast(message: ok ? (action == .add ? FriendsText.requestSent : FriendsText.done) : (message ?? FriendsText.failed),
                           width: 320, height: 90)
            self.refreshFriendState()
        }
    }

    /// Friends this profile shares with the viewer, as a count and tappable avatars.
    private func loadMutualFriends() {
        var mine: [String]?
        var theirs: [String]?
        var pending = 2
        let finish = { [weak self] in
            pending -= 1
            guard pending == 0, let self = self, let mine = mine, let theirs = theirs else { return }
            let mutual = FriendsLogic.mutualFriends(mine: mine, theirs: theirs)
            guard !mutual.isEmpty else { return }
            self.mutualHeader.text = FriendsText.mutual(mutual.count)
            self.mutualStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for user in mutual { self.mutualStack.addArrangedSubview(self.mutualChip(user)) }
            self.mutualHeader.isHidden = false
            self.mutualScroll.isHidden = false
        }
        FriendsAPI.friends(of: viewer) { mine = $0; finish() }
        FriendsAPI.friends(of: username) { theirs = $0; finish() }
    }

    private func mutualChip(_ user: String) -> UIView {
        let avatar = UIImageView()
        avatar.backgroundColor = separator
        avatar.layer.cornerRadius = 24; avatar.clipsToBounds = true; avatar.contentMode = .scaleAspectFill
        avatar.widthAnchor.constraint(equalToConstant: 48).isActive = true
        avatar.heightAnchor.constraint(equalToConstant: 48).isActive = true
        ArenaImageLoader.load(URL(string: "https://images.hive.blog/u/\(user)/avatar/small"), into: avatar)
        let name = UILabel()
        name.text = "@" + user; name.font = .systemFont(ofSize: 10); name.textColor = textSecondary
        name.textAlignment = .center; name.lineBreakMode = .byTruncatingTail
        let chip = UIStackView(arrangedSubviews: [avatar, name])
        chip.axis = .vertical; chip.spacing = 4; chip.alignment = .center
        chip.widthAnchor.constraint(equalToConstant: 64).isActive = true
        chip.accessibilityIdentifier = user
        chip.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(mutualTapped(_:))))
        return chip
    }

    @objc private func mutualTapped(_ g: UITapGestureRecognizer) {
        guard let user = g.view?.accessibilityIdentifier else { return }
        let profile = ProfileViewController(username: user, isSelf: user == viewer)
        if let nav = navigationController { nav.pushViewController(profile, animated: true) }
        else { present(profile, animated: true) }
    }

    private func loadAvatar() {
        guard let url = URL(string: "https://images.hive.blog/u/\(username)/avatar") else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data = data, let img = UIImage(data: data) else { return }
            DispatchQueue.main.async { self?.avatarView.image = img }
        }.resume()
    }

    /// Snow for any active holiday gadget; the globe for a Snow Globe (GET /activeCosmetics/:user).
    private func loadSnowGlobe() {
        HolidaySnow.status(user: username) { [weak self] seasonal, globe in
            guard let self = self else { return }
            self.hasHolidayGadget = seasonal || globe
            self.holidayChecked = true
            self.snowGlobe.globe = globe
            self.snowGlobe.isHidden = !self.hasHolidayGadget
            if self.hasHolidayGadget { self.snowGlobe.start() }
        }
    }

    private func renderRecent() {
        recentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        recentEmpty.isHidden = !recent.isEmpty
        for (i, r) in recent.enumerated() {
            recentStack.addArrangedSubview(recentRow(r))
            if i < recent.count - 1 {
                let line = UIView(); line.backgroundColor = separator
                line.heightAnchor.constraint(equalToConstant: 1).isActive = true
                recentStack.addArrangedSubview(line)
            }
        }
    }

    private func recentRow(_ r: RecentReport) -> UIView {
        let left = UILabel(); left.text = r.title; left.font = .systemFont(ofSize: 14); left.textColor = onSurface
        left.numberOfLines = 2
        let right = UILabel(); right.text = r.steps > 0 ? NumberFormatter.localizedString(from: NSNumber(value: r.steps), number: .decimal) : "—"
        right.font = .systemFont(ofSize: 14, weight: .bold); right.textColor = brandRed
        right.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [left, right])
        row.axis = .horizontal; row.spacing = 10; row.alignment = .center
        row.isLayoutMarginsRelativeArrangement = true
        row.layoutMargins = UIEdgeInsets(top: 12, left: 0, bottom: 12, right: 0)
        if !r.permlink.isEmpty {
            row.isUserInteractionEnabled = true
            row.tag = recent.firstIndex(where: { $0.permlink == r.permlink }) ?? 0
            row.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(openReport(_:))))
        }
        return row
    }

    // MARK: - Helpers

    private func compact(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000) }
        if n >= 1_000 { return String(format: "%.1fk", Double(n) / 1_000) }
        return "\(n)"
    }
    private func firstInt(_ v: Any?) -> Int {
        if let i = v as? Int { return i }
        if let s = v as? String { return Int(s) ?? 0 }
        if let a = v as? [Any] { return firstInt(a.first) }
        if let d = v as? Double { return Int(d) }
        return 0
    }
    private func firstString(_ v: Any?) -> String? {
        if let s = v as? String { return s }
        if let a = v as? [Any] { return firstString(a.first) }
        if let i = v as? Int { return "\(i)" }
        return nil
    }
    private func prettyDate(_ yyyymmdd: String) -> String {
        let inF = DateFormatter(); inF.locale = Locale(identifier: "en_US_POSIX"); inF.dateFormat = "yyyyMMdd"
        guard let d = inF.date(from: yyyymmdd.replacingOccurrences(of: "-", with: "")) else { return yyyymmdd }
        let outF = DateFormatter(); outF.dateFormat = "MMM d, yyyy"
        return outF.string(from: d)
    }

    // MARK: - Actions

    @objc private func closeTapped() {
        if let nav = navigationController, nav.viewControllers.first != self { nav.popViewController(animated: true) }
        else { dismiss(animated: true) }
    }

    @objc private func openReport(_ g: UITapGestureRecognizer) {
        let idx = g.view?.tag ?? 0
        guard idx < recent.count else { return }
        let r = recent[idx]
        if let url = URL(string: "https://actifit.io/@\(r.author)/\(r.permlink)") { UIApplication.shared.open(url) }
    }

    @objc private func shareCard() {
        ShareCardViewController.present(from: self, user: username, steps: todaySteps, rank: rankValue, avatar: avatarView.image,
                                        holiday: holidayChecked ? (hasHolidayGadget, snowGlobe.globe) : nil)
    }

    @objc private func pickCompanion() {
        let sheet = UIAlertController(title: "Choose your spirit animal", message: nil, preferredStyle: .actionSheet)
        for i in 0..<CompanionUtil.companionCount {
            sheet.addAction(UIAlertAction(title: "\(CompanionUtil.emoji(i)) \(CompanionUtil.name(i))", style: .default) { [weak self] _ in
                UserDefaults.standard.set(i, forKey: CompanionUtil.PREF_COMPANION)
                self?.applyHero()
            })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = auraView
        present(sheet, animated: true)
    }
}

/// Holiday snow (2026): light snowfall over a screen while the user has a holiday gadget (or the
/// Market while one is on sale). With `globe` (the Snow Globe cosmetic) the snow falls inside a
/// glass globe. Each flake is a six-armed crystal, spread one per column slice across the full
/// width, turning slowly and drifting as it falls. Still under Reduce Motion, paused off screen.
/// Decoration only, no reward effect.
final class HolidaySnowView: UIView {
    /// Draw the glass globe and keep the snow inside it.
    var globe = false { didSet { glass.isHidden = !globe; shine.isHidden = !globe; setNeedsLayout() } }
    /// Soft blue-grey shows on the app's light screens; white is for dark art.
    var flakeColor = UIColor(red: 0.6, green: 0.7, blue: 0.82, alpha: 0.9)
    /// The globe's white flakes get this outline (#7FA8D1, the RGB of Android's
    /// holiday_snow_on_surface, opaque), so they show on the light profile as well as on dark art.
    static let globeOutline = UIColor(red: 0x7F / 255.0, green: 0xA8 / 255.0, blue: 0xD1 / 255.0, alpha: 1)
    /// The size the snow was set up for; a new size (first layout, rotation) sets it up again.
    private var startedSize: CGSize?

    private let glass = CAShapeLayer()
    private let shine = CAShapeLayer()
    private let flakes = CALayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        glass.fillColor = UIColor(red: 0.8, green: 0.92, blue: 1, alpha: 0.16).cgColor
        glass.strokeColor = UIColor(red: 0.55, green: 0.78, blue: 0.98, alpha: 0.95).cgColor
        glass.lineWidth = 4
        shine.fillColor = UIColor.clear.cgColor
        shine.strokeColor = UIColor(white: 1, alpha: 0.75).cgColor
        shine.lineWidth = 3
        shine.lineCap = kCALineCapRound
        glass.isHidden = true
        shine.isHidden = true
        [glass, flakes, shine].forEach { layer.addSublayer($0) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let r = bounds.insetBy(dx: 8, dy: 8)
        let circle = UIBezierPath(ovalIn: r).cgPath
        glass.path = circle
        let c = CGPoint(x: r.midX, y: r.midY)
        shine.path = UIBezierPath(arcCenter: c, radius: r.width / 2 - 9, startAngle: .pi * 1.1, endAngle: .pi * 1.4, clockwise: true).cgPath
        flakes.frame = bounds
        if globe {
            let m = CAShapeLayer(); m.path = circle
            flakes.mask = m
        } else {
            flakes.mask = nil
        }
        if let size = startedSize, size != bounds.size { start() }
    }

    /// Off screen (another tab, a covered screen) the snow stops using the GPU.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            guard flakes.speed != 0 else { return }
            let t = flakes.convertTime(CACurrentMediaTime(), from: nil)
            flakes.speed = 0
            flakes.timeOffset = t
        } else if flakes.speed == 0 {
            let paused = flakes.timeOffset
            flakes.speed = 1
            flakes.timeOffset = 0
            flakes.beginTime = 0
            flakes.beginTime = flakes.convertTime(CACurrentMediaTime(), from: nil) - paused
        }
    }

    private static func random() -> CGFloat { return CGFloat(arc4random_uniform(10_000)) / 10_000 }

    /// Falling crystals, or a still scatter of them when Reduce Motion is on.
    func start() {
        startedSize = bounds.size
        flakes.sublayers?.forEach { $0.removeFromSuperlayer() }
        guard bounds.width > 0, bounds.height > 0 else { return }
        let rnd = HolidaySnowView.random
        let area = globe ? bounds.insetBy(dx: 8, dy: 8) : bounds
        let n = globe ? 14 : 28
        let still = UIAccessibilityIsReduceMotionEnabled()
        let color = globe ? UIColor.white : flakeColor
        for i in 0..<n {
            let r = 3.5 + 4.5 * rnd()
            let image = HolidaySnowView.crystal(r: r, color: color, outline: globe ? HolidaySnowView.globeOutline : nil)
            let f = CALayer()
            f.contents = image.cgImage
            f.contentsScale = image.scale
            f.bounds = CGRect(origin: .zero, size: image.size)
            let x = area.minX + GadgetDisplay.columnX(i, of: n, jitter: rnd(), width: area.width)
            f.position = CGPoint(x: x, y: area.minY + rnd() * area.height)
            f.opacity = Float(0.7 + 0.3 * rnd())
            f.setAffineTransform(CGAffineTransform(rotationAngle: rnd() * .pi))
            flakes.addSublayer(f)
            if still { continue }
            // Fall top to bottom at a steady speed, starting part way down so the screen isn't empty at first.
            let top = area.minY - image.size.height, bottom = area.maxY + image.size.height
            let speed = globe ? 10 + 8 * rnd() : 22 + 20 * rnd()
            let fall = CABasicAnimation(keyPath: "position.y")
            fall.fromValue = top
            fall.toValue = bottom
            fall.duration = CFTimeInterval((bottom - top) / speed)
            fall.timeOffset = CFTimeInterval(rnd()) * fall.duration
            fall.timingFunction = CAMediaTimingFunction(name: kCAMediaTimingFunctionLinear)
            // A gentle sideways drift.
            let drift = CAKeyframeAnimation(keyPath: "position.x")
            let amp = (globe ? 5 : 12) * (0.5 + rnd())
            drift.values = [x, x + amp, x, x - amp, x]
            drift.keyTimes = [0, 0.25, 0.5, 0.75, 1]
            drift.calculationMode = kCAAnimationCubic
            drift.duration = CFTimeInterval(4 + 3 * rnd())
            drift.timeOffset = CFTimeInterval(rnd()) * drift.duration
            // A slow turn, up to 0.4 rad/s either way.
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            let rate = (0.2 + 0.2 * rnd()) * (arc4random_uniform(2) == 0 ? -1 : 1)
            spin.byValue = 2 * CGFloat.pi * (rate < 0 ? -1 : 1)
            spin.duration = CFTimeInterval(2 * CGFloat.pi / abs(rate))
            spin.timingFunction = CAMediaTimingFunction(name: kCAMediaTimingFunctionLinear)
            let animations: [(CAAnimation, String)] = [(fall, "fall"), (drift, "drift"), (spin, "spin")]
            for (anim, name) in animations {
                anim.repeatCount = .infinity
                anim.isRemovedOnCompletion = false   // keeps running after the app returns from the background
                f.add(anim, forKey: name)
            }
        }
    }

    private static var crystals: [String: UIImage] = [:]

    /// A colour's resolved components for the cache key (a description can hold an address).
    private static func rgba(_ c: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a].map { String(format: "%.3f", Double($0)) }.joined(separator: ",")
    }

    /// One crystal image, cached by size (to the half point) and colours: the profile's blue-grey
    /// and the share screen's white snow must not share an image.
    private static func crystal(r: CGFloat, color: UIColor, outline: UIColor?) -> UIImage {
        let half = (r * 2).rounded() / 2
        let id = [String(describing: half), rgba(color), outline.map(rgba) ?? "-"].joined(separator: "|")
        if let img = crystals[id] { return img }
        let w = GadgetDisplay.crystalStroke(r: half) + (outline == nil ? 0 : 2 * GadgetDisplay.crystalOutline)
        let side = ceil(2 * half + 2 * w + 2)
        UIGraphicsBeginImageContextWithOptions(CGSize(width: side, height: side), false, 0)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return UIImage() }
        drawCrystal(ctx, at: CGPoint(x: side / 2, y: side / 2), r: half, color: color, outline: outline)
        let img = UIGraphicsGetImageFromCurrentImageContext() ?? UIImage()
        crystals[id] = img
        return img
    }

    /// Six arms with a V branch on each, round caps, stroke max(1, 0.16r); with `outline`, first
    /// the same arms in that colour, crystalOutline wider on each side.
    static func drawCrystal(_ ctx: CGContext, at c: CGPoint, r: CGFloat, color: UIColor, angle: CGFloat = 0,
                            outline: UIColor? = nil) {
        ctx.saveGState()
        ctx.translateBy(x: c.x, y: c.y)
        ctx.rotate(by: angle)
        ctx.setLineCap(.round)
        func stroke(_ colour: UIColor, width: CGFloat) {
            ctx.setStrokeColor(colour.cgColor)
            ctx.setLineWidth(width)
            for (a, b) in GadgetDisplay.crystalSegments(r: r) {
                ctx.move(to: a)
                ctx.addLine(to: b)
            }
            ctx.strokePath()
        }
        let w = GadgetDisplay.crystalStroke(r: r)
        if let o = outline { stroke(o, width: w + 2 * GadgetDisplay.crystalOutline) }
        stroke(color, width: w)
        ctx.restoreGState()
    }

    /// The shared report card: in a winter frame with snow when `festive` (with `globe`, the Snow
    /// Globe's glass globe), else plain Actifit red.
    static func card(user: String, steps: Int, rank: String, avatar: UIImage?, globe: Bool, festive: Bool = true) -> UIImage {
        let size = CGSize(width: 1080, height: 1080)
        UIGraphicsBeginImageContextWithOptions(size, true, 1)
        defer { UIGraphicsEndImageContext() }
        guard let ctx = UIGraphicsGetCurrentContext() else { return UIImage() }
        let colors = (festive
            ? [UIColor(red: 0.05, green: 0.16, blue: 0.33, alpha: 1).cgColor, UIColor(red: 0.16, green: 0.42, blue: 0.66, alpha: 1).cgColor]
            : [UIColor(red: 0.75, green: 0.02, blue: 0.1, alpha: 1).cgColor, UIColor(red: 1, green: 0.27, blue: 0.33, alpha: 1).cgColor]) as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }
        // Snow: a fixed pseudo-random scatter of crystals, one per column slice, the same on every card.
        var seed: UInt32 = 7
        func next() -> CGFloat { seed = seed &* 1103515245 &+ 12345; return CGFloat(seed >> 8 & 0xFFFF) / 65536 }
        for i in 0..<(festive ? 70 : 0) {
            let x = GadgetDisplay.columnX(i % 35, of: 35, jitter: next(), width: 1080)
            drawCrystal(ctx, at: CGPoint(x: x, y: next() * 1080), r: 9 + 12 * next(),
                        color: UIColor(white: 1, alpha: 0.85), angle: next() * .pi)
        }
        if !festive {
            UIColor.white.setStroke()
            let ring = UIBezierPath(ovalIn: CGRect(x: 384, y: 254, width: 312, height: 312)); ring.lineWidth = 8; ring.stroke()
        } else if globe {
            let g = CGRect(x: 240, y: 110, width: 600, height: 600)
            UIColor(red: 0.85, green: 0.94, blue: 1, alpha: 0.18).setFill()
            UIBezierPath(ovalIn: g).fill()
            UIColor(red: 0.7, green: 0.87, blue: 1, alpha: 1).setStroke()
            let rim = UIBezierPath(ovalIn: g); rim.lineWidth = 10; rim.stroke()
            UIColor(red: 0.55, green: 0.13, blue: 0.13, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 330, y: 690, width: 420, height: 70), cornerRadius: 18).fill()
        } else {
            // A holiday frame: red and green, inside the card's edge.
            let frame = UIBezierPath(roundedRect: CGRect(x: 30, y: 30, width: 1020, height: 1020), cornerRadius: 40)
            frame.lineWidth = 16
            UIColor(red: 0.78, green: 0.12, blue: 0.16, alpha: 1).setStroke(); frame.stroke()
            let inner = UIBezierPath(roundedRect: CGRect(x: 54, y: 54, width: 972, height: 972), cornerRadius: 30)
            inner.lineWidth = 8
            UIColor(red: 0.1, green: 0.55, blue: 0.3, alpha: 1).setStroke(); inner.stroke()
            UIColor.white.setStroke()
            let ring = UIBezierPath(ovalIn: CGRect(x: 384, y: 254, width: 312, height: 312)); ring.lineWidth = 8; ring.stroke()
        }
        if let avatar = avatar {
            ctx.saveGState()
            let a = CGRect(x: 390, y: 260, width: 300, height: 300)
            UIBezierPath(ovalIn: a).addClip()
            avatar.draw(in: a)
            ctx.restoreGState()
        } else {
            let a = CGRect(x: 390, y: 260, width: 300, height: 300)
            UIColor(white: 1, alpha: 0.25).setFill()
            UIBezierPath(ovalIn: a).fill()
        }
        let center = NSMutableParagraphStyle(); center.alignment = .center
        func line(_ text: String, y: CGFloat, size: CGFloat, weight: UIFont.Weight) {
            let attrs: [NSAttributedStringKey: Any] = [.font: UIFont.systemFont(ofSize: size, weight: weight),
                                                       .foregroundColor: UIColor.white, .paragraphStyle: center]
            (text as NSString).draw(in: CGRect(x: 40, y: y, width: 1000, height: size * 1.4), withAttributes: attrs)
        }
        let n = NumberFormatter.localizedString(from: NSNumber(value: steps), number: .decimal)
        line("@" + user, y: 780, size: 54, weight: .bold)
        line(n + " steps today  ·  Rank " + rank, y: 860, size: 44, weight: .semibold)
        line(festive ? "❄︎ actifit.io ❄︎" : "actifit.io", y: 960, size: 36, weight: .medium)
        return UIGraphicsGetImageFromCurrentImageContext() ?? UIImage()
    }
}

/// Where the snow rule's data comes from (public bot API, no login).
enum HolidaySnow {
    static func getJSON(_ path: String, done: @escaping (Any?) -> Void) {
        guard let url = URL(string: "https://api.actifit.io/" + path) else { return done(nil) }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        URLSession.shared.dataTask(with: request) { data, _, _ in
            done(data.flatMap { try? JSONSerialization.jsonObject(with: $0) })
        }.resume()
    }

    /// (seasonal gadget active, Snow Globe showing) for `user`, on the main queue.
    static func status(user: String, done: @escaping (Bool, Bool) -> Void) {
        guard HiveURL.isAccountName(user) else { return DispatchQueue.main.async { done(false, false) } }
        let group = DispatchGroup()
        var globe = false
        var seasonal = false
        group.enter()
        getJSON("activeCosmetics/" + HiveURL.component(user)) { json in
            globe = GadgetDisplay.hasSnowGlobe(json, now: Date())
            group.leave()
        }
        group.enter()
        hasSeasonalActive(user: user) { seasonal = $0; group.leave() }
        group.notify(queue: .main) { done(seasonal, globe) }
    }

    /// Whether `user` has an active holiday (specialevent) gadget. Calls back on any queue.
    static func hasSeasonalActive(user: String, done: @escaping (Bool) -> Void) {
        let group = DispatchGroup()
        var own: Any?
        var products: Any?
        group.enter(); getJSON("activeGadgetsByUserApp/" + HiveURL.component(user)) { own = $0; group.leave() }
        group.enter(); getJSON("products") { products = $0; group.leave() }
        group.notify(queue: .global()) { done(GadgetDisplay.hasSeasonalActive(own: own, products: products)) }
    }
}
