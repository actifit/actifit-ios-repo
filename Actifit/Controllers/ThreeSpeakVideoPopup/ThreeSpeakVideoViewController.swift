//
//  ThreeSpeakVideoViewController.swift
//  Actifit
//
//  "Your videos", as Android's video sheet: upload a video to 3Speak, see the recent uploads,
//  and add one to the report when opened from Post & Earn.
//

import UIKit

final class ThreeSpeakVideoViewController: UIViewController, VideoPickerDelegate {
    private let attached: String?
    private let onAdd: ((ThreeSpeakVideo) -> Void)?

    private let owner = arenaCurrentUser()
    private let picker = VideoPickerManager()
    private let uploader = ThreeSpeakUploader.shared
    private var loading = false

    private let subtitle = WorkoutUI.label(VideoText.subtitle(0), size: 13, color: WorkoutUI.muted)
    private let galleryButton = WorkoutUI.primaryButton(VideoText.gallery)
    private let recordButton = WorkoutUI.outlineButton(VideoText.record)
    private let refreshButton = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(activityIndicatorStyle: .medium)
    private let list = UIStackView()

    private let uploadCard = WorkoutUI.card()
    private let uploadFrame = UIImageView()
    private let uploadMeta = WorkoutUI.label("", size: 13, color: WorkoutUI.muted)
    private let uploadBytes = WorkoutUI.label("", size: 13, color: WorkoutUI.muted)
    private let uploadBar = UIProgressView(progressViewStyle: .default)

    /// `onAdd` is set on the report screen only: the rows then offer "Add". `attached` is the
    /// permlink of the video already in the report.
    init(attached: String? = nil, onAdd: ((ThreeSpeakVideo) -> Void)? = nil) {
        self.attached = attached
        self.onAdd = onAdd
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        overrideUserInterfaceStyle = .light
        picker.delegate = self

        // A fixed size: the button doesn't grow with the text size, and the icon would stretch.
        refreshButton.setImage(UIImage(systemName: "arrow.clockwise", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18)), for: .normal)
        refreshButton.accessibilityLabel = VideoText.refresh
        refreshButton.addTarget(self, action: #selector(load), for: .touchUpInside)
        let bar = WorkoutUI.header(in: self, title: VideoText.title, back: #selector(close), trailing: refreshButton)
        let (_, stack) = WorkoutUI.scrollStack(in: view, below: bar)

        galleryButton.addTarget(self, action: #selector(pickFromGallery), for: .touchUpInside)
        recordButton.addTarget(self, action: #selector(recordVideo), for: .touchUpInside)
        recordButton.isHidden = !UIImagePickerController.isSourceTypeAvailable(.camera)
        buildUploadCard()
        list.axis = .vertical
        list.spacing = 12
        [subtitle, galleryButton, recordButton, uploadCard.0, spinner, list].forEach(stack.addArrangedSubview)

        NotificationCenter.default.addObserver(self, selector: #selector(uploadChanged), name: ThreeSpeakUploader.changed, object: nil)
        showUpload()
        load()
    }

    @objc private func close() { dismiss(animated: true) }

    // MARK: - Upload

    @objc private func pickFromGallery() { picker.presentVideoPicker(in: self) }
    @objc private func recordVideo() { picker.recordVideo(in: self) }

    func didSelect(videoUrl: URL) {
        guard uploader.current == nil else { return WorkoutUI.toast(self, VideoText.oneAtATime) }
        // The picker's file is temporary, so take it before the picker closes. Copied, not moved:
        // it can be in the picker's own folder, where an iPhone doesn't let the app move it.
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("video-" + UUID().uuidString)
            .appendingPathExtension(videoUrl.pathExtension.isEmpty ? "mov" : videoUrl.pathExtension)
        do {
            try FileManager.default.copyItem(at: videoUrl, to: file)
            try? FileManager.default.removeItem(at: videoUrl)
            uploader.start(file: file, owner: owner)
        } catch {
            WorkoutUI.toast(self, VideoText.failed)
        }
    }

    func didCancel() {}

    private func buildUploadCard() {
        uploadFrame.contentMode = .scaleAspectFill
        uploadFrame.clipsToBounds = true
        uploadFrame.layer.cornerRadius = 8
        uploadFrame.backgroundColor = WorkoutUI.fill
        uploadFrame.widthAnchor.constraint(equalToConstant: 72).isActive = true
        uploadFrame.heightAnchor.constraint(equalToConstant: 72).isActive = true
        uploadBar.progressTintColor = WorkoutUI.red
        let text = UIStackView(arrangedSubviews: [
            WorkoutUI.label(VideoText.uploading, weight: .semibold), uploadMeta, uploadBar, uploadBytes,
            WorkoutUI.label(VideoText.uploadNote, size: 12, color: WorkoutUI.muted)
        ])
        text.axis = .vertical
        text.spacing = 4
        let row = UIStackView(arrangedSubviews: [uploadFrame, text])
        row.spacing = 12
        row.alignment = .top
        uploadCard.1.addArrangedSubview(row)
    }

    @objc private func uploadChanged() {
        showUpload()
        if uploader.current == nil { load() }
    }

    private func showUpload() {
        // Another account's upload (the user switched meanwhile) isn't shown here.
        let upload = uploader.current.flatMap { $0.owner == owner ? $0 : nil }
        uploadCard.0.isHidden = upload == nil
        [galleryButton, recordButton].forEach {
            $0.isEnabled = upload == nil
            $0.alpha = upload == nil ? 1 : 0.4
        }
        guard let u = upload else { return }
        uploadFrame.image = u.frame
        let size = mb(u.total)
        uploadMeta.text = u.total == 0 ? "" : (u.seconds > 0 ? ThreeSpeakVideo.durationLabel(u.seconds) + " · " : "") + size + " MB"
        uploadBar.progress = u.total > 0 ? Float(u.sent) / Float(u.total) : 0
        uploadBytes.text = u.sent > 0 ? VideoText.bytes(mb(u.sent), size) : VideoText.starting
    }

    private func mb(_ bytes: Int) -> String {
        return String(format: "%.1f", locale: Copy.locale, Double(bytes) / 1_048_576)
    }

    // MARK: - List

    @objc private func load() {
        guard !loading else { return }
        loading = true
        refreshButton.isEnabled = false
        spinner.startAnimating()
        Task { @MainActor in
            let videos = await uploader.uploads(owner: owner)
            loading = false
            refreshButton.isEnabled = true
            spinner.stopAnimating()
            show(videos)
        }
    }

    /// nil: the list didn't load; what was shown stays.
    private func show(_ videos: [ThreeSpeakVideo]?) {
        guard let videos = videos else {
            if list.arrangedSubviews.isEmpty {
                list.addArrangedSubview(WorkoutUI.label(VideoText.loadFailed, color: WorkoutUI.muted))
            } else {
                WorkoutUI.toast(self, VideoText.loadFailed)
            }
            return
        }
        subtitle.text = VideoText.subtitle(ThreeSpeakVideo.uploadsInLastDay(videos))
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard !videos.isEmpty else {
            list.addArrangedSubview(WorkoutUI.label(VideoText.emptyTitle, size: 18, weight: .bold))
            list.addArrangedSubview(WorkoutUI.label(VideoText.emptyBody))
            VideoText.tips.forEach { list.addArrangedSubview(WorkoutUI.label("• " + $0, size: 14, color: WorkoutUI.muted)) }
            return
        }
        list.addArrangedSubview(WorkoutUI.label(VideoText.recent, size: 16, weight: .bold))
        videos.forEach { list.addArrangedSubview(row($0)) }
    }

    private func row(_ video: ThreeSpeakVideo) -> UIView {
        let when = [created(video), video.duration > 0 ? ThreeSpeakVideo.durationLabel(video.duration) : ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        let playable = ![.missing, .failed, .deleted].contains(video.status)
        let thumb = UIButton(type: .custom)
        thumb.backgroundColor = playable ? UIColor(white: 0.2, alpha: 1) : WorkoutUI.fill
        thumb.layer.cornerRadius = 8
        thumb.clipsToBounds = true
        thumb.tintColor = playable ? .white : WorkoutUI.muted
        thumb.setImage(UIImage(systemName: playable ? "play.circle.fill" : "exclamationmark.triangle"), for: .normal)
        thumb.widthAnchor.constraint(equalToConstant: 72).isActive = true
        thumb.heightAnchor.constraint(equalToConstant: 72).isActive = true
        if playable {
            thumb.accessibilityLabel = VideoText.play + ", " + when
            thumb.addAction(UIAction { _ in ThreeSpeakVideoViewController.open(URL(string: video.embedURL)) }, for: .touchUpInside)
            if let url = (video.frame ?? video.thumbnail).flatMap({ URL(string: $0) }) {
                let picture = UIImageView(frame: CGRect(x: 0, y: 0, width: 72, height: 72))
                picture.contentMode = .scaleAspectFill
                picture.layer.zPosition = -1   // under the play icon
                thumb.addSubview(picture)
                WorkoutImages.load(url) { picture.image = $0 }
            }
        } else {
            thumb.isUserInteractionEnabled = false
            thumb.isAccessibilityElement = false
        }

        let text = UIStackView(arrangedSubviews: [
            WorkoutUI.label(when, size: 14, weight: .semibold),
            WorkoutUI.label(VideoText.status(video), size: 13, weight: .semibold, color: color(video.status))
        ])
        text.axis = .vertical
        text.spacing = 4

        let line = UIStackView(arrangedSubviews: [thumb, text])
        line.spacing = 12
        line.alignment = .center
        if let button = button(video) {
            button.accessibilityLabel = (button.currentTitle ?? "") + ", " + when
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            line.addArrangedSubview(button)
        }
        return line
    }

    private func button(_ video: ThreeSpeakVideo) -> UIButton? {
        if video.status == .posted {
            let b = WorkoutUI.outlineButton(VideoText.viewPost)
            b.addAction(UIAction { _ in ThreeSpeakVideoViewController.open(video.postURL) }, for: .touchUpInside)
            return b
        }
        guard let onAdd = onAdd, video.canAttach(uploadedHere: uploader.uploadedHere.contains(video.permlink)) else { return nil }
        let isAttached = video.permlink == attached
        let b = WorkoutUI.outlineButton(isAttached ? VideoText.added : VideoText.add)
        b.isEnabled = !isAttached
        b.alpha = isAttached ? 0.5 : 1
        b.addAction(UIAction { [weak self] _ in
            onAdd(video)
            self?.close()
        }, for: .touchUpInside)
        return b
    }

    private func created(_ video: ThreeSpeakVideo) -> String {
        guard let date = ThreeSpeakVideo.date(video.created) else { return "" }
        let f = DateFormatter()
        f.locale = Copy.locale
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true   // "Today", "Yesterday"
        return f.string(from: date)
    }

    private func color(_ status: ThreeSpeakVideo.Status) -> UIColor {
        switch status {
        case .uploading, .processing: return UIColor(red: 0.60, green: 0.38, blue: 0, alpha: 1)
        case .published: return UIColor(red: 0.05, green: 0.45, blue: 0.18, alpha: 1)
        case .failed, .missing: return UIColor(red: 0.72, green: 0.11, blue: 0.11, alpha: 1)
        case .deleted, .posted, .unknown: return WorkoutUI.muted
        }
    }

    private static func open(_ url: URL?) {
        if let url = url { UIApplication.shared.open(url) }
    }
}
