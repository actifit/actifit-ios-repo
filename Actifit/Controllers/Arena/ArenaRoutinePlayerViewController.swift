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

extension UIView {
    /// Routine text in English (no full translation) reads left to right in any app language,
    /// as on the web and Android; a translated routine follows the app's direction.
    func arenaRoutineDirection(english: Bool) {
        semanticContentAttribute = english ? .forceLeftToRight : .unspecified
        if let label = self as? UILabel { label.textAlignment = english ? .left : .natural }
    }
}

/// Served move art (animated WebP), kept in Caches/arena_art so a loop downloads once.
/// Main queue only.
enum ArenaArtCache {

    private static let memory = NSCache<NSURL, NSData>()
    private static var waiting: [URL: [(Data?) -> Void]] = [:]

    private static func file(_ url: URL) -> URL? {
        let name = (url.host ?? "") + url.path
        let safe = name.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("arena_art", isDirectory: true).appendingPathComponent(safe)
    }

    static func load(_ url: URL, completion: @escaping (Data?) -> Void) {
        if let data = memory.object(forKey: url as NSURL) { return completion(data as Data) }
        if let f = file(url), let data = try? Data(contentsOf: f) {
            memory.setObject(data as NSData, forKey: url as NSURL)
            return completion(data)
        }
        if waiting[url] != nil { waiting[url]?.append(completion); return }
        waiting[url] = [completion]
        URLSession.shared.dataTask(with: url) { data, response, error in
            let ok = error == nil && ((response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false)
            let body = ok ? data : nil
            if let body = body, let f = file(url) {
                try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? body.write(to: f, options: .atomic)
            }
            DispatchQueue.main.async {
                if let body = body { memory.setObject(body as NSData, forKey: url as NSURL) }
                (waiting.removeValue(forKey: url) ?? []).forEach { $0(body) }
            }
        }.resume()
    }

    /// The first frame, shown while a loop is stopped.
    static func firstFrame(_ data: Data) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let frame = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return UIImage(cgImage: frame)
    }
}

/// A move's animated loop, decoded frame by frame with ImageIO so only the current frame is held
/// in memory: a 4 s GIF from the asset catalog ("arena_loop_<key>"), or for a served routine an
/// animated WebP from its URL. Shows the still picture ("arena_move_<key>", or the loop's first
/// frame) while stopped, while Reduce Motion is on, or if the loop is missing. Callers play only
/// what is on screen.
final class ArenaMoveLoopView: UIImageView {

    /// The loops' card colour (#FDECEF), so the square GIF blends into its rounded box.
    static let background = UIColor(red: 253 / 255.0, green: 236 / 255.0, blue: 239 / 255.0, alpha: 1)

    private var key = ""
    private var remote: URL?
    private var remoteData: Data?
    private var remoteStill: UIImage?
    /// play() was called before the served loop arrived; it starts once it does.
    private var wantsPlay = false
    /// Bumped to stop the running animation: its frame callback checks it and stops itself.
    private var generation = 0
    private(set) var isPlaying = false

    func show(key: String, remote: URL? = nil) {
        stop()
        self.key = key
        self.remote = remote
        remoteData = nil
        remoteStill = nil
        image = still
        guard let remote = remote else { return }
        ArenaArtCache.load(remote) { [weak self] data in
            guard let self = self, self.remote == remote, let data = data else { return }
            self.remoteData = data
            self.remoteStill = ArenaArtCache.firstFrame(data)
            let replay = self.wantsPlay || self.isPlaying
            self.stop()
            if replay { self.play() } else { self.image = self.still }
        }
    }

    /// The served still once it is here; the bundled one for the same key until then (or if the
    /// download fails).
    private var still: UIImage? {
        return remoteStill ?? UIImage(named: "arena_move_" + key)
    }

    func play() {
        guard !isPlaying, !key.isEmpty, !UIAccessibilityIsReduceMotionEnabled() else { return }
        wantsPlay = remote != nil && remoteData == nil
        // Until the served loop arrives, the bundled one for the same key (if there is one).
        guard let data = remoteData ?? NSDataAsset(name: "arena_loop_" + key)?.data else { return }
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
        wantsPlay = false
        guard isPlaying else { return }
        isPlaying = false
        image = still
    }
}

final class ArenaRoutinePlayerViewController: UIViewController {

    private let routine: ArenaRoutine
    private var index: Int
    /// Asked when it matters, not once at open: the day may turn into a rest day mid-routine.
    private let canCheckIn: () -> Bool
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

    // The hold timer, shown for moves dosed as a timed hold.
    private let holdPanel = UIStackView()
    private let holdPhaseLabel = UILabel()
    private let holdClockLabel = UILabel()
    private let holdStartButton = UIButton(type: .system)
    private let holdResetButton = UIButton(type: .system)
    private var holdPlan: ArenaHoldPlan?
    /// Seconds run before the current start; the clock is banked + time since runningSince.
    private var holdBanked: TimeInterval = 0
    private var holdRunningSince: Date?
    private var holdStep = -1
    private var holdTicker: Timer?
    private let haptics = UINotificationFeedbackGenerator()

    init(routine: ArenaRoutine, start: Int, canCheckIn: @escaping () -> Bool, onFinish: @escaping (_ checkIn: Bool) -> Void) {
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
        pauseHold()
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
        art.show(key: m.key, remote: m.loopURL)
        if viewIfLoaded?.window != nil { art.play() }
        art.accessibilityLabel = m.name
        art.accessibilityIdentifier = "arenaPlayerArt"
        focusLabel.text = m.focus.uppercased()
        nameLabel.text = m.name
        repsLabel.text = ArenaText.doseWithRest(m.dose)
        resetHold(m.dose.kind == .hold ? ArenaHoldPlan(m.dose) : nil)
        cuesLabel.text = m.cues.map { "•  " + $0 }.joined(separator: "\n")
        safetyLabel.text = "⚠  " + routine.safety
        safetyLabel.isHidden = routine.safety.isEmpty
        for v in [focusLabel, nameLabel, repsLabel, cuesLabel, safetyLabel] as [UIView] {
            v.arenaRoutineDirection(english: routine.english)
        }

        backButton.isEnabled = index > 0
        backButton.alpha = index > 0 ? 1 : 0.4
        let last = index == total - 1
        nextButton.setTitle(!last ? ArenaText.routineNext : (canCheckIn() ? ArenaText.routineFinishCheckin : ArenaText.routineFinish),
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
            finish(checkIn: canCheckIn())
        }
    }

    @objc private func closeTapped() { finish(checkIn: false) }

    // MARK: - Hold timer

    private var holdElapsed: TimeInterval {
        return holdBanked + (holdRunningSince.map { Date().timeIntervalSince($0) } ?? 0)
    }

    private func resetHold(_ plan: ArenaHoldPlan?) {
        pauseHold()
        holdPlan = plan
        holdBanked = 0
        holdStep = -1
        holdPanel.isHidden = plan == nil
        renderHold()
    }

    @objc private func holdStartTapped() {
        guard let plan = holdPlan else { return }
        if holdRunningSince != nil { return pauseHold() }
        // Start again after finishing.
        if plan.position(after: holdBanked) == nil { holdBanked = 0; holdStep = -1 }
        holdRunningSince = Date()
        haptics.prepare()
        UIApplication.shared.isIdleTimerDisabled = true
        // Common modes, so the clock keeps ticking while the cues are scrolled.
        let ticker = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.renderHold() }
        RunLoop.main.add(ticker, forMode: .commonModes)
        holdTicker = ticker
        renderHold()
    }

    @objc private func holdResetTapped() { resetHold(holdPlan) }

    private func pauseHold() {
        if holdRunningSince != nil { holdBanked = holdElapsed }
        holdRunningSince = nil
        holdTicker?.invalidate()
        holdTicker = nil
        UIApplication.shared.isIdleTimerDisabled = false
        renderHold()
    }

    private func renderHold() {
        guard let plan = holdPlan else { return }
        let running = holdRunningSince != nil
        guard let pos = plan.position(after: holdElapsed) else {
            // Finished.
            if running {
                pauseHold()
                haptics.notificationOccurred(.success)
                UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, ArenaText.holdDone)
            }
            holdPhaseLabel.text = ArenaText.holdDone
            holdClockLabel.text = ArenaHoldClock.text(0)
            holdStartButton.setTitle(ArenaText.holdStart, for: .normal)
            return
        }
        let step = plan.steps[pos.index]
        if running && pos.index != holdStep && holdStep >= 0 {
            haptics.notificationOccurred(.warning)
            UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, phaseText(step.phase, plan))
        }
        if running { holdStep = pos.index }
        holdPhaseLabel.text = phaseText(step.phase, plan)
        holdClockLabel.text = ArenaHoldClock.text(pos.remaining)
        holdClockLabel.textColor = step.phase == .rest || step.phase == .switchSides ? .gray : brandRed
        let fresh = holdBanked == 0 && !running
        holdStartButton.setTitle(running ? ArenaText.holdPause : (fresh ? ArenaText.holdStart : ArenaText.holdResume), for: .normal)
        holdResetButton.isEnabled = !fresh
        holdResetButton.alpha = fresh ? 0.4 : 1
    }

    private func phaseText(_ phase: ArenaHoldPlan.Phase, _ plan: ArenaHoldPlan) -> String {
        switch phase {
        case .hold(let set, let side): return ArenaText.holdSet(set, of: plan.sets, side: side)
        case .switchSides: return ArenaText.holdSwitch
        case .rest: return ArenaText.holdRest
        }
    }

    private func finish(checkIn: Bool) {
        let done = onFinish
        dismiss(animated: true) { done(checkIn) }
    }

    private func buildHoldPanel() {
        holdPhaseLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        holdPhaseLabel.textColor = UIColor(white: 0.3, alpha: 1)
        holdPhaseLabel.textAlignment = .center
        holdPhaseLabel.numberOfLines = 0
        holdPhaseLabel.accessibilityIdentifier = "arenaHoldPhase"
        holdClockLabel.font = .monospacedDigitSystemFont(ofSize: 48, weight: .bold)
        holdClockLabel.textAlignment = .center
        holdClockLabel.accessibilityIdentifier = "arenaHoldClock"
        for (b, filled) in [(holdStartButton, true), (holdResetButton, false)] {
            b.titleLabel?.font = .systemFont(ofSize: 15, weight: .bold)
            b.layer.cornerRadius = 10
            b.heightAnchor.constraint(equalToConstant: 42).isActive = true
            b.backgroundColor = filled ? brandRed : .white
            b.setTitleColor(filled ? .white : brandRed, for: .normal)
            b.layer.borderColor = brandRed.cgColor
            b.layer.borderWidth = filled ? 0 : 1.5
        }
        holdResetButton.setTitle(ArenaText.holdReset, for: .normal)
        holdStartButton.accessibilityIdentifier = "arenaHoldStart"
        holdResetButton.accessibilityIdentifier = "arenaHoldReset"
        holdStartButton.addTarget(self, action: #selector(holdStartTapped), for: .touchUpInside)
        holdResetButton.addTarget(self, action: #selector(holdResetTapped), for: .touchUpInside)
        let buttons = UIStackView(arrangedSubviews: [holdResetButton, holdStartButton])
        buttons.spacing = 10
        holdResetButton.widthAnchor.constraint(equalTo: holdStartButton.widthAnchor, multiplier: 0.6).isActive = true
        holdPanel.axis = .vertical
        holdPanel.spacing = 6
        holdPanel.isLayoutMarginsRelativeArrangement = true
        holdPanel.layoutMargins = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        holdPanel.backgroundColor = UIColor(white: 0.97, alpha: 1)
        holdPanel.layer.cornerRadius = 14
        holdPanel.isHidden = true
        [holdPhaseLabel, holdClockLabel, buttons].forEach { holdPanel.addArrangedSubview($0) }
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
        repsLabel.numberOfLines = 0
        cuesLabel.font = .systemFont(ofSize: 16)
        cuesLabel.textColor = UIColor(white: 0.2, alpha: 1)
        cuesLabel.numberOfLines = 0
        safetyLabel.font = .systemFont(ofSize: 14, weight: .medium)
        safetyLabel.textColor = UIColor(red: 0.45, green: 0.3, blue: 0, alpha: 1)
        safetyLabel.backgroundColor = UIColor(red: 1, green: 0.96, blue: 0.85, alpha: 1)
        safetyLabel.numberOfLines = 0
        safetyLabel.layer.cornerRadius = 10
        safetyLabel.clipsToBounds = true

        buildHoldPanel()
        let body = UIStackView(arrangedSubviews: [art, focusLabel, nameLabel, repsLabel, holdPanel, cuesLabel, safetyLabel])
        body.axis = .vertical
        body.spacing = 8
        body.setCustomSpacing(16, after: art)
        body.setCustomSpacing(14, after: repsLabel)
        body.setCustomSpacing(14, after: holdPanel)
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
