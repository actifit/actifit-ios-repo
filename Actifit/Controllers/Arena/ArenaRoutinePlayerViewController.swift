//
//  ArenaRoutinePlayerViewController.swift
//  Actifit
//
//  Guided routine player (Android ArenaRoutinePlayerActivity): one move per screen with a
//  progress bar, Back / Next and the safety note. Purely client-side: stepping through moves
//  records nothing. On the last move, when a check-in is possible today, the primary button
//  is "Finish & mark today done" and hands off to the check-in through `onFinish(true)`.
//

import ImageIO
import UIKit

/// A move's animated loop (a 4 s GIF from the asset catalog, "arena_loop_<key>"), decoded frame
/// by frame with ImageIO so only the current frame is held in memory. Shows the still picture
/// ("arena_move_<key>", the loop's first frame) while stopped, while Reduce Motion is on, or if
/// the loop is missing. Callers play only what is on screen.
final class ArenaMoveLoopView: UIImageView {

    /// The loops' card colour (#FDECEF), so the square GIF blends into its rounded box.
    static let background = UIColor(red: 253 / 255.0, green: 236 / 255.0, blue: 239 / 255.0, alpha: 1)

    private var key = ""
    /// Bumped to stop the running animation: its frame callback checks it and stops itself.
    private var generation = 0
    private(set) var isPlaying = false

    func show(key: String) {
        stop()
        self.key = key
        image = UIImage(named: "arena_move_" + key)
    }

    func play() {
        guard !isPlaying, !key.isEmpty, !UIAccessibilityIsReduceMotionEnabled(),
              let data = NSDataAsset(name: "arena_loop_" + key)?.data else { return }
        isPlaying = true
        generation += 1
        let run = generation
        // The block runs on the main queue, once per frame, looping as the GIF says (forever).
        let status = CGAnimateImageDataWithBlock(data as CFData, nil) { [weak self] _, frame, stop in
            guard let self = self, self.generation == run else {
                stop.pointee = true
                return
            }
            self.image = UIImage(cgImage: frame)
        }
        if status != noErr { isPlaying = false }
    }

    func stop() {
        generation += 1
        guard isPlaying else { return }
        isPlaying = false
        image = UIImage(named: "arena_move_" + key)
    }
}

final class ArenaRoutinePlayerViewController: UIViewController {

    private let routine: ArenaRoutine
    private var index: Int
    private let canCheckIn: Bool
    /// Called after the player is dismissed; true when the user asked to mark today done.
    private let onFinish: (_ checkIn: Bool) -> Void

    private let brandRed = UIColor.primaryRedColor()
    private let countLabel = UILabel()
    private let leftLabel = UILabel()
    private let bar = UIStackView()
    private let art = ArenaMoveLoopView()
    private let focusLabel = UILabel()
    private let nameLabel = UILabel()
    private let repsLabel = UILabel()
    private let cuesLabel = UILabel()
    private let safetyLabel = ArenaPaddedLabel()
    private let backButton = UIButton(type: .system)
    private let nextButton = UIButton(type: .system)

    init(routine: ArenaRoutine, start: Int, canCheckIn: Bool, onFinish: @escaping (_ checkIn: Bool) -> Void) {
        self.routine = routine
        self.index = max(0, min(start, routine.moves.count - 1))
        self.canCheckIn = canCheckIn
        self.onFinish = onFinish
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var preferredStatusBarStyle: UIStatusBarStyle { return .darkContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        buildUI()
        render()
        NotificationCenter.default.addObserver(self, selector: #selector(reduceMotionChanged),
                                               name: .UIAccessibilityReduceMotionStatusDidChange, object: nil)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        art.play()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        art.stop()
    }

    @objc private func reduceMotionChanged() {
        art.stop()
        if viewIfLoaded?.window != nil { art.play() }
    }

    private func render() {
        let m = routine.moves[index]
        let total = routine.moves.count
        countLabel.text = ArenaText.moveOf(index + 1, total)
        leftLabel.text = ArenaText.minLeft(routine.minutesLeft(from: index))
        for (i, seg) in bar.arrangedSubviews.enumerated() {
            seg.backgroundColor = i <= index ? brandRed : UIColor(white: 0.88, alpha: 1)
        }
        art.show(key: m.key)
        if viewIfLoaded?.window != nil { art.play() }
        art.accessibilityLabel = m.name
        art.accessibilityIdentifier = "arenaPlayerArt"
        focusLabel.text = m.focus.uppercased()
        nameLabel.text = m.name
        repsLabel.text = m.reps
        cuesLabel.text = m.cues.map { "•  " + $0 }.joined(separator: "\n")
        safetyLabel.text = "⚠  " + routine.safety

        backButton.isEnabled = index > 0
        backButton.alpha = index > 0 ? 1 : 0.4
        let last = index == total - 1
        nextButton.setTitle(!last ? ArenaText.routineNext : (canCheckIn ? ArenaText.routineFinishCheckin : ArenaText.routineFinish),
                            for: .normal)
        nextButton.accessibilityIdentifier = last ? "arenaPlayerFinish" : "arenaPlayerNext"
    }

    @objc private func backTapped() {
        guard index > 0 else { return }
        index -= 1
        render()
    }

    @objc private func nextTapped() {
        if index < routine.moves.count - 1 {
            index += 1
            render()
        } else {
            finish(checkIn: canCheckIn)
        }
    }

    @objc private func closeTapped() { finish(checkIn: false) }

    private func finish(checkIn: Bool) {
        let done = onFinish
        dismiss(animated: true) { done(checkIn) }
    }

    // MARK: - Layout

    private func buildUI() {
        let close = UIButton(type: .system)
        close.setImage(UIImage(systemName: "xmark"), for: .normal)
        close.tintColor = .darkGray
        close.accessibilityLabel = ArenaText.routineClose
        close.accessibilityIdentifier = "arenaPlayerClose"
        close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        close.widthAnchor.constraint(equalToConstant: 40).isActive = true
        close.heightAnchor.constraint(equalToConstant: 40).isActive = true

        countLabel.font = .systemFont(ofSize: 15, weight: .bold)
        leftLabel.font = .systemFont(ofSize: 13)
        leftLabel.textColor = .gray
        leftLabel.textAlignment = .natural
        let top = UIStackView(arrangedSubviews: [close, countLabel, UIView(), leftLabel])
        top.spacing = 8
        top.alignment = .center

        bar.axis = .horizontal
        bar.spacing = 6
        bar.distribution = .fillEqually
        bar.heightAnchor.constraint(equalToConstant: 6).isActive = true
        for _ in routine.moves {
            let seg = UIView()
            seg.layer.cornerRadius = 3
            bar.addArrangedSubview(seg)
        }

        art.contentMode = .scaleAspectFit
        art.isAccessibilityElement = true
        art.backgroundColor = ArenaMoveLoopView.background
        art.layer.cornerRadius = 16
        art.clipsToBounds = true
        art.heightAnchor.constraint(equalTo: art.widthAnchor, multiplier: 0.75).isActive = true

        focusLabel.font = .systemFont(ofSize: 12, weight: .bold)
        focusLabel.textColor = brandRed
        nameLabel.font = .systemFont(ofSize: 24, weight: .bold)
        nameLabel.numberOfLines = 0
        repsLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        repsLabel.textColor = UIColor(white: 0.25, alpha: 1)
        cuesLabel.font = .systemFont(ofSize: 16)
        cuesLabel.textColor = UIColor(white: 0.2, alpha: 1)
        cuesLabel.numberOfLines = 0
        safetyLabel.font = .systemFont(ofSize: 14, weight: .medium)
        safetyLabel.textColor = UIColor(red: 0.45, green: 0.3, blue: 0, alpha: 1)
        safetyLabel.backgroundColor = UIColor(red: 1, green: 0.96, blue: 0.85, alpha: 1)
        safetyLabel.numberOfLines = 0
        safetyLabel.layer.cornerRadius = 10
        safetyLabel.clipsToBounds = true

        let body = UIStackView(arrangedSubviews: [art, focusLabel, nameLabel, repsLabel, cuesLabel, safetyLabel])
        body.axis = .vertical
        body.spacing = 8
        body.setCustomSpacing(16, after: art)
        body.setCustomSpacing(14, after: repsLabel)
        body.setCustomSpacing(16, after: cuesLabel)
        body.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        scroll.addSubview(body)

        for (b, title, filled) in [(backButton, ArenaText.routineBack, false), (nextButton, ArenaText.routineNext, true)] {
            b.setTitle(title, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 16, weight: .bold)
            b.titleLabel?.adjustsFontSizeToFitWidth = true
            b.titleLabel?.minimumScaleFactor = 0.7
            b.layer.cornerRadius = 12
            b.heightAnchor.constraint(equalToConstant: 50).isActive = true
            b.backgroundColor = filled ? brandRed : .white
            b.setTitleColor(filled ? .white : brandRed, for: .normal)
            b.layer.borderColor = brandRed.cgColor
            b.layer.borderWidth = filled ? 0 : 1.5
            b.contentEdgeInsets = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        }
        backButton.accessibilityIdentifier = "arenaPlayerBack"
        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        nextButton.addTarget(self, action: #selector(nextTapped), for: .touchUpInside)
        let buttons = UIStackView(arrangedSubviews: [backButton, nextButton])
        buttons.spacing = 12
        buttons.distribution = .fill
        backButton.widthAnchor.constraint(equalTo: nextButton.widthAnchor, multiplier: 0.5).isActive = true

        let header = UIStackView(arrangedSubviews: [top, bar])
        header.axis = .vertical
        header.spacing = 10
        header.translatesAutoresizingMaskIntoConstraints = false
        buttons.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(header)
        view.addSubview(scroll)
        view.addSubview(buttons)

        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: g.topAnchor, constant: 6),
            header.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 12),
            header.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 14),
            scroll.leadingAnchor.constraint(equalTo: g.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: g.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -10),
            body.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            body.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -12),
            body.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 20),
            body.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -20),
            body.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40),
            buttons.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 16),
            buttons.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -16),
            buttons.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -10)
        ])
    }
}
