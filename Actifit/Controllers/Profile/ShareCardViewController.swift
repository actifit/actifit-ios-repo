//
//  ShareCardViewController.swift
//  Actifit
//
//  The share screen, as Android's ShareAchievementActivity: a preview of the card that is shared
//  as an image, with live snow falling over it while the user has a holiday gadget (the card
//  then has the glass globe for a Snow Globe), and a Share button.
//

import UIKit

final class ShareCardViewController: UIViewController {
    private let user: String
    private let steps: Int
    private let rank: String
    private var avatar: UIImage?
    private var festive = false
    private var globe = false

    private let cardView = UIImageView()
    private let snow = HolidaySnowView()
    private let shareButton = UIButton(type: .system)

    /// `holiday` is (seasonal gadget active, Snow Globe showing) when the caller already knows it,
    /// so the right card shows at once; nil checks it here first, with Share off until then.
    private var holidayKnown: Bool

    init(user: String, steps: Int, rank: String, avatar: UIImage?, holiday: (Bool, Bool)? = nil) {
        self.user = user.byTrimming(string: "@")
        self.steps = steps
        self.rank = rank.isEmpty ? "—" : rank
        self.avatar = avatar
        holidayKnown = holiday != nil
        if let (seasonal, globe) = holiday {
            festive = seasonal || globe
            self.globe = globe
        }
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Opens the screen over `from`, with its own bar and a Close button.
    static func present(from: UIViewController, user: String, steps: Int, rank: String, avatar: UIImage?,
                        holiday: (Bool, Bool)? = nil) {
        let nav = UINavigationController(rootViewController: ShareCardViewController(user: user, steps: steps, rank: rank,
                                                                                      avatar: avatar, holiday: holiday))
        nav.modalPresentationStyle = .fullScreen
        from.present(nav, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = Copy.text("share_screen_title", "Share Your Success!")
        view.backgroundColor = UIColor(white: 0.96, alpha: 1)
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: Copy.text("share_close", "Close"), style: .plain,
                                                           target: self, action: #selector(closeTapped))

        for v in [cardView, snow] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            v.layer.cornerRadius = 18
            v.clipsToBounds = true
            view.addSubview(v)
        }
        cardView.contentMode = .scaleAspectFill
        cardView.isAccessibilityElement = true
        snow.flakeColor = UIColor(white: 1, alpha: 0.9)
        snow.isHidden = true

        let note = UILabel()
        note.text = Copy.text("share_card_note", "This card will be shared as an image.")
        note.font = .systemFont(ofSize: 14)
        note.textColor = UIColor(white: 0.4, alpha: 1)
        note.textAlignment = .center
        note.numberOfLines = 0
        note.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(note)

        shareButton.setTitle(Copy.text("share_card_button", "Share"), for: .normal)
        shareButton.setTitleColor(.white, for: .normal)
        shareButton.titleLabel?.font = .systemFont(ofSize: 17, weight: .bold)
        shareButton.backgroundColor = UIColor(red: 1, green: 0.067, blue: 0.176, alpha: 1)
        shareButton.layer.cornerRadius = 26
        shareButton.translatesAutoresizingMaskIntoConstraints = false
        shareButton.addTarget(self, action: #selector(shareTapped), for: .touchUpInside)
        view.addSubview(shareButton)

        let guide = view.safeAreaLayoutGuide
        let fullWidth = cardView.widthAnchor.constraint(equalTo: guide.widthAnchor, constant: -40)
        // Above the image view's own size (the 1080 pt card), which would widen it past the screen.
        fullWidth.priority = UILayoutPriority(999)
        cardView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cardView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: guide.topAnchor, constant: 24),
            cardView.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            fullWidth,
            cardView.widthAnchor.constraint(lessThanOrEqualToConstant: 440),
            cardView.heightAnchor.constraint(equalTo: cardView.widthAnchor),
            // Room for the note and the button below on short screens.
            cardView.bottomAnchor.constraint(lessThanOrEqualTo: note.topAnchor, constant: -16),
            snow.topAnchor.constraint(equalTo: cardView.topAnchor),
            snow.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),
            snow.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            snow.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            note.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 24),
            note.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -24),
            note.bottomAnchor.constraint(equalTo: shareButton.topAnchor, constant: -16),
            shareButton.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 24),
            shareButton.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -24),
            shareButton.heightAnchor.constraint(equalToConstant: 52),
            shareButton.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -20)
        ])

        render()
        showSnow()
        if !holidayKnown {
            shareButton.isEnabled = false
            shareButton.alpha = 0.5
            HolidaySnow.status(user: user) { [weak self] seasonal, globe in
                guard let self = self else { return }
                self.festive = seasonal || globe
                self.globe = globe
                self.render()
                self.showSnow()
                self.shareButton.isEnabled = true
                self.shareButton.alpha = 1
            }
        }
        if avatar == nil { loadAvatar() }
    }

    private var stepsText: String {
        return NumberFormatter.localizedString(from: NSNumber(value: steps), number: .decimal)
    }

    private func showSnow() {
        snow.isHidden = !festive
        if festive { snow.start() }
    }

    private func render() {
        cardView.image = HolidaySnowView.card(user: user, steps: steps, rank: rank, avatar: avatar, globe: globe, festive: festive)
        cardView.accessibilityLabel = "@\(user), \(stepsText) steps today, rank \(rank)"
    }

    private func loadAvatar() {
        guard HiveURL.isAccountName(user),
              let url = URL(string: "https://images.hive.blog/u/\(user)/avatar") else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let image = data.flatMap(UIImage.init(data:)) else { return }
            DispatchQueue.main.async {
                guard let self = self, self.avatar == nil else { return }
                self.avatar = image
                self.render()
            }
        }.resume()
    }

    @objc private func shareTapped() {
        guard let image = cardView.image else { return }
        let text = "I've done \(stepsText) steps today on Actifit! 🏃 Rank \(rank)."
        let vc = UIActivityViewController(activityItems: [image, text], applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = shareButton
        vc.popoverPresentationController?.sourceRect = shareButton.bounds
        present(vc, animated: true)
    }

    @objc private func closeTapped() {
        dismiss(animated: true)
    }
}
