//
//  MarketViewController.swift
//  Actifit
//
//  Phase 2 — Gadget marketplace (Android MarketActivity parity).
//  Browse in-game gadgets, evaluate purchase requirements, and buy / activate /
//  deactivate: signed on the device and confirmed on the backend's chain-verified routes
//  (GadgetService).
//

import UIKit

// MARK: - Models

struct MarketRequirement {
    let item: String
    let level: String
    let count: String
    let isAfit: Bool
    var met: Bool
    let displayText: String
}

struct MarketBoost {
    let amount: String
    let type: String
    let unit: String
    let toFriend: Bool
    let condition: String?

    var displayText: String {
        return GadgetDisplay.boost(amount: amount, type: type, unit: unit, toFriend: toFriend, condition: condition)
    }
}

final class MarketProduct {
    let id: String
    let name: String
    let type: String
    let image: String
    let productDescription: String
    let level: Int
    let priceAfit: Double
    var priceHive: Double
    /// benefits.time_span and time_unit as sent ("3", "activity reports"): GadgetDisplay.validity.
    let validitySpan: String
    let validityUnit: String
    let validityVal: Int
    let count: Int
    let active: Bool
    let specialEvent: Bool
    /// The sale window (start inclusive, end exclusive); seasonal gadgets always have one.
    let saleStart: Date?
    let saleEnd: Date?
    /// Frosty Friend: activating it for a friend gives them their own active copy.
    let giftPair: Bool
    /// A bundle delivers one copy of each of these product ids.
    let bundleItems: [String]
    /// Comes with a limited badge (e.g. the Yule Log).
    let grantsBadge: Bool
    /// Per-person buy limit (max_per_user), 0 = none.
    let maxPerUser: Int
    /// Given as a reward (Sleigh Bell, Spotlight Star), never sold.
    let rewardOnly: Bool
    let boosts: [MarketBoost]
    var requirements: [MarketRequirement]
    let isFriendRewarding: Bool
    /// The /products entry as the API sent it, for the "Available to me" filter (MarketAvailability).
    let raw: [String: Any]

    // Runtime state
    var allReqtsMet: Bool = true
    var ownershipState: Int = 0   // 0 = none, 1 = bought, 2 = active
    /// An owned copy that isn't active and was bought (a received gift or a granted reward can't
    /// be given on): only that one can be activated for a friend.
    var hasOwnIdleCopy = false
    var needsFriend: Bool {
        return GadgetDisplay.needsFriend(friendRewarding: isFriendRewarding, giftPair: giftPair, hasOwnIdleCopy: hasOwnIdleCopy)
    }
    var totalBought: Int = 0
    /// Copies the user paid for, used up or not (received gifts and granted rewards excluded):
    /// grows only when a purchase goes through, which is what settles a purchase still on record. nil when the
    /// owned-gadget lists didn't load, so the count can't be trusted.
    var boughtCopies: Int?
    var totalConsumed: Int = 0
    var remainingBoosts: Int = 0
    var onSale = true
    /// "Includes: …" for a bundle, from the other products' names.
    var bundleNames: [String] = []

    init?(dict: [String: Any], afitPrice: Double) {
        guard let id = dict["_id"] as? String,
              let type = dict["type"] as? String else { return nil }
        self.id = id
        self.raw = dict
        self.name = dict["name"] as? String ?? ""
        self.type = type
        self.image = dict["image"] as? String ?? ""
        self.productDescription = dict["description"] as? String ?? ""
        self.level = (dict["level"] as? Int) ?? Int("\(dict["level"] ?? "0")") ?? 0
        self.count = (dict["count"] as? Int) ?? 0
        self.active = (dict["active"] as? Bool) ?? false
        self.specialEvent = (dict["specialevent"] as? Bool) ?? false
        self.saleStart = GadgetDisplay.date(dict["sale_start"] as? String)
        self.saleEnd = GadgetDisplay.date(dict["sale_end"] as? String)
        self.giftPair = (dict["gift_pair"] as? Bool) ?? false
        self.bundleItems = dict["bundle_items"] as? [String] ?? []
        self.grantsBadge = !((dict["grants_badge"] as? String) ?? "").isEmpty
        self.maxPerUser = GadgetDisplay.maxPerUser(dict["max_per_user"])
        self.rewardOnly = GadgetDisplay.flag(dict["reward_only"])

        // Price: find the AFIT entry
        var afit = 0.0
        if let prices = dict["price"] as? [[String: Any]] {
            for p in prices where (p["currency"] as? String) == "AFIT" {
                if let d = p["price"] as? Double { afit = d }
                else if let s = p["price"] as? String { afit = Double(s) ?? 0 }
            }
        }
        self.priceAfit = afit
        self.priceHive = afitPrice > 0 ? (afit * afitPrice * 1000).rounded() / 1000 : 0

        // Benefits: validity + boosts
        var span = "", unit = ""
        var validityValue = 0
        var boostList: [MarketBoost] = []
        var friendRewarding = false
        if let benefits = dict["benefits"] as? [String: Any] {
            // A null shows as nothing, never as "<null>".
            span = benefits["time_span"].flatMap { $0 is NSNull ? nil : "\($0)" } ?? ""
            unit = benefits["time_unit"] as? String ?? ""
            validityValue = GadgetDisplay.validityCount(span) ?? 0
            if let boosts = benefits["boosts"] as? [[String: Any]] {
                for b in boosts {
                    let amount = GadgetDisplay.boostAmount(b)
                    let btype = b["boost_type"] as? String ?? ""
                    let bunit = b["boost_unit"] as? String ?? ""
                    let toFriend = (b["boost_beneficiary"] as? String) == "friend"
                    if toFriend { friendRewarding = true }
                    boostList.append(MarketBoost(amount: amount, type: btype, unit: bunit, toFriend: toFriend,
                                                 condition: b["boost_condition"] as? String))
                }
            }
        }
        self.validitySpan = span
        self.validityUnit = unit
        self.validityVal = validityValue
        self.boosts = boostList
        self.isFriendRewarding = friendRewarding

        // Requirements (may be an array or an empty string)
        var reqs: [MarketRequirement] = []
        if let reqArr = dict["requirements"] as? [[String: Any]] {
            for r in reqArr {
                guard let item = r["item"] as? String else { continue }
                let level = "\(r["level"] ?? "")"
                let count = "\(r["count"] ?? "")"
                // The server's form is {item: "AFIT", count}; an old AFIT key still counts.
                let isAfit = MarketAvailability.isAfitRequirement(r)
                let text = GadgetDisplay.requirement(item: item, level: level, count: count, isAfit: isAfit)
                reqs.append(MarketRequirement(item: item, level: level, count: count, isAfit: isAfit, met: false, displayText: text))
            }
        }
        self.requirements = reqs
    }
}

// MARK: - View controller

final class MarketViewController: UIViewController {

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let holidaySnow = HolidaySnowView()
    /// Every gadget the Market lists; `products` is what the "Available to me" filter shows of it.
    private var allProducts: [MarketProduct] = []
    private var products: [MarketProduct] = []
    /// The "Available to me" filter: off by default, remembered, logged-in users only.
    private var availableOnly = false
    private let availableButton = UIButton(type: .custom)
    private let availableDivider = UIView()
    private let emptyFilterView = UIView()
    /// Gadgets whose /productBuyCheck is on its way, so each is asked once at a time.
    private var askingServer = Set<String>()
    /// Background checks on their way at once, at most: the next starts when one returns, so a
    /// 429 stops the rest instead of arriving after every request was already sent.
    private static let maxBackgroundChecks = 2
    /// A retry is waiting for the pause after a 429 to end.
    private var askAgainScheduled = false

    private var afitPrice: Double = 0
    private var afitBalance: Double = 0
    private var userRank: Double = 0
    private var nonConsumed: [[String: Any]] = []
    private var consumed: [[String: Any]] = []
    /// Both owned-gadget lists loaded in this round (boughtCopies is only counted then).
    private var nonConsumedLoaded = false
    private var consumedLoaded = false

    private var username: String {
        return User.current()?.steemit_username.byTrimming(string: "@").lowercased() ?? ""
    }

    /// When true (as a tab root), the modal Done button is hidden.
    var hidesCloseButton = false

    static func create() -> MarketViewController {
        return MarketViewController()
    }

    private let headerBar = UIView()
    /// Sort chips under the header; the last choice is remembered.
    private let sortBar = UIScrollView()
    private var sortButtons: [UIButton] = []
    /// The sort row's content and frame widths when it was last scrolled to its leading edge.
    private var sortBarAlignedWidths: (content: CGFloat, frame: CGFloat) = (0, 0)
    /// The layout direction the chip's insets were last set for (nil: not set yet).
    private var availableInsetsRTL: Bool?
    private static let sortDefaultsKey = "market_sort"
    private var sort = GadgetDisplay.MarketSort(rawValue: UserDefaults.standard.string(forKey: MarketViewController.sortDefaultsKey) ?? "") ?? .seasonal

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        availableOnly = !username.isEmpty && UserDefaults.standard.bool(forKey: MarketAvailability.defaultsKey)
        setupHeader()
        setupSortBar()
        setupTable()
        setupEmptyFilterView()
        loadEverything()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyAvailableInsets()
        showSortBarLeadingEdge()
    }

    /// The check icon sits on the chip's leading side, so the gap between it and the title is
    /// mirrored right to left (edge insets are left/right, not leading/trailing). Set again only
    /// when the direction changes, so layout doesn't loop.
    private func applyAvailableInsets() {
        let rtl = availableButton.effectiveUserInterfaceLayoutDirection == .rightToLeft
        guard rtl != availableInsetsRTL else { return }
        availableInsetsRTL = rtl
        availableButton.contentEdgeInsets = rtl ? UIEdgeInsets(top: 6, left: 14, bottom: 6, right: 12)
                                                : UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 14)
        availableButton.titleEdgeInsets = rtl ? UIEdgeInsets(top: 0, left: -4, bottom: 0, right: 4)
                                              : UIEdgeInsets(top: 0, left: 4, bottom: 0, right: -4)
    }

    /// A scroll view opens at offset 0, its left end. Right to left (Arabic) the row starts at the
    /// right, so the "Available to me" chip would open off-screen: scroll to the leading edge once
    /// the row is laid out (again only if its width or the screen's changes).
    private func showSortBarLeadingEdge() {
        guard sortBar.effectiveUserInterfaceLayoutDirection == .rightToLeft else { return }
        sortBar.layoutIfNeeded()   // its content size is set in its own layout pass
        let content = sortBar.contentSize.width, frame = sortBar.bounds.width
        guard content > 0, frame > 0, content != sortBarAlignedWidths.content || frame != sortBarAlignedWidths.frame else { return }
        sortBarAlignedWidths = (content, frame)
        sortBar.setContentOffset(CGPoint(x: max(0, content - frame), y: 0), animated: false)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Use the custom Social-style red header instead of the system nav bar.
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    @objc private func closeTapped() { dismiss(animated: true) }

    /// Red header bar matching the Social tab: white bold 18pt title, left-aligned,
    /// sitting just below the status bar. In the modal case a white close button is
    /// added on the right (the tab root sets hidesCloseButton = true).
    private func setupHeader() {
        headerBar.translatesAutoresizingMaskIntoConstraints = false
        headerBar.backgroundColor = .primaryRedColor()
        view.addSubview(headerBar)

        let titleLabel = UILabel()
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = Copy.text("market_title", "Market")
        titleLabel.font = .systemFont(ofSize: 18, weight: .bold)
        titleLabel.textColor = .white
        // A long translation shrinks before it can reach the close button.
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.6
        headerBar.addSubview(titleLabel)
        var titleEnd = titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -15)

        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            // Title, close button and chips stay inside the safe area: on an iPhone with the status bar
            // and camera in a side column (iPhone Duo) they sat under the camera.
            titleLabel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 15),
            titleLabel.topAnchor.constraint(equalTo: headerBar.topAnchor, constant: 8),
            titleLabel.bottomAnchor.constraint(equalTo: headerBar.bottomAnchor, constant: -5)
        ])

        if !hidesCloseButton {
            let closeButton = UIButton(type: .system)
            closeButton.translatesAutoresizingMaskIntoConstraints = false
            closeButton.setImage(UIImage(systemName: "xmark"), for: .normal)
            closeButton.tintColor = .white
            closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
            headerBar.addSubview(closeButton)
            closeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
            NSLayoutConstraint.activate([
                closeButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -15),
                closeButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor)
            ])
            titleEnd = titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -12)
        }
        titleEnd.isActive = true
    }

    /// A single-select row of chips: Seasonal first (default), Lowest price, Highest price, A–Z.
    private func setupSortBar() {
        sortBar.translatesAutoresizingMaskIntoConstraints = false
        sortBar.showsHorizontalScrollIndicator = false
        view.addSubview(sortBar)
        let row = UIStackView()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.axis = .horizontal
        row.spacing = 8
        sortBar.addSubview(row)
        setupAvailableToggle(in: row)
        for option in GadgetDisplay.MarketSort.all {
            let b = UIButton(type: .custom)
            b.setTitle(GadgetDisplay.sortLabel(option), for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
            b.contentEdgeInsets = UIEdgeInsets(top: 6, left: 14, bottom: 6, right: 14)
            b.layer.cornerRadius = 15
            b.layer.borderWidth = 1
            b.addTarget(self, action: #selector(sortTapped(_:)), for: .touchUpInside)
            sortButtons.append(b)
            row.addArrangedSubview(b)
        }
        NSLayoutConstraint.activate([
            sortBar.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            sortBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            sortBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            sortBar.heightAnchor.constraint(equalToConstant: 48),
            row.leadingAnchor.constraint(equalTo: sortBar.contentLayoutGuide.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: sortBar.contentLayoutGuide.trailingAnchor, constant: -12),
            row.topAnchor.constraint(equalTo: sortBar.contentLayoutGuide.topAnchor, constant: 8),
            row.bottomAnchor.constraint(equalTo: sortBar.contentLayoutGuide.bottomAnchor, constant: -8),
            row.heightAnchor.constraint(equalTo: sortBar.frameLayoutGuide.heightAnchor, constant: -16)
        ])
        styleSortButtons()
    }

    private func styleSortButtons() {
        for (option, b) in zip(GadgetDisplay.MarketSort.all, sortButtons) {
            let on = option == sort
            b.backgroundColor = on ? .primaryRedColor() : .white
            b.setTitleColor(on ? .white : .darkGray, for: .normal)
            b.layer.borderColor = (on ? UIColor.primaryRedColor() : UIColor(white: 0.82, alpha: 1)).cgColor
            b.accessibilityTraits = on ? UIAccessibilityTraitButton | UIAccessibilityTraitSelected : UIAccessibilityTraitButton
        }
    }

    @objc private func sortTapped(_ sender: UIButton) {
        guard let i = sortButtons.index(of: sender) else { return }
        sort = GadgetDisplay.MarketSort.all[i]
        UserDefaults.standard.set(sort.rawValue, forKey: MarketViewController.sortDefaultsKey)
        styleSortButtons()
        applyFilter()
    }

    // MARK: "Available to me"

    /// The filter chip at the front of the sort row, then a thin divider. Hidden when logged out.
    private func setupAvailableToggle(in row: UIStackView) {
        availableButton.setTitle(Copy.text("market_available_toggle", "Available to me"), for: .normal)
        availableButton.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        applyAvailableInsets()
        availableButton.layer.cornerRadius = 15
        availableButton.layer.borderWidth = 1
        availableButton.accessibilityIdentifier = "market_available_toggle"
        availableButton.addTarget(self, action: #selector(availableTapped), for: .touchUpInside)
        availableDivider.backgroundColor = .separator
        availableDivider.translatesAutoresizingMaskIntoConstraints = false
        availableDivider.widthAnchor.constraint(equalToConstant: 1).isActive = true
        row.addArrangedSubview(availableButton)
        row.addArrangedSubview(availableDivider)
        let loggedIn = !username.isEmpty
        availableButton.isHidden = !loggedIn
        availableDivider.isHidden = !loggedIn
        styleAvailableButton()
    }

    private func styleAvailableButton() {
        let on = availableOnly
        availableButton.setImage(UIImage(systemName: on ? "checkmark.circle.fill" : "circle"), for: .normal)
        availableButton.tintColor = on ? .white : .secondaryLabel
        availableButton.backgroundColor = on ? .primaryRedColor() : .systemBackground
        availableButton.setTitleColor(on ? .white : .label, for: .normal)
        availableButton.layer.borderColor = (on ? UIColor.primaryRedColor() : UIColor.separator).cgColor
        availableButton.accessibilityTraits = on ? UIAccessibilityTraitButton | UIAccessibilityTraitSelected : UIAccessibilityTraitButton
    }

    @objc private func availableTapped() {
        setAvailableOnly(!availableOnly)
    }

    @objc private func showAllTapped() {
        setAvailableOnly(false)
    }

    private func setAvailableOnly(_ on: Bool) {
        guard on != availableOnly else { return }
        availableOnly = on
        UserDefaults.standard.set(on, forKey: MarketAvailability.defaultsKey)
        styleAvailableButton()
        applyFilter()
        if !products.isEmpty { tableView.setContentOffset(.zero, animated: false) }
    }

    /// What the filter knows about the user, from this load. Ownership comes from the same list
    /// the cards use (kept when a reload fails), so an owned copy never hides for a failed reload.
    private func availabilityContext() -> MarketAvailability.Context {
        return MarketAvailability.Context(userRank: userRank, afitBalance: afitBalance,
                                          nonConsumed: nonConsumedLoaded ? nonConsumed : nil,
                                          consumed: consumedLoaded ? consumed : nil, now: Date(),
                                          owned: nonConsumed)
    }

    /// Rebuilds the shown list from every gadget: the filter, then the sort.
    private func applyFilter() {
        if availableOnly {
            let context = availabilityContext()
            askServer(context)
            products = sortedProducts(allProducts.filter {
                MarketAvailability.isAvailable($0.raw, context: context,
                                               serverSaysBuyable: MarketBuyCheckCache.shared.answer(user: username, gadgetId: $0.id))
            })
        } else {
            products = sortedProducts(allProducts)
        }
        let emptyFilter = availableOnly && products.isEmpty && !allProducts.isEmpty
        tableView.backgroundView = emptyFilter ? emptyFilterView : nil
        tableView.reloadData()
    }

    /// An Arena Challenge requirement is known only from /productBuyCheck (60 calls a minute per
    /// IP, across all gadgets): asked only with the filter on, only for a gadget that
    /// would otherwise show as buyable, and kept for five minutes (a reply with no verdict for one
    /// minute, so a rate-limited gadget isn't asked again on every sort tap: MarketBuyCheckCache).
    /// A few at a time (maxBackgroundChecks); during the pause after a 429, asked again once it ends.
    private func askServer(_ context: MarketAvailability.Context) {
        let user = username
        guard !user.isEmpty else { return }
        let due = allProducts.filter {
            MarketAvailability.shouldAskServer($0.raw, context: context) && !askingServer.contains($0.id)
                && MarketBuyCheckCache.shared.needsAsking(user: user, gadgetId: $0.id)
        }
        guard !due.isEmpty else { return }
        if let wait = MarketBuyCheckCache.shared.pauseRemaining() { return askAgain(after: wait) }
        for product in due.prefix(max(0, MarketViewController.maxBackgroundChecks - askingServer.count)) {
            let id = product.id
            guard let url = URL(string: "https://api.actifit.io/productBuyCheck/" + HiveURL.component(user) + "/"
                                    + HiveURL.component(id)) else { continue }
            askingServer.insert(id)
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            URLSession.shared.dataTask(with: request) { data, response, _ in
                let answer = MarketViewController.buyCheckAnswer(data, response)
                MarketBuyCheckCache.shared.store(user: user, gadgetId: id, buyable: answer)
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.askingServer.remove(id)
                    // Rate limited: asked again when the pause ends, even if this was the last one due
                    // (its no-verdict entry keeps it out of askServer's list until then), and even if
                    // the filter is off just now (askAgain checks it when it fires).
                    let pause = MarketBuyCheckCache.shared.pauseRemaining()
                    if let wait = pause { self.askAgain(after: wait) }
                    guard self.availableOnly else { return }
                    // A no hides it (applyFilter also asks the next gadget); a yes or no verdict leaves
                    // the list as it is. The next one is asked for whoever is logged in now.
                    let hide = answer == false && self.username == user
                    if hide { self.applyFilter() } else if pause == nil { self.askServer(self.availabilityContext()) }
                }
            }.resume()
        }
    }

    /// A /productBuyCheck reply as the cache keeps it. A 429 is never a verdict, whatever its body
    /// says, and pauses all background asking.
    private static func buyCheckAnswer(_ data: Data?, _ response: URLResponse?) -> Bool? {
        if MarketBuyCheckCache.shared.noteRateLimited(if: response) { return nil }
        return MarketAvailability.buyCheckAnswer(data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] })
    }

    private func askAgain(after wait: TimeInterval) {
        guard !askAgainScheduled else { return }
        askAgainScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + wait + 1) { [weak self] in
            guard let self = self else { return }
            self.askAgainScheduled = false
            if self.availableOnly { self.askServer(self.availabilityContext()) }
        }
    }

    /// "Nothing available to you right now" with a Show all button, under an empty filtered list.
    private func setupEmptyFilterView() {
        let label = UILabel()
        label.text = Copy.text("market_available_empty",
                               "No gadget is available to you right now: nothing you can switch on or off, and nothing you can buy yet.")
        label.font = .systemFont(ofSize: 15)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        let button = UIButton(type: .system)
        button.setTitle(Copy.text("market_available_show_all", "Show all"), for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        button.setTitleColor(.white, for: .normal)
        button.backgroundColor = .primaryRedColor()
        button.layer.cornerRadius = 6
        button.contentEdgeInsets = UIEdgeInsets(top: 8, left: 18, bottom: 8, right: 18)
        button.accessibilityIdentifier = "market_available_show_all"
        button.addTarget(self, action: #selector(showAllTapped), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [label, button])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        emptyFilterView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: emptyFilterView.safeAreaLayoutGuide.leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(equalTo: emptyFilterView.safeAreaLayoutGuide.trailingAnchor, constant: -32),
            stack.topAnchor.constraint(equalTo: emptyFilterView.topAnchor, constant: 60)
        ])
    }

    private func sortedProducts(_ list: [MarketProduct]) -> [MarketProduct] {
        return GadgetDisplay.sorted(list, by: sort) {
            GadgetDisplay.SortKey(seasonalOnSale: $0.specialEvent && $0.onSale, level: $0.level, price: $0.priceAfit, name: $0.name)
        }
    }

    private func setupTable() {
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.separatorStyle = .none
        tableView.rowHeight = UITableViewAutomaticDimension
        tableView.estimatedRowHeight = 260
        tableView.register(MarketProductCell.self, forCellReuseIdentifier: "MarketProductCell")
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: sortBar.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        // Light snow over the list while a holiday gadget is on sale (touches pass through).
        holidaySnow.translatesAutoresizingMaskIntoConstraints = false
        holidaySnow.isHidden = true
        view.addSubview(holidaySnow)
        NSLayoutConstraint.activate([
            holidaySnow.topAnchor.constraint(equalTo: tableView.topAnchor),
            holidaySnow.leadingAnchor.constraint(equalTo: tableView.leadingAnchor),
            holidaySnow.trailingAnchor.constraint(equalTo: tableView.trailingAnchor),
            holidaySnow.bottomAnchor.constraint(equalTo: tableView.bottomAnchor)
        ])
    }

    private func showLoader(_ show: Bool) {
        if show { ActifitLoader.show(title: "Loading...", animated: true) } else { ActifitLoader.hide() }
    }

    // MARK: Loading (sequential, mirrors Android order)

    private func loadEverything() {
        showLoader(true)
        // 1. AFIT price
        API().getExchangeAfitPrice(completion: { [weak self] info, _ in
            if let s = info as? String,
               let json = (try? JSONSerialization.jsonObject(with: s.utf8Data())) as? [String: Any],
               let p = json["afitHiveLastPrice"] as? Double {
                self?.afitPrice = p
            }
            self?.loadBalance()
        }, failure: { [weak self] _ in self?.loadBalance() })
    }

    private func loadBalance() {
        API().getWalletBalanceWith(username: username, completion: { [weak self] info, _ in
            if let s = info as? String,
               let json = (try? JSONSerialization.jsonObject(with: s.utf8Data())) as? [String: Any],
               let tokens = json["tokens"] as? String {
                self?.afitBalance = Double(tokens) ?? 0
            }
            self?.loadRank()
        }, failure: { [weak self] _ in self?.loadRank() })
    }

    private func loadRank() {
        API().getRank(username: username, completion: { [weak self] info, _ in
            if let s = info as? String {
                if let d = Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    self?.userRank = d
                } else if let json = (try? JSONSerialization.jsonObject(with: s.utf8Data())) as? [String: Any] {
                    if let r = json["rank"] as? Double { self?.userRank = r }
                    else if let r = json["rank"] as? String { self?.userRank = Double(r) ?? 0 }
                }
            }
            self?.loadNonConsumed()
        }, failure: { [weak self] _ in self?.loadNonConsumed() })
    }

    private func loadNonConsumed() {
        nonConsumedLoaded = false
        consumedLoaded = false
        API().getNonConsumedGadgets(username: username, completion: { [weak self] info, _ in
            if let s = info as? String,
               let arr = (try? JSONSerialization.jsonObject(with: s.utf8Data())) as? [[String: Any]] {
                self?.nonConsumed = arr
                self?.nonConsumedLoaded = true
            }
            self?.loadConsumed()
        }, failure: { [weak self] _ in self?.loadConsumed() })
    }

    private func loadConsumed() {
        API().getConsumedGadgets(username: username, completion: { [weak self] info, _ in
            if let s = info as? String,
               let arr = (try? JSONSerialization.jsonObject(with: s.utf8Data())) as? [[String: Any]] {
                self?.consumed = arr
                self?.consumedLoaded = true
            }
            self?.loadProducts()
        }, failure: { [weak self] _ in self?.loadProducts() })
    }

    private func loadProducts() {
        API().getMarketProducts(completion: { [weak self] info, _ in
            guard let self = self else { return }
            var parsed: [MarketProduct] = []
            let now = Date()
            if let s = info as? String,
               let arr = (try? JSONSerialization.jsonObject(with: s.utf8Data())) as? [[String: Any]] {
                var names: [String: String] = [:]
                for dict in arr { if let id = dict["_id"] as? String { names[id] = dict["name"] as? String } }
                for dict in arr {
                    guard let product = MarketProduct(dict: dict, afitPrice: self.afitPrice) else { continue }
                    // Only active in-game gadgets, like Android
                    guard product.active, product.type == "ingame" else { continue }
                    self.evaluate(product)
                    // A reward is never on sale, whatever its dates (as Android): hidden unless held.
                    product.onSale = MarketAvailability.onSale(dict, now: now)
                    // Out of its sale window a gadget is hidden, unless the user has one to use.
                    guard product.onSale || product.ownershipState != 0 else { continue }
                    product.bundleNames = product.bundleItems.compactMap { names[$0] }
                    parsed.append(product)
                }
            }
            DispatchQueue.main.async {
                self.showLoader(false)
                self.allProducts = parsed
                let saleOn = GadgetDisplay.holidaySaleOn(parsed.filter { !$0.rewardOnly }.map { ($0.specialEvent, $0.saleStart, $0.saleEnd) }, now: now)
                if saleOn && self.holidaySnow.isHidden { self.holidaySnow.start() }
                self.holidaySnow.isHidden = !saleOn
                // A purchase on record has gone through once the bought count has grown past it.
                for product in parsed {
                    guard let owned = product.boughtCopies else { continue }
                    GadgetService.clearSettledPurchase(user: self.username, gadgetId: product.id, ownedCopies: owned)
                }
                self.applyFilter()
                self.resumePendingActions()
            }
        }, failure: { [weak self] _ in
            DispatchQueue.main.async { self?.showLoader(false) }
        })
    }

    // MARK: Requirement + ownership evaluation

    private func evaluate(_ product: MarketProduct) {
        // Ownership from non-consumed gadgets
        var bought = 0
        for entry in nonConsumed where (entry["gadget"] as? String) == product.id {
            bought += 1
            let status = entry["status"] as? String ?? ""
            product.ownershipState = (status == "active") ? 2 : max(product.ownershipState, 1)
            if status != "active" && !GadgetDisplay.isGivenCopy(entry) { product.hasOwnIdleCopy = true }
            let consumedCount = (entry["posts_consumed"] as? [Any])?.count ?? 0
            product.remainingBoosts = product.validityVal - consumedCount
        }
        product.totalBought = bought
        product.boughtCopies = !(nonConsumedLoaded && consumedLoaded) ? nil
            : GadgetPurchase.boughtCopies(nonConsumed + consumed, gadgetId: product.id)
        // Consumed count for this gadget
        product.totalConsumed = consumed.filter { ($0["gadget"] as? String) == product.id }.count

        // Requirements, by the same rule as the "Available to me" filter (names compared ignoring
        // case and spaces). The Arena one is left to /productBuyCheck.
        let context = availabilityContext()
        var allMet = true
        for i in product.requirements.indices {
            let req = product.requirements[i]
            guard let met = MarketAvailability.requirementMet(item: req.item, level: req.level, count: req.count,
                                                              isAfit: req.isAfit, context: context) else { continue }
            product.requirements[i].met = met
            if !met { allMet = false }
        }
        product.allReqtsMet = allMet
    }

    // MARK: Actions

    /// Settles actions an earlier visit left unconfirmed (e.g. the app closed mid-purchase).
    private func resumePendingActions() {
        GadgetService.resumePending(user: username) { [weak self] ok, message in
            if ok { self?.loadEverything() }
            if let message = message { self?.showAlertWith(title: nil, message: message) }
        }
    }

    private func finish(_ product: MarketProduct, ok: Bool, message: String?, newState: Int?, success: String) {
        showLoader(false)
        if ok {
            // Its buy check may answer differently now (e.g. the per-person limit is reached).
            MarketBuyCheckCache.shared.forget(user: username, gadgetId: product.id)
            // A buy (nil) never downgrades an active gadget: Buy now shows on owned ones too.
            product.ownershipState = newState ?? max(product.ownershipState, 1)
            tableView.reloadData()
            showAlertWith(title: Copy.text("gadget_success_title", "Success"), message: success)
            loadEverything()   // balances, boosts and states as the server now sees them
        } else {
            tableView.reloadData()
            showAlertWith(title: nil, message: message ?? GadgetText.failed)
        }
    }

    /// GET /productBuyCheck/:user/:product before anything is signed, so a gadget that is sold
    /// out or off sale is refused before payment. A HIVE payment goes on chain and a refusal
    /// after it needs a refund, so it waits for an explicit ok (Mohammad, 2026-12-18, as on
    /// Android); an AFIT buy goes ahead without an answer, since its confirm still checks.
    private func checkBuyable(_ product: MarketProduct, paysOnChain: Bool = false, then go: @escaping () -> Void) {
        guard let url = URL(string: "https://api.actifit.io/productBuyCheck/" + HiveURL.component(username) + "/"
                                + HiveURL.component(product.id)) else { return paysOnChain ? showToast(message: HiveText.network) : go() }
        showLoader(true)
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        let user = username
        URLSession.shared.dataTask(with: request) { data, response, _ in
            let json = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
            // The filter reuses this answer rather than asking again (shared 60-a-minute limit).
            MarketBuyCheckCache.shared.store(user: user, gadgetId: product.id, buyable: MarketViewController.buyCheckAnswer(data, response))
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.showLoader(false)
                let ok = json?["ok"] as? Bool
                guard let j = json, ok == false else {
                    return paysOnChain && ok != true ? self.showToast(message: HiveText.network) : go()
                }
                let why = GadgetReply.serverText(j) ?? GadgetReply.refusal(j["reason"] as? String ?? "")
                    ?? GadgetText.buyUnavailable
                self.showToast(message: why)
                self.loadEverything()
            }
        }.resume()
    }

    private func buyWithAfit(_ product: MarketProduct) {
        let settling = GadgetService.hasUnresolvedPurchase(user: username, gadgetId: product.id)
        guard settling || product.priceAfit <= afitBalance else { showToast(message: Copy.text("gadget_not_enough_afit", "You don't have enough AFIT")); return }
        if !settling {
            return confirmIfOwned(product) { [weak self] in self?.checkBuyable(product) { self?.payAfit(product) } }
        }
        payAfit(product)
    }

    /// Buy stays visible on an owned gadget (gift copies don't count toward the per-person
    /// limit; /productBuyCheck decides), so a second copy is never bought by a stray tap.
    private func confirmIfOwned(_ product: MarketProduct, then go: @escaping () -> Void) {
        guard product.ownershipState != 0 else { return go() }
        let alert = UIAlertController(title: product.name, message: GadgetText.buyAnother, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: Copy.text("gadget_cancel", "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: Copy.text("gadget_buy", "Buy"), style: .default) { _ in go() })
        present(alert, animated: true)
    }

    private func payAfit(_ product: MarketProduct) {
        showLoader(true)
        boughtCopiesNow(product) { [weak self] owned in
            guard let self = self else { return }
            GadgetService.buyWithAfit(user: self.username, gadgetId: product.id, ownedCopies: owned) { [weak self] ok, message in
                self?.finish(product, ok: ok, message: message, newState: nil, success: GadgetText.purchased)
            }
        }
    }

    /// The bought count read just before signing, not from the last Market load: a copy bought
    /// since (here, on the web or another phone) would make the record look settled. Unknown
    /// (never settled by the count) if either list fails to load.
    private func boughtCopiesNow(_ product: MarketProduct, then go: @escaping (Int) -> Void) {
        func rows(_ info: Any?) -> [[String: Any]]? {
            return (info as? String).flatMap { (try? JSONSerialization.jsonObject(with: $0.utf8Data())) as? [[String: Any]] }
        }
        let done: (Int) -> Void = { owned in DispatchQueue.main.async { go(owned) } }
        let unknown: (NSError) -> Void = { _ in done(GadgetPurchase.unknownCount) }
        API().getNonConsumedGadgets(username: username, completion: { [weak self] info, _ in
            guard let self = self, let live = rows(info) else { return done(GadgetPurchase.unknownCount) }
            API().getConsumedGadgets(username: self.username, completion: { info, _ in
                guard let used = rows(info) else { return done(GadgetPurchase.unknownCount) }
                done(GadgetPurchase.boughtCopies(live + used, gadgetId: product.id))
            }, failure: unknown)
        }, failure: unknown)
    }

    private func buyWithHive(_ product: MarketProduct) {
        let activeKey = UserDefaults.standard.activeKey
        guard !activeKey.isEmpty else { showToast(message: Copy.text("activ_key_error", "Please make sure to set your active key under settings")); return }
        // An earlier HIVE payment that isn't confirmed yet is settled, never paid again.
        if GadgetService.hasUnresolvedPurchase(user: username, gadgetId: product.id) {
            showLoader(true)
            GadgetService.buyWithHive(user: username, gadgetId: product.id, amount: nil, activeKey: activeKey,
                                      ownedCopies: product.boughtCopies ?? GadgetPurchase.unknownCount) { [weak self] ok, message in
                self?.finish(product, ok: ok, message: message, newState: nil, success: GadgetText.purchased)
            }
            return
        }
        confirmIfOwned(product) { [weak self] in
            self?.checkBuyable(product, paysOnChain: true) { self?.priceAndPayHive(product, activeKey: activeKey) }
        }
    }

    private func priceAndPayHive(_ product: MarketProduct, activeKey: String) {
        // Price it at today's rate, read now: the server checks the payment against its current
        // rate, so a figure cached when the screen opened could fall short.
        showLoader(true)
        API().getExchangeAfitPrice(completion: { [weak self] info, _ in
            let rate = (info as? String).flatMap { (try? JSONSerialization.jsonObject(with: $0.utf8Data())) as? [String: Any] }?["afitHiveLastPrice"] as? Double
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.showLoader(false)
                guard let r = rate, let amount = GadgetService.hivePrice(priceAfit: product.priceAfit, rate: r) else {
                    return self.showToast(message: HiveText.network)
                }
                self.afitPrice = r
                self.confirmHivePayment(product, amount: amount, activeKey: activeKey)
            }
        }, failure: { [weak self] _ in
            DispatchQueue.main.async { self?.showLoader(false); self?.showToast(message: HiveText.network) }
        })
    }

    /// Real money, signed with the active key: say exactly what will be paid first.
    private func confirmHivePayment(_ product: MarketProduct, amount: String, activeKey: String) {
        let alert = UIAlertController(title: GadgetText.hiveConfirmTitle,
                                      message: GadgetText.hiveConfirm(amount: amount, gadget: product.name), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: Copy.text("gadget_cancel", "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: GadgetText.hiveConfirmPay, style: .default) { [weak self] _ in
            guard let self = self else { return }
            self.showLoader(true)
            self.boughtCopiesNow(product) { [weak self] owned in
                guard let self = self else { return }
                GadgetService.buyWithHive(user: self.username, gadgetId: product.id, amount: amount, activeKey: activeKey,
                                          ownedCopies: owned) { [weak self] ok, message in
                    self?.finish(product, ok: ok, message: message, newState: nil, success: GadgetText.purchased)
                }
            }
        })
        present(alert, animated: true)
    }

    private func activate(_ product: MarketProduct, benefic: String?) {
        let friend = (benefic ?? "").trimmingCharacters(in: .whitespaces)
        if product.needsFriend && friend.isEmpty {
            showToast(message: product.giftPair ? GadgetText.needsFriend : Copy.text("gadget_enter_friend", "Please enter a friend to reward")); return
        }
        showLoader(true)
        // Only a copy that needs a friend sends one: a name typed into a field that is now hidden
        // must never be signed into another activation.
        GadgetService.activate(user: username, gadgetId: product.id, benefic: product.needsFriend ? friend : "") { [weak self] ok, message in
            self?.finish(product, ok: ok, message: message, newState: 2, success: Copy.text("gadget_activated", "Gadget activated"))
        }
    }

    private func deactivate(_ product: MarketProduct) {
        showLoader(true)
        GadgetService.deactivate(user: username, gadgetId: product.id) { [weak self] ok, message in
            self?.finish(product, ok: ok, message: message, newState: 1, success: Copy.text("gadget_deactivated", "Gadget deactivated"))
        }
    }
}

extension MarketViewController: UITableViewDataSource {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        // An empty filtered list shows emptyFilterView (with Show all) instead of a row.
        if products.isEmpty && availableOnly && !allProducts.isEmpty { return 0 }
        return products.isEmpty ? 1 : products.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard !products.isEmpty else {
            let cell = UITableViewCell(style: .default, reuseIdentifier: "empty")
            cell.textLabel?.text = Copy.text("market_no_gadgets", "No gadgets available")
            cell.textLabel?.textAlignment = .center
            cell.selectionStyle = .none
            return cell
        }
        let cell = tableView.dequeueReusableCell(withIdentifier: "MarketProductCell", for: indexPath) as! MarketProductCell
        let product = products[indexPath.row]
        cell.configure(with: product)
        cell.onBuyAfit = { [weak self] in self?.buyWithAfit(product) }
        cell.onBuyHive = { [weak self] in self?.buyWithHive(product) }
        cell.onActivate = { [weak self] benefic in self?.activate(product, benefic: benefic) }
        cell.onDeactivate = { [weak self] in self?.deactivate(product) }
        return cell
    }
}

// MARK: - Cell

final class MarketProductCell: UITableViewCell {

    var onBuyAfit: (() -> Void)?
    var onBuyHive: (() -> Void)?
    var onActivate: ((String?) -> Void)?
    var onDeactivate: (() -> Void)?

    private let iconView = UIImageView()
    private let nameLabel = UILabel()
    private let starsLabel = UILabel()
    /// Seasonal (specialevent) gadgets: "❄️ Limited", so they don't read like the permanent ones.
    private let limitedLabel = ArenaPaddedLabel()
    private let validityLabel = UILabel()
    private let requirementsLabel = UILabel()
    private let boostsLabel = UILabel()
    private let infoLabel = UILabel()
    private let beneficiaryField = UITextField()
    private let buyAfitBtn = UIButton(type: .system)
    private let buyHiveBtn = UIButton(type: .system)
    private let activateBtn = UIButton(type: .system)
    private let deactivateBtn = UIButton(type: .system)
    private let container = UIStackView()
    private var imageTask: URLSessionDataTask?

    override init(style: UITableViewCellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        buildUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func styleButton(_ b: UIButton, color: UIColor) {
        b.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        b.titleLabel?.numberOfLines = 2
        b.titleLabel?.textAlignment = .center
        b.setTitleColor(.white, for: .normal)
        b.backgroundColor = color
        b.layer.cornerRadius = 6
        b.contentEdgeInsets = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
    }

    private func buildUI() {
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconView.widthAnchor.constraint(equalToConstant: 60).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 60).isActive = true

        nameLabel.font = .systemFont(ofSize: 17, weight: .bold)
        nameLabel.numberOfLines = 0
        starsLabel.font = .systemFont(ofSize: 14)
        starsLabel.textColor = .systemOrange
        validityLabel.font = .systemFont(ofSize: 13)
        limitedLabel.text = "❄️ Limited"
        limitedLabel.insets = UIEdgeInsets(top: 2, left: 8, bottom: 2, right: 8)
        limitedLabel.font = .systemFont(ofSize: 12, weight: .bold)
        limitedLabel.textColor = .white
        limitedLabel.backgroundColor = UIColor(red: 0.08, green: 0.5, blue: 0.29, alpha: 1)
        limitedLabel.layer.cornerRadius = 9
        limitedLabel.clipsToBounds = true
        limitedLabel.isHidden = true
        validityLabel.textColor = .darkGray

        let header = UIStackView(arrangedSubviews: [iconView, {
            let v = UIStackView(arrangedSubviews: [limitedLabel, nameLabel, starsLabel, validityLabel])
            v.alignment = .leading
            v.axis = .vertical; v.spacing = 2
            return v
        }()])
        header.axis = .horizontal
        header.spacing = 12
        header.alignment = .center

        [requirementsLabel, boostsLabel, infoLabel].forEach {
            $0.font = .systemFont(ofSize: 13)
            $0.numberOfLines = 0
        }
        boostsLabel.textColor = .systemGreen
        infoLabel.textColor = .gray

        beneficiaryField.placeholder = GadgetText.friendToReward
        beneficiaryField.borderStyle = .roundedRect
        beneficiaryField.autocapitalizationType = .none
        beneficiaryField.autocorrectionType = .no
        beneficiaryField.font = .systemFont(ofSize: 14)

        // Android renders both buy buttons in the brand red (#FF112D); match it
        // instead of the off-brand blue/indigo.
        styleButton(buyAfitBtn, color: .primaryRedColor())
        styleButton(buyHiveBtn, color: .primaryRedColor())
        styleButton(activateBtn, color: .systemGreen)
        styleButton(deactivateBtn, color: .systemRed)
        activateBtn.setTitle(Copy.text("activate_gadget", "Activate"), for: .normal)
        deactivateBtn.setTitle(Copy.text("deactivate_gadget", "Deactivate"), for: .normal)
        buyAfitBtn.addTarget(self, action: #selector(buyAfitTapped), for: .touchUpInside)
        buyHiveBtn.addTarget(self, action: #selector(buyHiveTapped), for: .touchUpInside)
        activateBtn.addTarget(self, action: #selector(activateTapped), for: .touchUpInside)
        deactivateBtn.addTarget(self, action: #selector(deactivateTapped), for: .touchUpInside)

        let buttonRow = UIStackView(arrangedSubviews: [buyAfitBtn, buyHiveBtn, activateBtn, deactivateBtn])
        buttonRow.axis = .horizontal
        buttonRow.spacing = 8
        buttonRow.distribution = .fillEqually

        container.axis = .vertical
        container.spacing = 8
        container.translatesAutoresizingMaskIntoConstraints = false
        [header, requirementsLabel, boostsLabel, infoLabel, beneficiaryField, buttonRow].forEach { container.addArrangedSubview($0) }

        contentView.addSubview(container)
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            container.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            container.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            container.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12)
        ])
        let sep = UIView()
        sep.backgroundColor = UIColor(white: 0.9, alpha: 1)
        sep.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(sep)
        NSLayoutConstraint.activate([
            sep.heightAnchor.constraint(equalToConstant: 1),
            sep.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            sep.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        // A reused cell must not carry one gadget's friend name into another's activation.
        beneficiaryField.text = nil
    }

    func configure(with product: MarketProduct) {
        nameLabel.text = product.name
        // As Android: no "Limited" line on a seasonal gadget that isn't on sale (a reward, or a kept copy).
        limitedLabel.isHidden = !product.specialEvent || !product.onSale
        limitedLabel.text = GadgetDisplay.limitedLine(lastDay: product.saleEnd.map { GadgetDisplay.saleDay(GadgetDisplay.lastSaleMoment($0)) })
        starsLabel.text = String(repeating: "★", count: max(product.level, 0))
        validityLabel.text = GadgetDisplay.validity(span: product.validitySpan, unit: product.validityUnit)
            .map { Copy.format("gadget_valid", "Valid: %1$@", $0) }

        // Requirements with check/cross
        if product.requirements.isEmpty {
            requirementsLabel.text = Copy.text("gadget_no_requirements", "No Requirements")
            requirementsLabel.textColor = .darkGray
        } else {
            let lines = product.requirements.map {
                (GadgetDisplay.checkedByServer(item: $0.item) ? "• " : $0.met ? "✓ " : "✗ ") + $0.displayText
            }
            requirementsLabel.attributedText = nil
            requirementsLabel.textColor = .darkGray
            requirementsLabel.text = lines.joined(separator: "\n")
        }

        var boostLines: [String] = []
        if product.rewardOnly { boostLines.append(GadgetDisplay.rewardOnlyLine()) }
        if let limit = GadgetDisplay.limitLine(product.maxPerUser) { boostLines.append(limit) }
        boostLines += product.boosts.map { $0.displayText }
        if product.giftPair { boostLines.append(GadgetDisplay.giftLine()) }
        if product.grantsBadge { boostLines.append(GadgetDisplay.badgeLine(product.name)) }
        if !product.bundleNames.isEmpty { boostLines.append(GadgetDisplay.bundleLine(product.bundleNames)) }
        boostsLabel.text = boostLines.joined(separator: "\n")
        boostsLabel.isHidden = boostLines.isEmpty

        var infoBits: [String] = []
        if product.totalBought > 0 { infoBits.append(Copy.format("gadget_owned", "Owned: %1$ld", product.totalBought)) }
        if product.totalConsumed > 0 { infoBits.append(Copy.format("gadget_consumed", "Consumed: %1$ld", product.totalConsumed)) }
        if product.ownershipState != 0 { infoBits.append(Copy.text("remaining_boosts", "Remaining boosts") + ": \(product.remainingBoosts)") }
        infoLabel.text = infoBits.joined(separator: "   •   ")
        infoLabel.isHidden = infoBits.isEmpty

        // Prices
        buyAfitBtn.setTitle(Copy.text("buy_now", "Buy Now") + "\n\(formatted(product.priceAfit)) AFIT", for: .normal)
        buyHiveBtn.setTitle(Copy.text("buy_now", "Buy Now") + "\n\(formatted(product.priceHive)) HIVE", for: .normal)

        // State-driven button visibility
        let bought = product.ownershipState == 1
        let active = product.ownershipState == 2
        // Owning a copy doesn't hide Buy: /productBuyCheck decides at the tap.
        buyAfitBtn.isHidden = !product.onSale
        buyHiveBtn.isHidden = !product.onSale || product.priceHive <= 0
        activateBtn.isHidden = !bought
        deactivateBtn.isHidden = !active
        beneficiaryField.isHidden = !(bought && product.needsFriend)
        beneficiaryField.placeholder = product.giftPair ? Copy.text("gadget_friend_gift_placeholder", "Friend to gift a copy to") : GadgetText.friendToReward

        // Eligibility gates the buy buttons
        let enabled = product.allReqtsMet
        [buyAfitBtn, buyHiveBtn].forEach { $0.isEnabled = enabled; $0.alpha = enabled ? 1.0 : 0.4 }

        loadImage(name: product.image)
    }

    private func formatted(_ value: Double) -> String {
        return String(format: "%g", (value * 1000).rounded() / 1000)
    }

    private func loadImage(name: String) {
        iconView.image = nil
        imageTask?.cancel()
        guard let url = GadgetDisplay.imageURL(name) else { return }
        imageTask = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data = data, let image = UIImage(data: data) else { return }
            DispatchQueue.main.async { self?.iconView.image = image }
        }
        imageTask?.resume()
    }

    @objc private func buyAfitTapped() { onBuyAfit?() }
    @objc private func buyHiveTapped() { onBuyHive?() }
    @objc private func activateTapped() { onActivate?(beneficiaryField.text) }
    @objc private func deactivateTapped() { onDeactivate?() }
}
