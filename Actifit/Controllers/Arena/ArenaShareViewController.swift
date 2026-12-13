//
//  ArenaShareViewController.swift
//  Actifit
//
//  The "Share your check-in" composer (Android's arena share dialog): an editable prefilled
//  short post, Ecency Waves or PeakD Snaps, and Post. Post turns on only once the text would
//  pass the Spotlight bot's quality check (ArenaSpotlightQuality); the untouched prefill never
//  does. Signed on the device like every other Hive action, and fully separate from the
//  check-in itself: a failure here never touches it.
//
//  One reply per composer and container: a retry re-sends the same permlink under the same
//  parent (an edit on chain, never a second reply), and the container is locked once a post
//  may have landed. The challenge screen keeps this composer for the day, so reopening it
//  continues the same reply.
//

import UIKit

final class ArenaShareViewController: UIViewController, UITextViewDelegate {

    struct Draft {
        let user: String
        let roundId: String
        let seriesId: String
        /// The n of "Day n/total", also arena.day in the metadata.
        let day: Int
        let prefill: String
        /// The served routine's titles, which the bot strips as prefill.
        let titles: [String]
    }

    private let draft: Draft
    /// Called on the main queue once the reply is on chain, with where it can be seen.
    var onShared: ((String) -> Void)?

    private var container = ArenaShare.Container.waves
    private var permlinks: [ArenaShare.Container: String] = [:]
    private var parents: [ArenaShare.Container: (author: String, permlink: String)] = [:]
    private var posting = false
    /// A post may have landed (unclear broadcast): no switching to another container.
    private var containerLocked = false
    /// The hint on screen ("" for none); nil before the first refresh.
    private var shownHint: String?

    private let brandRed = UIColor.primaryRedColor()
    private let scroll = UIScrollView()
    private let textView = UITextView()
    private let hintLabel = UILabel()
    private let picker = UISegmentedControl()
    private let errorLabel = UILabel()
    private let cancelButton = UIButton(type: .system)
    private let postButton = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(activityIndicatorStyle: .medium)

    init(draft: Draft) {
        self.draft = draft
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .pageSheet
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        buildUI()
        textView.text = draft.prefill
        refresh()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !posting { textView.becomeFirstResponder() }
    }

    // MARK: - State

    private var body: String {
        return textView.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func refresh() {
        // The trimmed text, as posted.
        let hint = ArenaSpotlightQuality.hint(body, prefill: draft.prefill, titles: draft.titles)
        // Only on a change, so VoiceOver doesn't re-read it on every key.
        let hintText = hint.map(ArenaText.shareHint) ?? ""
        if hintText != shownHint {
            shownHint = hintText
            hintLabel.text = hintText
            hintLabel.isHidden = hint == nil
        }
        let canPost = hint == nil && !posting
        postButton.isEnabled = canPost
        postButton.backgroundColor = canPost ? brandRed : .lightGray
        postButton.setTitle(posting ? ArenaText.working : ArenaText.sharePost, for: .normal)
        cancelButton.isEnabled = !posting
        textView.isEditable = !posting
        picker.isEnabled = !posting && !containerLocked
        posting ? spinner.startAnimating() : spinner.stopAnimating()
        // No swipe-to-dismiss mid-post.
        isModalInPresentation = posting
    }

    func textViewDidChange(_ textView: UITextView) {
        refresh()
    }

    @objc private func containerChanged() {
        container = ArenaShare.Container.allCases[max(0, picker.selectedSegmentIndex)]
    }

    @objc private func cancelTapped() {
        guard !posting else { return }
        view.endEditing(true)
        dismiss(animated: true)
    }

    // MARK: - Posting

    @objc private func postTapped() {
        guard !posting, ArenaSpotlightQuality.hint(body, prefill: draft.prefill, titles: draft.titles) == nil else { return }
        let text = body
        let c = container
        let permlink = permlinks[c] ?? ArenaShare.permlink(c, user: draft.user, now: Date())
        permlinks[c] = permlink
        posting = true
        errorLabel.isHidden = true
        view.endEditing(true)
        refresh()
        currentThread(c) { [weak self] parent in
            guard let self = self else { return }
            guard let parent = parent else { return self.finish(error: nil, ambiguous: false) }
            self.parents[c] = parent
            let meta = ArenaShare.metadata(seriesId: self.draft.seriesId, roundId: self.draft.roundId,
                                           day: self.draft.day, appVersion: UIApplication.appVersion)
            let op = HiveOp.comment(parentAuthor: parent.author, parentPermlink: parent.permlink, author: self.draft.user,
                                    permlink: permlink, title: "", body: text, jsonMetadata: meta)
            HiveBroadcaster.broadcast([op], role: .posting) { [weak self] r in
                guard let self = self else { return }
                if r.ok {
                    self.posting = false
                    self.onShared?(ArenaShare.replyURL(c, author: self.draft.user, permlink: permlink))
                    self.dismiss(animated: true)
                    return
                }
                self.finish(error: r.error, ambiguous: r.ambiguous)
            }
        }
    }

    private func finish(error: String?, ambiguous: Bool) {
        posting = false
        if ambiguous { containerLocked = true }
        errorLabel.text = [ArenaText.shareFailed, error].compactMap { $0 }.joined(separator: "\n")
        errorLabel.isHidden = false
        refresh()
    }

    /// The container's current thread post (looked up once per composer, so a retry replies
    /// under the same parent). nil when no node answered or it has none.
    private func currentThread(_ c: ArenaShare.Container, completion: @escaping ((author: String, permlink: String)?) -> Void) {
        if let p = parents[c] { return completion(p) }
        FriendsAPI.rpc("bridge.get_account_posts", params: ["sort": "posts", "account": c.rawValue, "limit": 5, "observer": ""],
                       timeout: 10) { result in
            completion(ArenaShare.pickContainerPost(result as? [[String: Any]] ?? [], container: c))
        }
    }

    // MARK: - Layout

    private func buildUI() {
        let title = UILabel()
        title.text = ArenaText.shareButton
        title.font = .systemFont(ofSize: 20, weight: .bold)
        title.textColor = UIColor(white: 0.1, alpha: 1)
        title.numberOfLines = 0
        title.accessibilityTraits = UIAccessibilityTraitHeader

        textView.font = .systemFont(ofSize: 16)
        textView.textColor = UIColor(white: 0.1, alpha: 1)
        textView.backgroundColor = .white
        textView.layer.borderColor = UIColor(white: 0.82, alpha: 1).cgColor
        textView.layer.borderWidth = 1
        textView.layer.cornerRadius = 10
        textView.textContainerInset = UIEdgeInsets(top: 10, left: 6, bottom: 10, right: 6)
        textView.isScrollEnabled = false
        textView.delegate = self
        textView.accessibilityLabel = ArenaText.shareButton
        textView.accessibilityIdentifier = "arenaShareText"
        textView.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true

        hintLabel.font = .systemFont(ofSize: 13)
        hintLabel.textColor = .darkGray
        hintLabel.numberOfLines = 0
        hintLabel.accessibilityIdentifier = "arenaShareHint"

        let whereLabel = UILabel()
        whereLabel.text = ArenaText.shareWhere
        whereLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        whereLabel.textColor = .gray
        for (i, c) in ArenaShare.Container.allCases.enumerated() { picker.insertSegment(withTitle: c.label, at: i, animated: false) }
        picker.selectedSegmentIndex = 0
        picker.selectedSegmentTintColor = brandRed
        picker.setTitleTextAttributes([NSAttributedStringKey.foregroundColor: UIColor.white], for: .selected)
        picker.accessibilityLabel = ArenaText.shareWhere
        picker.accessibilityIdentifier = "arenaShareWhere"
        picker.addTarget(self, action: #selector(containerChanged), for: .valueChanged)

        errorLabel.font = .systemFont(ofSize: 14, weight: .medium)
        errorLabel.textColor = UIColor(red: 0.69, green: 0.06, blue: 0.17, alpha: 1)
        errorLabel.numberOfLines = 0
        errorLabel.isHidden = true
        errorLabel.accessibilityIdentifier = "arenaShareError"

        cancelButton.setTitle(ArenaText.shareCancel, for: .normal)
        cancelButton.setTitleColor(.darkGray, for: .normal)
        cancelButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        postButton.setTitleColor(.white, for: .normal)
        postButton.setTitleColor(.white, for: .disabled)
        postButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .bold)
        postButton.layer.cornerRadius = 12
        postButton.contentEdgeInsets = UIEdgeInsets(top: 0, left: 24, bottom: 0, right: 24)
        postButton.heightAnchor.constraint(equalToConstant: 46).isActive = true
        postButton.accessibilityIdentifier = "arenaSharePost"
        postButton.addTarget(self, action: #selector(postTapped), for: .touchUpInside)
        spinner.hidesWhenStopped = true
        let buttons = UIStackView(arrangedSubviews: [cancelButton, UIView(), spinner, postButton])
        buttons.alignment = .center
        buttons.spacing = 12

        let stack = UIStackView(arrangedSubviews: [title, textView, hintLabel, whereLabel, picker, errorLabel, buttons])
        stack.axis = .vertical
        stack.spacing = 10
        stack.setCustomSpacing(16, after: hintLabel)
        stack.setCustomSpacing(18, after: errorLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.keyboardDismissMode = .interactive
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20)
        ])
    }
}
