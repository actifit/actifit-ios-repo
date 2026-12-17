//
//  ArenaChallengeViewController.swift
//  Actifit
//
//  One Arena challenge (Android ArenaChallengeActivity): hero, facts, how it works, prizes,
//  standings and a sticky Join / Leave.
//
//  Join/leave is broadcast on-chain and indexed by the backend a few seconds later, so the new
//  state is shown optimistically from ArenaPendingStore until the server agrees.
//
//  Routine challenges (metric routine_completion, e.g. the 14-Day Mobility Challenge, or
//  routine_sessions on a weekly schedule, e.g. Hold Strong on Mon/Wed/Fri) add today's routine
//  (served by routine_id, with levels), a guided player, a progress card with the check-in, and
//  standings by days or sessions completed (see the Routine extension at the bottom). Every
//  other challenge is unchanged.
//

import SafariServices
import UIKit

final class ArenaChallengeViewController: UIViewController {

    /// The board is capped on screen; the viewer's own row is appended if it falls below.
    private static let maxStandingRows = 50

    private let challengeId: String
    private var me = ""
    private var challenge: ArenaChallenge?
    private var standings: [ArenaStandingRow]?
    private var standingsAt: Date?
    private var standingsFailed = false
    private var clock: Timer?
    private var noteUpcoming = false
    private var acting = false
    private var statusOverride: String?
    /// Bumped per load(); an older response arriving late must not overwrite a newer one.
    private var loadGeneration = 0

    // Routine challenges only.
    private var checkin: ArenaCheckinStatus?
    /// Signing the check-in right now.
    private var checkinActing = false
    private var checkinFailed = false
    /// When the check-in being recorded was started (before signing); nil when none is in flight.
    private var recordingSince: Date?
    /// After a confirmed check-in: the day number for the "Day N recorded on Hive" banner.
    private var recordedDay: Int?
    /// Bumped to cancel polling; a poll answer from an older run is dropped.
    private var pollRun = 0
    /// Bumped per status request; an older answer must not overwrite a newer one.
    private var statusSeq = 0
    /// The UTC day the routine UI was last drawn for, so it redraws at 00:00 UTC.
    private var renderedDay = ""
    private let routineChip = UIStackView()
    private let progressCard = UIStackView()
    private let progressDayLabel = UILabel()
    private let progressGrid = UIStackView()
    private let statsRow = UIStackView()
    private let checkinBanner = ArenaChallengeViewController.calloutLabel()
    /// Share your check-in: offered once today's check-in is recorded, until it is shared.
    private let shareButton = UIButton(type: .system)
    private let shareDone = ArenaChallengeViewController.calloutLabel()
    private let inviteButton = UIButton(type: .system)
    private let inviteNote = UILabel()
    /// Kept for the day, so reopening continues the same reply (never a second one).
    private var shareComposer: ArenaShareViewController?
    private var shareComposerKey = ""
    private let progressLeave = UIButton(type: .system)
    private let routineSection = UIStackView()
    private let routineMinutesLabel = UILabel()
    private lazy var routineHeader = sectionHeader(ArenaText.todaysRoutine)
    private let routineMoves = UIStackView()
    private let routineSafety = ArenaPaddedLabel()
    /// The move cards' animated loops; only the ones on screen play.
    private var moveLoops: [ArenaMoveLoopView] = []
    /// Served content for the challenge's routine_id; nil until loaded, and for older challenges.
    private var routineDoc: ArenaRoutineDoc?
    private var routineLoadFailed = false
    /// What the move list was built for; rebuilt when the routine, level or language changes.
    private var builtRoutineKey = ""
    /// The levels the picker shows, in segment order.
    private var pickerLevels: [String] = []
    private let routineStatusButton = UIButton(type: .system)
    private let routineStartButton = UIButton(type: .system)
    private let levelPicker = UISegmentedControl()

    private let brandRed = UIColor.primaryRedColor()
    private let scroll = UIScrollView()
    private let content = UIStackView()
    private let spinner = UIActivityIndicatorView(activityIndicatorStyle: .medium)
    private let messageButton = UIButton(type: .system)

    private let hero = UIImageView()
    private let chipsLabel = UILabel()
    private let titleLabel = UILabel()
    private let taglineLabel = UILabel()
    private let participantsLabel = UILabel()
    private let resultLabel = ArenaChallengeViewController.calloutLabel()
    private let myStandingLabel = ArenaChallengeViewController.calloutLabel()
    private let reportNote = ArenaChallengeViewController.calloutLabel()
    private let factsStack = UIStackView()
    private let howLabel = ArenaChallengeViewController.bodyLabel()
    private let prizeLabel = ArenaChallengeViewController.bodyLabel()
    private let badgesLabel = ArenaChallengeViewController.bodyLabel()
    private let fairPlay = ArenaChallengeViewController.bodyLabel()
    private let updatedLabel = UILabel()
    private let standingsEmpty = ArenaChallengeViewController.bodyLabel()
    private let standingsStack = UIStackView()

    private let actionBar = UIView()
    private let actionStatus = UILabel()
    private let actionButton = UIButton(type: .system)

    init(challengeId: String) {
        self.challengeId = challengeId
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var preferredStatusBarStyle: UIStatusBarStyle { return .darkContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        buildUI()
        scroll.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(reduceMotionChanged),
                                               name: .UIAccessibilityReduceMotionStatusDidChange, object: nil)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        updateMoveLoops()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
        // Re-read the user each time: they may have just come back from logging in.
        me = arenaCurrentUser()
        load()
        clock?.invalidate()
        clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        clock?.invalidate()
        clock = nil
        stopPolling()
        moveLoops.forEach { $0.stop() }
    }

    private func tick() {
        renderChips()
        // The moment it starts, the general reminder turns into today's steps.
        if let c = challenge, noteUpcoming, !c.isUpcoming { renderReportNote(c) }
        // A routine's day turns over at 00:00 UTC, and its window opens and closes at exact times.
        if let c = challenge, c.isRoutine, routineRenderKey(c, now: Date()) != renderedDay {
            // Yesterday's failure or "recorded" banner says nothing about the new day. Only a new
            // UTC day clears them: a failure stays shown through the session's closing minute.
            let newDay = !renderedDay.hasPrefix(ArenaLogic.utcDay(Date()) + "|")
            if !renderedDay.isEmpty && newDay && recordingSince == nil {
                checkinFailed = false
                recordedDay = nil
                statusOverride = nil
            }
            renderRoutine()
            renderAction()
            renderStandings()
        }
    }

    private func renderChips() {
        guard let c = challenge else { return }
        chipsLabel.text = [c.recurrenceText, c.tierText ?? "", c.isUpcoming ? ArenaText.upcoming : "", c.liveTimeText]
            .filter { !$0.isEmpty }.joined(separator: "  ·  ")
        chipsLabel.textColor = c.endsWithinADay ? brandRed : .gray
        // Every tick, so the heading turns to "Today's routine" the second the challenge starts.
        routineHeader.text = c.isUpcoming ? ArenaText.theRoutine : ArenaText.todaysRoutine
    }

    // MARK: - Loading

    private func load() {
        if challenge == nil {
            spinner.startAnimating()
            messageButton.isHidden = true
        }
        loadGeneration += 1
        let gen = loadGeneration
        ArenaAPI.challenge(id: challengeId, viewer: me) { [weak self] detail, notFound in
            guard let self = self, gen == self.loadGeneration else { return }
            self.spinner.stopAnimating()
            guard let detail = detail else {
                // Keep showing what we have if only a refresh failed.
                if self.challenge == nil { self.showMessage(notFound ? ArenaText.notFound : ArenaText.detailLoadError, retry: !notFound) }
                return
            }
            self.challenge = detail
            // The "couldn't confirm" note belongs to one load; a failed-action note stays
            // until the next tap.
            if self.statusOverride == ArenaText.pendingExpired { self.statusOverride = nil }
            if ArenaPendingStore.settle(user: self.me, challenge: detail) {
                self.statusOverride = ArenaText.pendingExpired
            }
            self.render()
            if detail.isRoutine {
                self.loadRoutineContent(detail)
                self.loadCheckinStatus()
                self.resumeRecordingIfNeeded()
            }
        }
        ArenaAPI.standings(id: challengeId) { [weak self] rows, computedAt in
            guard let self = self, gen == self.loadGeneration else { return }
            // Failed refresh: keep the board we have rather than claim there is none.
            if rows == nil && self.standings != nil { return }
            // A failed first load is an error, not "no standings yet".
            self.standingsFailed = rows == nil
            self.standings = rows
            self.standingsAt = computedAt
            if self.challenge != nil { self.renderStandings() }
        }
    }

    private func showMessage(_ text: String, retry: Bool) {
        scroll.isHidden = true
        actionBar.isHidden = true
        messageButton.setTitle(text, for: .normal)
        messageButton.isEnabled = retry
        messageButton.isHidden = false
    }

    @objc private func retryTapped() { load() }

    // MARK: - Rendering

    private func render() {
        guard let c = challenge else { return }
        messageButton.isHidden = true
        scroll.isHidden = false

        ArenaImageLoader.load(c.artURL, into: hero)
        routineChip.isHidden = !c.isRoutine
        renderChips()
        titleLabel.text = c.title
        taglineLabel.text = c.taglineText
        participantsLabel.text = ArenaText.participants(c.participantCount ?? 0)

        factsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (label, value) in [(ArenaText.length, c.durationText), (ArenaText.scoredBy, c.scoredByText),
                               (ArenaText.starts, ArenaFormat.date(c.start)), (ArenaText.ends, ArenaFormat.date(c.end))]
            where !value.isEmpty {
            factsStack.addArrangedSubview(factRow(label, value))
        }

        howLabel.text = c.howItWorksText
        prizeLabel.text = c.prizeText
        // A routine's prize text already names the badge and its own fair-play line ("badges,
        // not AFIT"); the general lines would contradict it.
        badgesLabel.isHidden = c.offeredBadges.isEmpty || c.isRoutine
        badgesLabel.text = ArenaText.badgeAward + " " + c.offeredBadges.joined(separator: ", ")
        fairPlay.isHidden = c.isRoutine

        // The reminder only helps while there is still something to score; step reports don't
        // score a routine challenge.
        reportNote.isHidden = !ArenaLogic.isJoinable(c.state) || c.isRoutine
        renderReportNote(c)

        if let mine = c.participant(me), let rank = mine.resultRank, rank > 0 {
            resultLabel.text = mine.rewardAfit > 0
                ? ArenaText.yourResult(rank: rank, afit: ArenaFormat.number(mine.rewardAfit))
                : ArenaText.yourResult(rank: rank)
            resultLabel.isHidden = false
        } else {
            resultLabel.isHidden = true
        }

        renderRoutine()
        renderAction()
        renderStandings()
    }

    private func renderAction() {
        guard let c = challenge else { return }
        renderInvite(c)
        if renderRoutineAction(c) { return }
        let m = ArenaPendingStore.membership(user: me, challenge: c)
        let joinable = c.acceptsMembershipChanges

        var status = statusOverride
        if status == nil {
            switch m {
            case .pendingJoin: status = ArenaText.joinPending
            case .pendingLeave: status = ArenaText.leavePending
            case .joined: status = ArenaText.joined
            case .notJoined: status = joinable ? nil : ArenaText.closed
            }
        }
        actionStatus.text = status
        actionStatus.isHidden = status == nil

        // Closed: nothing to do, but a participant still sees that they were in.
        actionButton.isHidden = !joinable
        actionButton.isEnabled = !acting
        let title: String
        if acting { title = ArenaText.working }
        else if me.isEmpty { title = ArenaText.loginToJoin }
        else { title = m.isIn ? ArenaText.leave : ArenaText.join }
        actionButton.setTitle(title, for: .normal)
        let leaving = m.isIn && !me.isEmpty
        actionButton.backgroundColor = acting ? .lightGray : (leaving ? .white : brandRed)
        actionButton.setTitleColor(leaving ? brandRed : .white, for: .normal)
        actionButton.layer.borderWidth = leaving ? 1.5 : 0
        // Undo the routine check-in look if this screen just left a routine challenge.
        actionButton.setTitleColor(nil, for: .disabled)
        actionButton.accessibilityIdentifier = "arenaJoinButton"
        actionBar.isHidden = actionButton.isHidden && actionStatus.isHidden
    }

    @objc private func actionTapped() {
        guard let c = challenge else { return }
        // On a joined routine challenge the action bar is the daily check-in.
        if c.isRoutine && !me.isEmpty && ArenaPendingStore.membership(user: me, challenge: c).isIn {
            checkIn()
            return
        }
        joinOrLeave()
    }

    private func joinOrLeave() {
        guard let c = challenge, !acting, !checkinActing, recordingSince == nil else { return }
        guard !me.isEmpty else {
            // Guests replaced the login screen with the tab bar ("Skip"), so go back to it the
            // way logging out does, and reopen this challenge once they are in.
            ArenaDeepLink.openAfterLogin(c.id)
            let login = UIStoryboard(name: "Login", bundle: nil).instantiateViewController(withIdentifier: "LoginViewController")
            (UIApplication.shared.delegate as? AFAppDelegate)?.window?.rootViewController = login
            return
        }
        let leaving = ArenaPendingStore.membership(user: me, challenge: c).isIn
        let op: ArenaLogic.Op = leaving ? .leave : .join
        let user = me
        let id = c.id
        acting = true
        statusOverride = nil
        // Stored BEFORE sending: if the user leaves mid-request the op may still land, and the
        // next visit must not offer the same action again.
        let previous = ArenaPendingStore.get(user: user, challengeId: id)
        ArenaPendingStore.put(user: user, challengeId: id, op: op)
        ArenaHomeCardView.invalidate()   // membership is changing; the dashboard card must refetch
        renderRoutine()   // greys out the progress card's Leave while this request runs
        renderAction()
        ArenaAPI.send(op, user: user, challengeId: id) { [weak self] ok, ambiguous, message in
            // An unclear broadcast may still land: keep showing it as pending.
            if !ok && !ambiguous {
                // Back to what was pending before this tap (e.g. a join still being indexed),
                // so a failed leave can't make the screen offer that join a second time.
                if let p = previous { ArenaPendingStore.put(user: user, challengeId: id, op: p.op, at: p.at) }
                else { ArenaPendingStore.clear(user: user, challengeId: id) }
            }
            guard let self = self else { return }
            self.acting = false
            if !ok { self.statusOverride = message ?? ArenaText.actionFailed }
            self.render()
            // The backend indexes the op within a few blocks; look again so the screen settles
            // on its own. Also after a failure: a timed-out request may have landed.
            for delay in [10.0, 30.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self = self, self.viewIfLoaded?.window != nil, !self.acting else { return }
                    self.load()
                }
            }
        }
    }

    private func renderStandings() {
        guard let c = challenge else { return }
        standingsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if c.isRoutine { return renderRoutineStandings(c) }
        guard let rows = standings else {   // still loading, or the first load failed
            standingsEmpty.text = ArenaText.standingsError
            standingsEmpty.isHidden = !standingsFailed
            updatedLabel.isHidden = true
            return
        }
        standingsEmpty.text = ArenaText.noStandings
        renderMyStanding(c, rows)

        standingsEmpty.isHidden = !rows.isEmpty
        if let at = standingsAt, !rows.isEmpty {
            updatedLabel.text = ArenaText.standingsUpdated(ArenaFormat.relative(at))
            updatedLabel.isHidden = false
        } else {
            updatedLabel.isHidden = true
        }
        for (i, r) in rows.enumerated() where i < ArenaChallengeViewController.maxStandingRows || r.entity == me {
            standingsStack.addArrangedSubview(standingRow(r, isMe: r.entity == me, participant: c.participant(r.entity)))
        }
    }

    /// "You are #3 · 12,400 / 2,100 behind #2" for a participant while the challenge runs.
    private func renderMyStanding(_ c: ArenaChallenge, _ rows: [ArenaStandingRow]) {
        guard ArenaLogic.isJoinable(c.state), ArenaPendingStore.membership(user: me, challenge: c).isIn else {
            myStandingLabel.isHidden = true
            return
        }
        if let s = ArenaLogic.standing(of: me, in: rows) {
            let gap = s.ahead.map { ArenaText.myGap(ArenaFormat.number(max(0, $0.score - s.mine.score)), behind: $0.rank) }
            myStandingLabel.text = ArenaText.myRank(s.mine.rank, score: ArenaFormat.number(s.mine.score))
                + "\n" + (gap ?? ArenaText.myLeading)
        } else {
            myStandingLabel.text = ArenaText.myUnranked
        }
        myStandingLabel.isHidden = false
    }

    /// "Join me": only an athlete in the challenge, while it can still be joined (as the website).
    private func renderInvite(_ c: ArenaChallenge) {
        let canInvite = ArenaPendingStore.membership(user: me, challenge: c).isIn && ArenaLogic.isJoinable(c.state)
            && ArenaInvite.url(id: inviteId(c), sharer: me) != nil
        inviteButton.isHidden = !canInvite
        inviteNote.isHidden = !canInvite
    }

    private func inviteId(_ c: ArenaChallenge) -> String {
        return ArenaInvite.id(challengeId: c.id, parentId: c.parentId, recurrence: c.recurrence)
    }

    @objc private func inviteTapped() {
        guard let c = challenge, let link = ArenaInvite.url(id: inviteId(c), sharer: me), let url = URL(string: link) else { return }
        let vc = UIActivityViewController(activityItems: [ArenaText.inviteText(c.title.isEmpty ? inviteId(c) : c.title), url],
                                          applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = inviteButton
        vc.popoverPresentationController?.sourceRect = inviteButton.bounds
        present(vc, animated: true)
    }

    /// Before the start today's steps won't count, so only the general reminder.
    private func renderReportNote(_ c: ArenaChallenge) {
        noteUpcoming = c.isUpcoming
        reportNote.text = ArenaPendingStore.membership(user: me, challenge: c).isIn && !noteUpcoming
            ? todayText(c) : ArenaText.reportNote
    }

    /// Today's steps on this phone, so a participant sees what is waiting on a report.
    private func todayText(_ c: ArenaChallenge) -> String {
        // Steps say nothing about a distance-scored challenge.
        if c.metric == "distance" { return ArenaText.reportNote }
        let steps = ArenaChallengeViewController.todayDeviceSteps()
        return c.metric == "goal_hit" && c.threshold > 0
            ? ArenaText.todayGoal(ArenaFormat.number(Double(steps)), of: ArenaFormat.number(c.threshold))
            : ArenaText.todaySteps(ArenaFormat.number(Double(steps)))
    }

    /// Today's count from the local activity store (0 when nothing is recorded yet), read the
    /// same way as the profile's "Today" tile.
    static func todayDeviceSteps() -> Int {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd"
        let today = f.string(from: Date())
        return Activity.all().filter { f.string(from: $0.date) == today }.map { $0.steps }.max() ?? 0
    }

    // MARK: - Layout

    private func buildUI() {
        let header = UIView()
        header.translatesAutoresizingMaskIntoConstraints = false
        header.backgroundColor = brandRed
        view.addSubview(header)
        let back = UIButton(type: .system)
        back.translatesAutoresizingMaskIntoConstraints = false
        back.setImage(UIImage(systemName: "chevron.left"), for: .normal)
        back.tintColor = .white
        back.accessibilityLabel = "Back"
        back.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        header.addSubview(back)
        let headerTitle = UILabel()
        headerTitle.translatesAutoresizingMaskIntoConstraints = false
        headerTitle.text = ArenaText.challenge
        headerTitle.font = .systemFont(ofSize: 18, weight: .bold)
        headerTitle.textColor = .white
        header.addSubview(headerTitle)

        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        scroll.isHidden = true

        content.axis = .vertical
        content.spacing = 10
        content.translatesAutoresizingMaskIntoConstraints = false
        content.isLayoutMarginsRelativeArrangement = true
        content.layoutMargins = UIEdgeInsets(top: 0, left: 16, bottom: 24, right: 16)
        scroll.addSubview(content)

        hero.contentMode = .scaleAspectFill
        hero.clipsToBounds = true
        hero.layer.cornerRadius = 14
        hero.backgroundColor = UIColor(white: 0.93, alpha: 1)
        hero.heightAnchor.constraint(equalToConstant: 170).isActive = true

        chipsLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        chipsLabel.numberOfLines = 0
        titleLabel.font = .systemFont(ofSize: 22, weight: .bold)
        titleLabel.numberOfLines = 0
        taglineLabel.font = .systemFont(ofSize: 15)
        taglineLabel.textColor = .darkGray
        taglineLabel.numberOfLines = 0
        participantsLabel.font = .systemFont(ofSize: 13)
        participantsLabel.textColor = .gray

        resultLabel.backgroundColor = UIColor(red: 0.9, green: 0.96, blue: 0.9, alpha: 1)
        myStandingLabel.backgroundColor = UIColor(red: 0.99, green: 0.94, blue: 0.95, alpha: 1)
        reportNote.backgroundColor = UIColor(red: 1, green: 0.96, blue: 0.88, alpha: 1)
        reportNote.font = .systemFont(ofSize: 14)

        factsStack.axis = .vertical
        factsStack.spacing = 6

        fairPlay.text = ArenaText.fairPlay
        fairPlay.font = .systemFont(ofSize: 12)
        fairPlay.textColor = .gray

        updatedLabel.font = .systemFont(ofSize: 12)
        updatedLabel.textColor = .gray
        standingsEmpty.text = ArenaText.noStandings
        standingsEmpty.textColor = .gray
        standingsEmpty.isHidden = true
        standingsStack.axis = .vertical
        standingsStack.spacing = 0

        buildRoutineUI()
        [spacer(4), hero, routineChip, chipsLabel, titleLabel, taglineLabel, participantsLabel, resultLabel, myStandingLabel, reportNote,
         checkinBanner, shareButton, shareDone, inviteButton, inviteNote, progressCard, routineSection,
         factsStack, sectionHeader(ArenaText.howItWorks), howLabel, sectionHeader(ArenaText.prizes), prizeLabel, badgesLabel,
         fairPlay, sectionHeader(ArenaText.standings), updatedLabel, standingsEmpty, standingsStack]
            .forEach { content.addArrangedSubview($0) }
        content.setCustomSpacing(14, after: hero)
        resultLabel.isHidden = true
        myStandingLabel.isHidden = true
        reportNote.isHidden = true

        actionBar.translatesAutoresizingMaskIntoConstraints = false
        actionBar.backgroundColor = .white
        actionBar.layer.shadowColor = UIColor.black.cgColor
        actionBar.layer.shadowOpacity = 0.08
        actionBar.layer.shadowOffset = CGSize(width: 0, height: -2)
        actionBar.isHidden = true
        actionStatus.font = .systemFont(ofSize: 13, weight: .medium)
        actionStatus.textColor = .darkGray
        actionStatus.textAlignment = .center
        actionStatus.numberOfLines = 0
        actionButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .bold)
        actionButton.layer.cornerRadius = 12
        actionButton.layer.borderColor = brandRed.cgColor
        actionButton.heightAnchor.constraint(equalToConstant: 48).isActive = true
        actionButton.addTarget(self, action: #selector(actionTapped), for: .touchUpInside)
        let actionStack = UIStackView(arrangedSubviews: [actionStatus, actionButton])
        actionStack.axis = .vertical
        actionStack.spacing = 8
        actionStack.translatesAutoresizingMaskIntoConstraints = false
        actionBar.addSubview(actionStack)

        // The action bar sits under the scroll view and collapses when hidden; the stack ends at
        // the safe area, which already excludes the tab bar.
        let body = UIStackView(arrangedSubviews: [scroll, actionBar])
        body.axis = .vertical
        body.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(body)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.hidesWhenStopped = true
        view.addSubview(spinner)
        messageButton.translatesAutoresizingMaskIntoConstraints = false
        messageButton.titleLabel?.numberOfLines = 0
        messageButton.titleLabel?.textAlignment = .center
        messageButton.setTitleColor(.darkGray, for: .normal)
        messageButton.setTitleColor(.darkGray, for: .disabled)
        messageButton.isHidden = true
        messageButton.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)
        view.addSubview(messageButton)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            back.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 6),
            back.topAnchor.constraint(equalTo: header.topAnchor),
            back.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            back.widthAnchor.constraint(equalToConstant: 40),
            back.heightAnchor.constraint(equalToConstant: 40),
            headerTitle.leadingAnchor.constraint(equalTo: back.trailingAnchor, constant: 2),
            headerTitle.centerYAnchor.constraint(equalTo: back.centerYAnchor),

            body.topAnchor.constraint(equalTo: header.bottomAnchor),
            body.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            body.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 12),
            content.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),

            actionStack.topAnchor.constraint(equalTo: actionBar.topAnchor, constant: 10),
            actionStack.leadingAnchor.constraint(equalTo: actionBar.leadingAnchor, constant: 16),
            actionStack.trailingAnchor.constraint(equalTo: actionBar.trailingAnchor, constant: -16),
            actionStack.bottomAnchor.constraint(equalTo: actionBar.bottomAnchor, constant: -10),

            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            messageButton.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            messageButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            messageButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32)
        ])
    }

    @objc private func backTapped() {
        navigationController?.popViewController(animated: true)
    }

    private func factRow(_ label: String, _ value: String) -> UIView {
        let l = UILabel()
        l.text = label
        l.font = .systemFont(ofSize: 14)
        l.textColor = .gray
        l.setContentHuggingPriority(.required, for: .horizontal)
        let v = UILabel()
        v.text = value
        v.font = .systemFont(ofSize: 14, weight: .semibold)
        v.textAlignment = .right
        v.numberOfLines = 0
        let row = UIStackView(arrangedSubviews: [l, v])
        row.spacing = 12
        return row
    }

    private func sectionHeader(_ text: String) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = .systemFont(ofSize: 17, weight: .bold)
        return l
    }

    private func spacer(_ h: CGFloat) -> UIView {
        let v = UIView()
        v.heightAnchor.constraint(equalToConstant: h).isActive = true
        return v
    }

    private static func bodyLabel() -> UILabel {
        let l = UILabel()
        l.font = .systemFont(ofSize: 15)
        l.textColor = UIColor(white: 0.2, alpha: 1)
        l.numberOfLines = 0
        return l
    }

    private static func calloutLabel() -> UILabel {
        let l = ArenaPaddedLabel()
        l.font = .systemFont(ofSize: 15, weight: .semibold)
        l.textColor = UIColor(white: 0.15, alpha: 1)
        l.numberOfLines = 0
        l.layer.cornerRadius = 10
        l.clipsToBounds = true
        return l
    }

    private func standingRow(_ r: ArenaStandingRow, isMe: Bool, participant: ArenaParticipant?) -> UIView {
        let rank = UILabel()
        rank.text = ArenaText.rank(r.rank)
        rank.font = .systemFont(ofSize: 15, weight: .bold)
        rank.textColor = r.rank <= 3 ? brandRed : .darkGray
        rank.widthAnchor.constraint(equalToConstant: 40).isActive = true

        let avatar = UIImageView()
        avatar.backgroundColor = UIColor(white: 0.9, alpha: 1)
        avatar.layer.cornerRadius = 16
        avatar.clipsToBounds = true
        avatar.contentMode = .scaleAspectFill
        avatar.widthAnchor.constraint(equalToConstant: 32).isActive = true
        avatar.heightAnchor.constraint(equalToConstant: 32).isActive = true
        ArenaImageLoader.load(URL(string: "https://images.hive.blog/u/\(r.entity)/avatar/small"), into: avatar)

        let name = UILabel()
        name.text = "@" + r.entity
        name.font = .systemFont(ofSize: 15, weight: isMe ? .bold : .regular)
        let nameStack = UIStackView(arrangedSubviews: [name])
        nameStack.axis = .vertical
        // What this finisher earned, once the challenge is settled.
        if let p = participant, p.rewardAfit > 0 || !p.earnedBadges.isEmpty {
            var parts: [String] = []
            if p.rewardAfit > 0 { parts.append(ArenaText.rewardAfit(ArenaFormat.number(p.rewardAfit))) }
            if !p.earnedBadges.isEmpty { parts.append(p.earnedBadges.joined(separator: ", ")) }
            let reward = UILabel()
            reward.text = parts.joined(separator: "  ·  ")
            reward.font = .systemFont(ofSize: 12, weight: .semibold)
            reward.textColor = .primaryGreenColor()
            reward.numberOfLines = 0
            nameStack.addArrangedSubview(reward)
        }

        let score = UILabel()
        score.text = ArenaFormat.number(r.score)
        score.font = .systemFont(ofSize: 15, weight: .semibold)
        score.setContentHuggingPriority(.required, for: .horizontal)
        score.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [rank, avatar, nameStack, score])
        row.spacing = 10
        row.alignment = .center
        row.isLayoutMarginsRelativeArrangement = true
        row.layoutMargins = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        if isMe {
            let bg = UIView()
            bg.backgroundColor = UIColor(red: 0.99, green: 0.94, blue: 0.95, alpha: 1)
            bg.layer.cornerRadius = 8
            row.insertSubview(bg, at: 0)
            bg.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                bg.topAnchor.constraint(equalTo: row.topAnchor), bg.bottomAnchor.constraint(equalTo: row.bottomAnchor),
                bg.leadingAnchor.constraint(equalTo: row.leadingAnchor), bg.trailingAnchor.constraint(equalTo: row.trailingAnchor)
            ])
        }
        row.accessibilityIdentifier = r.entity
        row.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(rowTapped(_:))))
        return row
    }

    @objc private func rowTapped(_ g: UITapGestureRecognizer) {
        guard let user = g.view?.accessibilityIdentifier else { return }
        navigationController?.pushViewController(ProfileViewController(username: user, isSelf: user == me), animated: true)
    }
}

// MARK: - Routine challenges

extension ArenaChallengeViewController {

    /// My check-in days: the live status first, the stored participant score as a fallback.
    private var myCompletedDays: [String] {
        if let s = checkin { return s.completedDays }
        return challenge?.participant(me)?.completedDays ?? []
    }

    private func routineJoined(_ c: ArenaChallenge) -> Bool {
        return !me.isEmpty && ArenaPendingStore.membership(user: me, challenge: c).isIn
    }

    /// Whether "Mark today done" can run right now (on a session day, with a schedule).
    private func canCheckIn(_ c: ArenaChallenge, now: Date) -> Bool {
        return !me.isEmpty && ArenaPendingStore.membership(user: me, challenge: c) == .joined
            && ArenaLogic.checkinOpen(state: c.state, start: c.start, end: c.end, now: now, schedule: c.sessionSchedule)
            && !ArenaLogic.checkedInToday(myCompletedDays, now: now)
            && recordingSince == nil && !checkinActing && !acting
    }

    /// Changes when the UTC day turns over or the check-in window opens or closes, so the
    /// routine UI is redrawn at exactly those moments.
    private func routineRenderKey(_ c: ArenaChallenge, now: Date) -> String {
        let open = ArenaLogic.checkinOpen(state: c.state, start: c.start, end: c.end, now: now)
        let closing = ArenaLogic.sessionClosing(now, schedule: c.sessionSchedule)
        return ArenaLogic.utcDay(now) + (open ? "|open" : "|closed") + (closing ? "|closing" : "")
    }

    /// The next 00:00 UTC in the viewer's local time, e.g. "02:00".
    private func localResetTime(_ now: Date) -> String {
        let f = DateFormatter()
        f.locale = Copy.locale
        f.dateStyle = .none
        f.timeStyle = .short
        return f.string(from: ArenaLogic.nextUTCMidnight(after: now))
    }

    /// A session's date as "Wed, 6 Jan" in the viewer's language. Sessions are UTC days.
    private func sessionDayName(_ day: String) -> String {
        guard let d = ArenaLogic.parseDate(day + "T00:00:00Z") else { return day }
        let f = DateFormatter()
        f.locale = Copy.locale
        f.timeZone = TimeZone(identifier: "UTC")
        f.setLocalizedDateFormatFromTemplate("EEEdMMM")
        return f.string(from: d)
    }

    /// The challenge's routine: its served content once loaded, else the bundled Mobility
    /// routine where that is the right one (see ArenaRoutine.bundled), else nil while loading.
    private func routine(for c: ArenaChallenge) -> ArenaRoutine? {
        if let doc = routineDoc, doc.id == c.routineId {
            return doc.routine(level: ArenaRoutineStore.level(doc.id), language: Copy.locale.identifier)
        }
        return ArenaRoutine.bundled(metric: c.metric, routineId: c.routineId)
    }

    /// Shows the cached copy at once, then the refreshed one.
    private func loadRoutineContent(_ c: ArenaChallenge) {
        let id = c.routineId
        guard !id.isEmpty else { return }
        if routineDoc?.id != id { routineDoc = ArenaRoutineStore.cached(id) }
        routineLoadFailed = false
        renderRoutine()
        ArenaRoutineStore.load(id) { [weak self] doc in
            guard let self = self, self.challenge?.routineId == id else { return }
            if let doc = doc { self.routineDoc = doc }
            self.routineLoadFailed = self.routineDoc == nil
            self.renderRoutine()
        }
    }

    @objc private func routineRetryTapped() {
        guard let c = challenge, routineLoadFailed else { return }
        loadRoutineContent(c)
    }

    @objc private func levelChanged() {
        let i = levelPicker.selectedSegmentIndex
        guard let doc = routineDoc, pickerLevels.indices.contains(i) else { return }
        ArenaRoutineStore.setLevel(pickerLevels[i], for: doc.id)
        renderRoutine()
    }

    // MARK: Rendering

    private func renderRoutine() {
        guard let c = challenge, c.isRoutine else {
            routineSection.isHidden = true
            progressCard.isHidden = true
            checkinBanner.isHidden = true
            shareButton.isHidden = true
            shareDone.isHidden = true
            return
        }
        let now = Date()
        renderedDay = routineRenderKey(c, now: now)

        // Today's routine: shown to everyone, joined or not.
        routineSection.isHidden = false
        renderRoutineContent(c)

        // Your progress: joined only.
        guard routineJoined(c) else {
            progressCard.isHidden = true
            checkinBanner.isHidden = true
            shareButton.isHidden = true
            shareDone.isHidden = true
            return
        }
        progressCard.isHidden = false
        let schedule = c.sessionSchedule
        let done = ArenaLogic.sessionDays(myCompletedDays, schedule: schedule)
        let cells = ArenaLogic.dayCells(start: c.start, end: c.end, done: done, now: now, schedule: schedule)
        progressDayLabel.text = progressText(c, cells: cells, now: now)

        progressGrid.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let recording = recordingSince != nil
        // Mon/Wed/Fri: two weeks to a row.
        let perRow = schedule.map { min(7, $0.days.count * 2) } ?? 7
        for rowStart in stride(from: 0, to: cells.count, by: perRow) {
            let row = UIStackView()
            row.spacing = 5
            row.distribution = .fillEqually
            for i in rowStart..<rowStart + perRow {
                row.addArrangedSubview(i < cells.count ? dayCellView(cells[i], spinning: recording, sessions: schedule != nil) : UIView())
            }
            progressGrid.addArrangedSubview(row)
        }

        let today = ArenaLogic.checkedInToday(done, now: now)
        let streak = ArenaLogic.currentStreak(done, at: ArenaLogic.streakClock(end: c.end, now: now), schedule: schedule)
        let sessions = schedule != nil
        statsRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        statsRow.addArrangedSubview(statTile(String(done.count), sessions ? ArenaText.sessionsDone : ArenaText.daysDone,
                                             id: "arenaStatDone"))
        statsRow.addArrangedSubview(statTile("🔥 \(streak)", sessions ? ArenaText.sessionStreak : ArenaText.dayStreak,
                                             id: "arenaStatStreak"))
        let left = ArenaLogic.daysLeft(cells)
        let leftCaption = sessions ? (today ? ArenaText.sessionsToGo : ArenaText.sessionsLeft)
                                   : (today ? ArenaText.daysToGo : ArenaText.daysLeft)
        statsRow.addArrangedSubview(statTile(String(left), leftCaption, id: "arenaStatLeft"))

        let live = ArenaLogic.isJoinable(c.state) && !ArenaLogic.hasEnded(c.end, now: now)
        progressLeave.isHidden = !live
        // No leaving while a check-in is being signed or recorded.
        let leaveEnabled = !acting && !checkinActing && !recording
        progressLeave.isEnabled = leaveEnabled
        progressLeave.alpha = leaveEnabled ? 1 : 0.4

        if recording {
            checkinBanner.text = ArenaText.recordingBannerTitle + "\n" + ArenaText.recordingBannerBody
            checkinBanner.backgroundColor = UIColor(red: 1, green: 0.96, blue: 0.85, alpha: 1)
            checkinBanner.isHidden = false
        } else if let day = recordedDay, today {
            checkinBanner.text = sessions
                ? ArenaText.sessionRecorded(day) + "\n" + ArenaText.sessionStreakLine(streak)
                : ArenaText.checkinRecorded(day: day) + "\n" + ArenaText.streakLine(streak)
            checkinBanner.backgroundColor = UIColor(red: 0.9, green: 0.96, blue: 0.9, alpha: 1)
            checkinBanner.isHidden = false
        } else {
            checkinBanner.isHidden = true
        }
        renderShare(c, cells: cells, done: done, now: now)
    }

    /// The share appears only after today's check-in is on record (never before, so it can't
    /// hold the check-in up), and gives way to "Shared!" once posted.
    private func renderShare(_ c: ArenaChallenge, cells: [ArenaLogic.DayCell], done: [String], now: Date) {
        let today = ArenaLogic.utcDay(now)
        let recorded = recordingSince == nil && done.contains(today) && cells.contains { $0.day == today }
        let shared = UserDefaults.standard.string(forKey: ArenaShare.sharedKey(user: me, roundId: c.id, day: today)) != nil
        shareButton.isHidden = !recorded || shared
        shareDone.isHidden = !recorded || !shared
    }

    @objc private func shareTapped() {
        guard let c = challenge, c.isRoutine, !me.isEmpty else { return }
        let now = Date()
        let today = ArenaLogic.utcDay(now)
        let done = ArenaLogic.sessionDays(myCompletedDays, schedule: c.sessionSchedule)
        let cells = ArenaLogic.dayCells(start: c.start, end: c.end, done: done, now: now, schedule: c.sessionSchedule)
        guard recordingSince == nil, done.contains(today), let cell = cells.first(where: { $0.day == today }) else { return }
        let key = ArenaShare.sharedKey(user: me, roundId: c.id, day: today)
        if let composer = shareComposer, shareComposerKey == key {
            present(composer, animated: true)
            return
        }
        // Today's routine and level; the bot strips the served titles as prefill.
        let routine = self.routine(for: c)
        let doc = routineDoc?.id == c.routineId ? routineDoc : nil
        var level: String?
        if let doc = doc, doc.levelNames.count > 1 { level = ArenaText.level(doc.resolvedLevel(ArenaRoutineStore.level(doc.id))) }
        let title = routine?.title ?? ""
        let detail = ArenaShare.detail(title: title, levelLabel: level)
        let prefill = ArenaShare.body(head: ArenaText.shareHead(sessions: c.sessionSchedule != nil, cell.n, of: cells.count, title: c.title),
                                      detail: detail, joinMe: ArenaText.shareJoin)
        let draft = ArenaShareViewController.Draft(
            user: me, roundId: c.id, seriesId: ArenaShare.seriesId(parentId: c.parentId, roundId: c.id), day: cell.n,
            prefill: prefill, titles: [doc?.title ?? "", title].filter { !$0.isEmpty }, sharedKey: key)
        let composer = ArenaShareViewController(draft: draft)
        composer.onShared = { [weak self] url in
            // Saved first: a share that lands after the screen closed still counts.
            UserDefaults.standard.set(url, forKey: key)
            guard let self = self else { return }
            self.shareComposer = nil
            self.renderRoutine()
        }
        shareComposer = composer
        shareComposerKey = key
        present(composer, animated: true)
    }

    /// "Shared!": opens the reply on the container's site.
    @objc private func shareDoneTapped() {
        guard let c = challenge,
              let s = UserDefaults.standard.string(forKey: ArenaShare.sharedKey(user: me, roundId: c.id, day: ArenaLogic.utcDay(Date()))),
              let url = URL(string: s), url.scheme == "https" else { return }
        present(SFSafariViewController(url: url), animated: true)
    }

    /// "Day 3 of 14"; with a schedule "Session 5 of 12" on a session day, else "Next session: Wed, 6 Jan".
    private func progressText(_ c: ArenaChallenge, cells: [ArenaLogic.DayCell], now: Date) -> String {
        guard c.sessionSchedule != nil else {
            let dayIndex = ArenaLogic.dayIndex(start: c.start, end: c.end, now: now)
            return dayIndex > 0 ? ArenaText.progressDay(dayIndex, of: cells.count) : ArenaText.notStarted
        }
        let today = ArenaLogic.utcDay(now)
        if let cell = cells.first(where: { $0.day == today }) { return ArenaText.progressSession(cell.n, of: cells.count) }
        if let next = ArenaLogic.nextSession(cells) { return ArenaText.nextSession(sessionDayName(next.day)) }
        return cells.isEmpty ? ArenaText.notStarted : ArenaText.progressSession(cells.count, of: cells.count)
    }

    /// The routine card: moves, level picker, start button and safety note, or a loading /
    /// retry line while the served content isn't here yet.
    private func renderRoutineContent(_ c: ArenaChallenge) {
        let routine = self.routine(for: c)
        let doc = routineDoc?.id == c.routineId ? routineDoc : nil
        let level = doc.map { $0.resolvedLevel(ArenaRoutineStore.level($0.id)) } ?? ""
        let key = routine == nil ? "" : [doc?.id ?? "bundled", String(doc?.version ?? 0), level, Copy.locale.identifier].joined(separator: "|")
        if key != builtRoutineKey {
            builtRoutineKey = key
            moveLoops.forEach { $0.stop() }
            moveLoops.removeAll()
            routineMoves.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for (i, m) in (routine?.moves ?? []).enumerated() {
                routineMoves.addArrangedSubview(moveRow(m, index: i, english: routine?.english ?? true))
            }
            // Once laid out, start the loops that are on screen.
            DispatchQueue.main.async { [weak self] in self?.updateMoveLoops() }
        }
        routineMinutesLabel.text = routine.map { ArenaText.routineMinutes($0.minutes) }
        routineSafety.text = routine.map { "⚠  " + $0.safety }
        routineSafety.isHidden = routine?.safety.isEmpty ?? true
        routineSafety.arenaRoutineDirection(english: routine?.english ?? true)
        routineStartButton.isHidden = routine?.moves.isEmpty ?? true
        routineStatusButton.isHidden = routine != nil
        routineStatusButton.setTitle(routineLoadFailed ? ArenaText.routineLoadFailed : ArenaText.routineLoading, for: .normal)
        routineStatusButton.isEnabled = routineLoadFailed

        let levels = doc?.levelNames ?? []
        if levels != pickerLevels {
            pickerLevels = levels
            levelPicker.removeAllSegments()
            for (i, name) in levels.enumerated() { levelPicker.insertSegment(withTitle: ArenaText.level(name), at: i, animated: false) }
        }
        levelPicker.isHidden = levels.count < 2
        levelPicker.selectedSegmentIndex = levels.firstIndex(of: level) ?? UISegmentedControlNoSegment
    }

    /// The sticky action bar for a joined routine challenge: the daily check-in. Returns false
    /// for anything else, so the regular Join / Leave bar is drawn instead.
    private func renderRoutineAction(_ c: ArenaChallenge) -> Bool {
        guard c.isRoutine, routineJoined(c) else { return false }
        let m = ArenaPendingStore.membership(user: me, challenge: c)
        let now = Date()
        actionBar.isHidden = false
        actionStatus.isHidden = false
        actionButton.layer.borderWidth = 0
        actionButton.accessibilityIdentifier = "arenaCheckinButton"
        guard ArenaLogic.checkinOpen(state: c.state, start: c.start, end: c.end, now: now) else {
            // Before the window opens or after it closes: no check-in, just say so.
            actionButton.isHidden = true
            if ArenaLogic.hasEnded(c.end, now: now) || !ArenaLogic.isJoinable(c.state) { actionStatus.text = ArenaText.closed }
            else { actionStatus.text = m == .pendingJoin ? ArenaText.joinPending : ArenaText.notStarted }
            return true
        }
        let today = ArenaLogic.checkedInToday(myCompletedDays, now: now)
        let schedule = c.sessionSchedule
        let next = schedule == nil ? nil
            : ArenaLogic.nextSession(ArenaLogic.dayCells(start: c.start, end: c.end, done: [], now: now, schedule: schedule))
        // A rest day on a scheduled routine: nothing to check in until the next session.
        if !ArenaLogic.isSessionDay(now, schedule: schedule) && recordingSince == nil && !today {
            actionButton.isHidden = true
            actionStatus.text = next.map { ArenaText.restDay(next: sessionDayName($0.day)) } ?? ArenaText.restDayLast
            return true
        }
        let reset = localResetTime(now)
        let closing = ArenaLogic.sessionClosing(now, schedule: schedule)
        var status: String
        var title: String
        var enabled = false
        if recordingSince != nil {
            status = ArenaText.recording
            title = ArenaText.recording
        } else if today {
            status = schedule == nil ? ArenaText.statusChecked(reset)
                : next.map { ArenaText.statusCheckedSession(next: sessionDayName($0.day)) } ?? ArenaText.statusLastSession
            title = ArenaText.doneToday
        } else if closing && !checkinActing && !checkinFailed {
            // A check-in still signing keeps "Working…", and a failure stays shown, past the cutoff.
            status = ArenaText.sessionClosing
            title = ArenaText.markTodayDone
        } else if m == .pendingJoin {
            // A check-in before the join is indexed would be refused (not a participant yet).
            status = ArenaText.joinPending
            title = ArenaText.markTodayDone
        } else if checkinFailed {
            status = ArenaText.checkinFailed
            title = ArenaText.tryAgain
            enabled = !checkinActing && !closing
        } else {
            status = closing ? ArenaText.sessionClosing
                : schedule == nil ? ArenaText.statusNotChecked(reset + " (00:00 UTC)") : ArenaText.sessionOpen(closes: reset)
            title = checkinActing ? ArenaText.working : ArenaText.markTodayDone
            enabled = !checkinActing
        }
        // A failed leave or signing error says why, until the next tap.
        if let o = statusOverride, recordingSince == nil, !today { status = o }
        actionStatus.text = status
        actionButton.isHidden = false
        actionButton.setTitle(title, for: .normal)
        actionButton.isEnabled = enabled && !acting
        let doneLook = today && recordingSince == nil
        actionButton.backgroundColor = doneLook ? .primaryGreenColor() : (actionButton.isEnabled ? brandRed : .lightGray)
        actionButton.setTitleColor(.white, for: .normal)
        actionButton.setTitleColor(.white, for: .disabled)
        return true
    }

    /// Standings by days completed, from the participants (my row uses the live status). Ties
    /// share a rank; streaks are measured at min(now, window end).
    private func renderRoutineStandings(_ c: ArenaChallenge) {
        let now = Date()
        let clock = ArenaLogic.streakClock(end: c.end, now: now)
        let schedule = c.sessionSchedule
        let active = c.participants.filter { $0.isActive }
        var daysOf: [String: [String]] = [:]
        var scoreOf: [String: Double] = [:]
        for p in active {
            let live = p.entity == me ? checkin : nil
            let days = ArenaLogic.sessionDays(live?.completedDays ?? p.completedDays ?? [], schedule: schedule)
            daysOf[p.entity] = days
            scoreOf[p.entity] = (live != nil || p.completedDays != nil) ? Double(days.count) : p.scoreVerified
        }
        let sorted = active.sorted { a, b in
            let sa = scoreOf[a.entity] ?? 0, sb = scoreOf[b.entity] ?? 0
            return sa != sb ? sa > sb : a.entity < b.entity
        }
        updatedLabel.text = schedule != nil ? ArenaText.rankedBySessions : ArenaText.rankedByDays
        updatedLabel.isHidden = false
        standingsEmpty.text = ArenaText.noStandings
        standingsEmpty.isHidden = !sorted.isEmpty
        let ranks = ArenaLogic.sharedRanks(sorted.map { scoreOf[$0.entity] ?? 0 })
        for (i, p) in sorted.enumerated() where i < ArenaChallengeViewController.maxStandingRows || p.entity == me {
            let days = daysOf[p.entity] ?? []
            standingsStack.addArrangedSubview(routineStandingRow(
                entity: p.entity, rank: ranks[i], score: scoreOf[p.entity] ?? 0,
                streak: ArenaLogic.currentStreak(days, at: clock, schedule: schedule),
                cells: ArenaLogic.dayCells(start: c.start, end: c.end, done: days, now: now, schedule: schedule)))
        }
    }

    // MARK: Check-in

    private func loadCheckinStatus() {
        guard let c = challenge, c.isRoutine, !me.isEmpty else { return }
        statusSeq += 1
        let seq = statusSeq, id = c.id, user = me
        ArenaAPI.checkinStatus(id: id, user: user) { [weak self] st in
            // A late answer for another user or challenge, or one overtaken by a newer request
            // (or by a poll), is dropped.
            guard let self = self, let st = st, seq == self.statusSeq, self.me == user, self.challenge?.id == id else { return }
            self.checkin = st
            self.renderRoutine()
            self.renderAction()
            self.renderStandings()
        }
    }

    /// Signs and broadcasts today's check-in, then polls the status route until the backend
    /// has indexed it, or gives up after about a minute. A repeat on the same UTC day is a no-op
    /// on the backend, so "Try again" is always safe.
    private func checkIn() {
        guard let c = challenge, c.isRoutine, canCheckIn(c, now: Date()) else { return }
        let user = me, id = c.id
        let started = Date()   // taken BEFORE signing: the UTC day this check-in is for
        checkinActing = true
        checkinFailed = false
        recordedDay = nil
        statusOverride = nil
        // Stored before signing, so a screen closed (or an app killed) mid-request never offers
        // a second check-in when it comes back.
        ArenaCheckinStore.put(user: user, challengeId: id, startedAt: started)
        renderRoutine()
        renderAction()
        ArenaAPI.checkin(user: user, challengeId: id) { [weak self] ok, ambiguous, message in
            // Rejected outright: nothing will land. Unclear: it may still land, so confirm it.
            if !ok && !ambiguous { ArenaCheckinStore.clear(user: user, challengeId: id) }
            guard let self = self else { return }
            self.checkinActing = false
            guard self.me == user, self.challenge?.id == id else { return }
            if !ok && !ambiguous {
                // A refusal that arrives after 00:00 UTC is yesterday's: the new day starts clean.
                let sameDay = ArenaLogic.utcDay(started) == ArenaLogic.utcDay(Date())
                self.checkinFailed = sameDay
                // Keep the plain "nothing was counted" text; the signer's reason goes underneath.
                self.statusOverride = sameDay ? message.map { ArenaText.checkinFailed + "\n" + $0 } : nil
                // The broadcaster also refuses a tap whose earlier, identical attempt already
                // landed (the check-in json is the same every day). Ask the backend: a counted
                // day shows "Done for today", which outranks the failure.
                self.loadCheckinStatus()
            } else {
                self.recordingSince = started
                // The minute counts from now, not from `started`: signing and an unclear
                // broadcast can take well over a minute on a slow network.
                self.startPolling(user: user, id: id, started: started, after: ArenaLogic.checkinPollInterval,
                                  until: Date().addingTimeInterval(ArenaLogic.checkinPollLimit))
            }
            self.renderRoutine()
            self.renderAction()
        }
    }

    /// Picks up a check-in still being recorded when the screen (or app) was closed.
    private func resumeRecordingIfNeeded() {
        guard let c = challenge, !me.isEmpty, !checkinActing,
              let started = ArenaCheckinStore.recordingSince(user: me, challengeId: c.id) else { return }
        let now = Date()
        // An entry from an earlier UTC day says nothing about today: drop it, the status decides.
        guard ArenaLogic.utcDay(started) == ArenaLogic.utcDay(now) else {
            ArenaCheckinStore.clear(user: me, challengeId: c.id)
            return
        }
        recordingSince = started
        // A recent check-in gets a fresh minute; an old one a last look.
        let recent = now.timeIntervalSince(started) < 10 * 60
        startPolling(user: me, id: c.id, started: started, after: 0,
                     until: recent ? now.addingTimeInterval(ArenaLogic.checkinPollLimit) : now)
        renderRoutine()
        renderAction()
    }

    /// `started`: taken before signing, the UTC day the check-in is for. `until`: when to give up.
    private func startPolling(user: String, id: String, started: Date, after delay: TimeInterval, until deadline: Date) {
        pollRun += 1
        let run = pollRun
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.poll(run: run, user: user, id: id, started: started, until: deadline)
        }
    }

    private func poll(run: Int, user: String, id: String, started: Date, until deadline: Date) {
        // Cancelled, or the screen is gone (it resumes from ArenaCheckinStore when reopened).
        guard run == pollRun, viewIfLoaded?.window != nil else { return }
        statusSeq += 1   // an older plain status request must not overwrite what this poll finds
        ArenaAPI.checkinStatus(id: id, user: user) { [weak self] st in
            guard let self = self, run == self.pollRun, self.me == user, self.challenge?.id == id else { return }
            if let st = st, ArenaLogic.checkinConfirmed(checkedInToday: st.checkedInToday, completedDays: st.completedDays, sentAt: started) {
                self.pollRun += 1
                ArenaCheckinStore.clear(user: user, challengeId: id)
                self.checkin = st
                self.recordingSince = nil
                self.recordedDay = ArenaLogic.dayIndex(start: self.challenge?.start, end: self.challenge?.end, now: started,
                                                       schedule: self.challenge?.sessionSchedule)
                self.renderRoutine()
                self.renderAction()
                self.load()   // refresh the participants for the standings; my row already uses the live status
                return
            }
            let now = Date()
            if now >= deadline {
                self.pollRun += 1
                ArenaCheckinStore.clear(user: user, challengeId: id)
                self.recordingSince = nil
                // A stale entry from an earlier day says nothing about today.
                self.checkinFailed = ArenaLogic.utcDay(started) == ArenaLogic.utcDay(now)
                if let st = st { self.checkin = st }
                self.renderRoutine()
                self.renderAction()
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + ArenaLogic.checkinPollInterval) { [weak self] in
                self?.poll(run: run, user: user, id: id, started: started, until: deadline)
            }
        }
    }

    private func stopPolling() {
        pollRun += 1
    }

    private func openPlayer(_ start: Int) {
        guard let c = challenge, let routine = routine(for: c) else { return }
        let player = ArenaRoutinePlayerViewController(routine: routine, start: start, canCheckIn: { [weak self] in
            guard let self = self, let c = self.challenge else { return false }
            return self.canCheckIn(c, now: Date())
        }) { [weak self] checkIn in
            if checkIn { self?.checkIn() }
        }
        present(player, animated: true)
    }

    /// Plays the move loops that are on screen and stops the rest, so scrolling stays smooth.
    private func updateMoveLoops() {
        let live = viewIfLoaded?.window != nil && !scroll.isHidden && !routineSection.isHidden
        for loop in moveLoops {
            let onScreen = live && loop.convert(loop.bounds, to: scroll).intersects(scroll.bounds)
            if onScreen { loop.play() } else { loop.stop() }
        }
    }

    @objc private func reduceMotionChanged() {
        moveLoops.forEach { $0.stop() }
        updateMoveLoops()
    }

    @objc private func startRoutineTapped() { openPlayer(0) }

    @objc private func moveTapped(_ g: UITapGestureRecognizer) { openPlayer(g.view?.tag ?? 0) }

    @objc private func progressLeaveTapped() {
        guard recordingSince == nil, !checkinActing else { return }
        joinOrLeave()
    }

    // MARK: Layout

    private func buildRoutineUI() {
        let pill = ArenaPaddedLabel()
        pill.text = ArenaText.routineChip.uppercased()
        pill.font = .systemFont(ofSize: 11, weight: .heavy)
        pill.textColor = .white
        pill.backgroundColor = brandRed
        pill.layer.cornerRadius = 8
        pill.clipsToBounds = true
        pill.accessibilityIdentifier = "arenaRoutineChip"
        routineChip.addArrangedSubview(pill)
        routineChip.addArrangedSubview(UIView())
        routineChip.isHidden = true

        checkinBanner.font = .systemFont(ofSize: 14, weight: .semibold)
        checkinBanner.accessibilityIdentifier = "arenaCheckinBanner"
        checkinBanner.isHidden = true

        for (b, title) in [(shareButton, ArenaText.shareButton), (inviteButton, ArenaText.inviteButton)] {
            b.setTitle(title, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 16, weight: .bold)
            b.setTitleColor(brandRed, for: .normal)
            b.layer.borderColor = brandRed.cgColor
            b.layer.borderWidth = 1.5
            b.layer.cornerRadius = 12
            b.heightAnchor.constraint(equalToConstant: 46).isActive = true
        }
        shareButton.accessibilityIdentifier = "arenaShareButton"
        shareButton.addTarget(self, action: #selector(shareTapped), for: .touchUpInside)
        shareButton.isHidden = true
        inviteButton.accessibilityIdentifier = "arenaInviteButton"
        inviteButton.addTarget(self, action: #selector(inviteTapped), for: .touchUpInside)
        inviteButton.isHidden = true
        inviteNote.text = ArenaText.inviteNote
        inviteNote.font = .systemFont(ofSize: 12)
        inviteNote.textColor = .gray
        inviteNote.numberOfLines = 0
        inviteNote.isHidden = true
        shareDone.text = "✓ " + ArenaText.sharePosted
        shareDone.font = .systemFont(ofSize: 14, weight: .semibold)
        shareDone.textColor = UIColor(red: 0.1, green: 0.56, blue: 0.3, alpha: 1)
        shareDone.backgroundColor = UIColor(red: 0.91, green: 0.97, blue: 0.94, alpha: 1)
        shareDone.isUserInteractionEnabled = true
        shareDone.accessibilityTraits = UIAccessibilityTraitLink
        shareDone.accessibilityIdentifier = "arenaShareDone"
        shareDone.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(shareDoneTapped)))
        shareDone.isHidden = true

        // Your progress
        progressCard.axis = .vertical
        progressCard.spacing = 10
        progressCard.isLayoutMarginsRelativeArrangement = true
        progressCard.layoutMargins = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        progressCard.backgroundColor = UIColor(red: 0.99, green: 0.96, blue: 0.97, alpha: 1)
        progressCard.layer.cornerRadius = 14
        progressCard.accessibilityIdentifier = "arenaProgressCard"
        progressDayLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        progressDayLabel.textColor = .gray
        progressDayLabel.numberOfLines = 0
        progressDayLabel.textAlignment = .natural
        progressGrid.axis = .vertical
        progressGrid.spacing = 5
        statsRow.spacing = 8
        statsRow.distribution = .fillEqually
        progressLeave.setTitle(ArenaText.leave, for: .normal)
        progressLeave.setTitleColor(brandRed, for: .normal)
        progressLeave.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        progressLeave.accessibilityIdentifier = "arenaProgressLeave"
        progressLeave.addTarget(self, action: #selector(progressLeaveTapped), for: .touchUpInside)
        let leaveRow = UIStackView(arrangedSubviews: [progressLeave, UIView()])
        [sectionHeader(ArenaText.yourProgress), progressDayLabel, progressGrid, statsRow, leaveRow]
            .forEach { progressCard.addArrangedSubview($0) }
        progressCard.isHidden = true

        // Today's routine
        routineSection.axis = .vertical
        routineSection.spacing = 8
        routineMinutesLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        routineMinutesLabel.textColor = .gray
        routineMinutesLabel.setContentHuggingPriority(.required, for: .horizontal)
        let header = UIStackView(arrangedSubviews: [routineHeader, routineMinutesLabel])
        header.alignment = .firstBaseline
        header.spacing = 8
        routineMoves.axis = .vertical
        routineMoves.spacing = 8
        levelPicker.accessibilityLabel = ArenaText.levelLabel
        levelPicker.accessibilityIdentifier = "arenaLevelPicker"
        levelPicker.selectedSegmentTintColor = brandRed
        levelPicker.setTitleTextAttributes([NSAttributedStringKey.foregroundColor: UIColor.white], for: .selected)
        levelPicker.addTarget(self, action: #selector(levelChanged), for: .valueChanged)
        levelPicker.isHidden = true
        routineStatusButton.titleLabel?.font = .systemFont(ofSize: 15)
        routineStatusButton.titleLabel?.numberOfLines = 0
        routineStatusButton.contentHorizontalAlignment = .leading
        routineStatusButton.setTitleColor(brandRed, for: .normal)
        routineStatusButton.setTitleColor(.gray, for: .disabled)
        routineStatusButton.accessibilityIdentifier = "arenaRoutineStatus"
        routineStatusButton.addTarget(self, action: #selector(routineRetryTapped), for: .touchUpInside)
        routineStatusButton.isHidden = true
        let start = routineStartButton
        start.setTitle(ArenaText.routineStart, for: .normal)
        start.titleLabel?.font = .systemFont(ofSize: 16, weight: .bold)
        start.setTitleColor(brandRed, for: .normal)
        start.layer.borderColor = brandRed.cgColor
        start.layer.borderWidth = 1.5
        start.layer.cornerRadius = 12
        start.heightAnchor.constraint(equalToConstant: 46).isActive = true
        start.accessibilityIdentifier = "arenaRoutineStart"
        start.addTarget(self, action: #selector(startRoutineTapped), for: .touchUpInside)
        routineSafety.font = .systemFont(ofSize: 14, weight: .medium)
        routineSafety.textColor = UIColor(red: 0.45, green: 0.3, blue: 0, alpha: 1)
        routineSafety.backgroundColor = UIColor(red: 1, green: 0.96, blue: 0.85, alpha: 1)
        routineSafety.numberOfLines = 0
        routineSafety.layer.cornerRadius = 10
        routineSafety.clipsToBounds = true
        [header, levelPicker, routineStatusButton, routineMoves, start, routineSafety].forEach { routineSection.addArrangedSubview($0) }
        routineSection.setCustomSpacing(12, after: start)
        routineSection.isHidden = true
    }

    private func moveRow(_ m: ArenaRoutine.Move, index: Int, english: Bool) -> UIView {
        let art = ArenaMoveLoopView()
        art.show(key: m.key, remote: m.loopSmallURL ?? m.loopURL)
        art.accessibilityIdentifier = "arenaMoveArt\(index + 1)"
        moveLoops.append(art)
        art.contentMode = .scaleAspectFit
        art.backgroundColor = ArenaMoveLoopView.background
        art.layer.cornerRadius = 10
        art.clipsToBounds = true
        art.widthAnchor.constraint(equalToConstant: 64).isActive = true
        art.heightAnchor.constraint(equalToConstant: 64).isActive = true

        let name = UILabel()
        name.text = "\(index + 1). " + m.name
        name.font = .systemFont(ofSize: 16, weight: .semibold)
        name.numberOfLines = 0
        let detail = UILabel()
        detail.text = [ArenaText.dose(m.dose), m.focus].filter { !$0.isEmpty }.joined(separator: "  ·  ")
        detail.font = .systemFont(ofSize: 13)
        detail.textColor = .gray
        detail.numberOfLines = 0
        let text = UIStackView(arrangedSubviews: [name, detail])
        text.axis = .vertical
        text.spacing = 2

        let chevron = UIImageView(image: UIImage(systemName: "chevron.forward"))
        chevron.tintColor = .lightGray
        chevron.setContentHuggingPriority(.required, for: .horizontal)

        for v in [name, detail, text, chevron] as [UIView] { v.arenaRoutineDirection(english: english) }
        let row = UIStackView(arrangedSubviews: [art, text, chevron])
        row.arenaRoutineDirection(english: english)
        row.spacing = 12
        row.alignment = .center
        row.isLayoutMarginsRelativeArrangement = true
        row.layoutMargins = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 10)
        row.backgroundColor = UIColor(white: 0.97, alpha: 1)
        row.layer.cornerRadius = 12
        row.tag = index
        row.isAccessibilityElement = true
        row.accessibilityLabel = (name.text ?? "") + ", " + (detail.text ?? "")
        row.accessibilityTraits = UIAccessibilityTraitButton
        row.accessibilityIdentifier = "arenaMove\(index + 1)"
        row.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(moveTapped(_:))))
        return row
    }

    private func dayCellView(_ cell: ArenaLogic.DayCell, spinning: Bool, sessions: Bool) -> UIView {
        let l = UILabel()
        l.textAlignment = .center
        l.font = .systemFont(ofSize: 13, weight: .semibold)
        l.layer.cornerRadius = 8
        l.clipsToBounds = true
        l.heightAnchor.constraint(equalToConstant: 36).isActive = true
        switch cell.state {
        case .done:
            l.backgroundColor = brandRed
            l.textColor = .white
            l.text = "✓"
        case .today:
            l.backgroundColor = .white
            l.layer.borderWidth = 1.5
            l.layer.borderColor = brandRed.cgColor
            l.textColor = brandRed
            l.font = .systemFont(ofSize: 13, weight: .bold)
            l.text = spinning ? "…" : "\(cell.n)"
        case .missed:
            l.backgroundColor = UIColor(white: 0.9, alpha: 1)
            l.textColor = .gray
            l.text = "·"
        case .future:
            l.backgroundColor = .white
            l.layer.borderWidth = 1
            l.layer.borderColor = UIColor(white: 0.88, alpha: 1).cgColor
            l.textColor = .lightGray
            l.text = "\(cell.n)"
        }
        l.isAccessibilityElement = true
        l.accessibilityLabel = sessions ? ArenaText.sessionCell(cell.n, cell.state, date: sessionDayName(cell.day))
                                        : ArenaText.dayCell(cell.n, cell.state)
        l.accessibilityIdentifier = "arenaDay\(cell.n)"
        return l
    }

    private func statTile(_ value: String, _ caption: String, id: String) -> UIView {
        let v = UILabel()
        v.text = value
        v.font = .systemFont(ofSize: 20, weight: .bold)
        v.textAlignment = .center
        v.accessibilityIdentifier = id
        let c = UILabel()
        c.text = caption
        c.font = .systemFont(ofSize: 12)
        c.textColor = .gray
        c.textAlignment = .center
        c.numberOfLines = 0
        let tile = UIStackView(arrangedSubviews: [v, c])
        tile.axis = .vertical
        tile.spacing = 2
        tile.isLayoutMarginsRelativeArrangement = true
        tile.layoutMargins = UIEdgeInsets(top: 10, left: 6, bottom: 10, right: 6)
        tile.backgroundColor = .white
        tile.layer.cornerRadius = 10
        // VoiceOver reads "3 days done" as one item. The value keeps its id for UI tests.
        tile.isAccessibilityElement = true
        tile.accessibilityLabel = value + " " + caption
        tile.accessibilityIdentifier = id + "Tile"
        return tile
    }

    private func routineStandingRow(entity: String, rank: Int, score: Double, streak: Int, cells: [ArenaLogic.DayCell]) -> UIView {
        let isMe = entity == me
        let rankLabel = UILabel()
        rankLabel.text = ArenaText.rank(rank)
        rankLabel.font = .systemFont(ofSize: 15, weight: .bold)
        rankLabel.textColor = rank <= 3 ? brandRed : .darkGray
        rankLabel.widthAnchor.constraint(equalToConstant: 40).isActive = true

        let avatar = UIImageView()
        avatar.backgroundColor = UIColor(white: 0.9, alpha: 1)
        avatar.layer.cornerRadius = 16
        avatar.clipsToBounds = true
        avatar.contentMode = .scaleAspectFill
        avatar.widthAnchor.constraint(equalToConstant: 32).isActive = true
        avatar.heightAnchor.constraint(equalToConstant: 32).isActive = true
        ArenaImageLoader.load(URL(string: "https://images.hive.blog/u/\(entity)/avatar/small"), into: avatar)

        let name = UILabel()
        name.text = isMe ? ArenaText.youSuffix("@" + entity) : "@" + entity
        name.font = .systemFont(ofSize: 15, weight: isMe ? .bold : .regular)
        let mini = UIStackView()
        mini.spacing = 2
        mini.isAccessibilityElement = false
        for cell in cells {
            let dot = UIView()
            dot.layer.cornerRadius = 3.5
            dot.widthAnchor.constraint(equalToConstant: 7).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 7).isActive = true
            switch cell.state {
            case .done: dot.backgroundColor = brandRed
            case .today:
                dot.layer.borderWidth = 1
                dot.layer.borderColor = brandRed.cgColor
            case .missed: dot.backgroundColor = UIColor(white: 0.82, alpha: 1)
            case .future: dot.backgroundColor = UIColor(white: 0.93, alpha: 1)
            }
            mini.addArrangedSubview(dot)
        }
        let nameStack = UIStackView(arrangedSubviews: [name, UIStackView(arrangedSubviews: [mini, UIView()])])
        nameStack.axis = .vertical
        nameStack.spacing = 4

        let days = UILabel()
        days.text = ArenaFormat.number(score)
        days.font = .systemFont(ofSize: 15, weight: .semibold)
        days.textAlignment = .center
        let streakLabel = UILabel()
        streakLabel.text = streak > 0 ? "🔥 \(streak)" : "–"
        streakLabel.font = .systemFont(ofSize: 12)
        streakLabel.textColor = .gray
        streakLabel.textAlignment = .center
        let right = UIStackView(arrangedSubviews: [days, streakLabel])
        right.axis = .vertical
        right.setContentHuggingPriority(.required, for: .horizontal)
        right.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [rankLabel, avatar, nameStack, right])
        row.spacing = 10
        row.alignment = .center
        row.isLayoutMarginsRelativeArrangement = true
        row.layoutMargins = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        if isMe {
            row.backgroundColor = UIColor(red: 0.99, green: 0.94, blue: 0.95, alpha: 1)
            row.layer.cornerRadius = 8
        }
        row.accessibilityIdentifier = entity
        row.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(rowTapped(_:))))
        return row
    }
}

extension ArenaChallengeViewController: UIScrollViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateMoveLoops()
    }
}

/// A label with inner padding, for the callout boxes on the challenge screen (and the Market's pills).
final class ArenaPaddedLabel: UILabel {
    var insets = UIEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)

    override func drawText(in rect: CGRect) {
        super.drawText(in: UIEdgeInsetsInsetRect(rect, insets))
    }

    override var intrinsicContentSize: CGSize {
        let s = super.intrinsicContentSize
        return CGSize(width: s.width + insets.left + insets.right, height: s.height + insets.top + insets.bottom)
    }

    override var bounds: CGRect {
        // Wrap at the padded width, or multi-line text is measured too wide and clipped.
        didSet { preferredMaxLayoutWidth = bounds.width - insets.left - insets.right }
    }
}
