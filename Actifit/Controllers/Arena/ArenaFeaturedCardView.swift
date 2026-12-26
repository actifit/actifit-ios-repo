//
//  ArenaFeaturedCardView.swift
//  Actifit
//
//  The big card at the top of the Arena's Open tab (the website's arena-feature block and
//  Android's arena_featured_card): art with a live/upcoming chip, title and countdown,
//  tagline, dates, prizes, and a line that depends on whether the user has joined. Which
//  challenge it shows is ArenaFeatured.pick; this view only draws it.
//

import UIKit

final class ArenaFeaturedCardView: UIView {

    var onTap: (() -> Void)?

    private let card = UIView()
    private let art = UIImageView()
    private let stateChip = ArenaPaddedLabel()
    private let joinedPill = ArenaPaddedLabel()
    private let titleLabel = UILabel()
    private let countdownLabel = UILabel()
    private let taglineLabel = UILabel()
    private let datesLabel = UILabel()
    private let prizeLabel = UILabel()
    private let lineLabel = UILabel()

    private(set) var challengeId: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = .systemBackground
        card.layer.cornerRadius = 16
        card.layer.borderWidth = 1.5
        card.layer.borderColor = UIColor.primaryRedColor().withAlphaComponent(0.35).cgColor
        card.clipsToBounds = true
        addSubview(card)

        art.translatesAutoresizingMaskIntoConstraints = false
        art.contentMode = .scaleAspectFill
        art.clipsToBounds = true
        art.backgroundColor = .secondarySystemBackground
        card.addSubview(art)

        for chip in [stateChip, joinedPill] {
            chip.translatesAutoresizingMaskIntoConstraints = false
            chip.insets = UIEdgeInsets(top: 0, left: 9, bottom: 0, right: 9)
            chip.font = .systemFont(ofSize: 12, weight: .bold)
            chip.textColor = .white
            chip.layer.cornerRadius = 11
            chip.clipsToBounds = true
            card.addSubview(chip)
        }
        joinedPill.text = "✓ " + ArenaText.joinedShort
        joinedPill.backgroundColor = .primaryGreenColor()

        titleLabel.font = .systemFont(ofSize: 19, weight: .bold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 2
        // Fixed-width digits, so the clock doesn't jitter as it ticks.
        countdownLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .bold)
        countdownLabel.textColor = .primaryRedColor()
        countdownLabel.numberOfLines = 2
        countdownLabel.textAlignment = .natural
        taglineLabel.font = .systemFont(ofSize: 14)
        taglineLabel.textColor = .secondaryLabel
        taglineLabel.numberOfLines = 3
        datesLabel.font = .systemFont(ofSize: 12, weight: .medium)
        datesLabel.textColor = .secondaryLabel
        datesLabel.numberOfLines = 0
        prizeLabel.font = .systemFont(ofSize: 13)
        prizeLabel.textColor = .label
        prizeLabel.numberOfLines = 3
        lineLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        lineLabel.textColor = .primaryRedColor()
        lineLabel.numberOfLines = 0

        let text = UIStackView(arrangedSubviews: [titleLabel, countdownLabel, taglineLabel, datesLabel, prizeLabel, lineLabel])
        text.axis = .vertical
        text.spacing = 5
        text.setCustomSpacing(8, after: countdownLabel)
        text.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(text)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            // The safe area, so the card lines up with the list's cells (inset to it) and stays
            // clear of a camera housing at the side.
            card.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -16),
            art.topAnchor.constraint(equalTo: card.topAnchor),
            art.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            art.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            art.heightAnchor.constraint(equalToConstant: 160),
            stateChip.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            stateChip.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            stateChip.heightAnchor.constraint(equalToConstant: 22),
            joinedPill.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            joinedPill.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
            joinedPill.heightAnchor.constraint(equalToConstant: 22),
            text.topAnchor.constraint(equalTo: art.bottomAnchor, constant: 12),
            text.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            text.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            text.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14)
        ])

        isAccessibilityElement = true
        accessibilityTraits = UIAccessibilityTraitButton | UIAccessibilityTraitUpdatesFrequently  // the countdown changes every second
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func tapped() { onTap?() }

    /// Fills the parts that change only with the challenge. `update` does the clock and state.
    func show(_ c: ArenaChallenge) {
        if challengeId != c.id {
            art.image = nil
            ArenaImageLoader.load(c.artURL, into: art)
        }
        challengeId = c.id
        titleLabel.text = c.title
        taglineLabel.text = c.taglineText
        let start = ArenaFormat.date(c.start), end = ArenaFormat.date(c.end)
        datesLabel.text = "📅 " + start + " – " + end
        let prize = c.prizeText.components(separatedBy: "\n").first ?? ""
        prizeLabel.text = prize.isEmpty ? nil : "🏆 " + ArenaText.featuredPrizes(prize)
        prizeLabel.isHidden = prize.isEmpty
    }

    /// Live or upcoming, the countdown to the start or the end, and the line under the card.
    /// `joined` is nil while the membership is not known yet, so "Free to join" never flips to
    /// "You're in" a moment later.
    func update(_ c: ArenaChallenge, joined: Bool?, now: Date) {
        let upcoming = ArenaFeatured.isUpcoming(c, now: now)
        stateChip.text = upcoming ? ArenaText.upcoming : "● " + ArenaText.featuredLive
        stateChip.backgroundColor = upcoming ? .systemOrange : .primaryRedColor()
        joinedPill.isHidden = joined != true
        let clock = ArenaFormat.countdown(upcoming ? c.start : c.end)
        countdownLabel.text = clock.isEmpty ? nil : (upcoming ? ArenaText.startsInClock(clock) : ArenaText.endsInClock(clock))
        countdownLabel.isHidden = clock.isEmpty
        if let joined = joined {
            lineLabel.text = ArenaText.featuredLine(ArenaFeatured.line(joined: joined, upcoming: upcoming, routine: c.isRoutine))
            lineLabel.alpha = 1
        } else {
            // keep the line's height so the card doesn't jump when the answer lands
            lineLabel.text = " "
            lineLabel.alpha = 0
        }
        accessibilityLabel = [stateChip.text, c.title, countdownLabel.text, taglineLabel.text, datesLabel.text,
                              prizeLabel.text, joined == nil ? nil : lineLabel.text]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
