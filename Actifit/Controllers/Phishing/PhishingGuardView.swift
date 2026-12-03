//
//  PhishingGuardView.swift
//  Actifit
//
//  Text by an account on @hiveio's phishing list (PhishingList.swift), shown behind a warning.
//  The reader can still read it (many listed accounts were hacked, not malicious), but only as
//  plain text in a label, with its web addresses broken: no links, images or markup.
//

import SwiftUI
import UIKit

extension PhishingList {

    private static var timer: Timer?

    /// Loads the list now and keeps it fresh while the app runs. Call once at launch.
    static func start() {
        #if DEBUG
        // UI tests: `-phishingStub name1,name2` stands in for the server (never in release builds).
        if let stub = UserDefaults.standard.string(forKey: "phishingStub") {
            return apply(Set(stub.split(separator: ",").map(String.init).filter(isValidName)), now: .distantFuture)
        }
        #endif
        load()
        guard timer == nil else { return }
        // Wakes every minute (also while scrolling); load() decides whether a refresh or a retry is due.
        let t = Timer(timeInterval: retryInterval, repeats: true) { _ in load() }
        RunLoop.main.add(t, forMode: .commonModes)
        timer = t
        NotificationCenter.default.addObserver(forName: .UIApplicationWillEnterForeground, object: nil, queue: .main) { _ in load() }
    }
}

enum PhishingStyle {
    static let border = UIColor(red: 0xE0 / 255, green: 0xA8 / 255, blue: 0x00 / 255, alpha: 1)
    static let background = UIColor(red: 0xFF / 255, green: 0xF8 / 255, blue: 0xE1 / 255, alpha: 1)
    static let text = UIColor(red: 0x5C / 255, green: 0x44 / 255, blue: 0x00 / 255, alpha: 1)
}

/// UIKit version (Waves replies). `onToggle` runs after the text is shown or hidden, so the
/// containing cell can update its height.
final class PhishingGuardView: UIView {

    var onToggle: (() -> Void)?
    private let body: String
    private let notice = UILabel()
    private let toggle = UIButton(type: .system)
    private let text = UILabel()

    init(author: String, body: String) {
        self.body = body
        super.init(frame: .zero)
        backgroundColor = PhishingStyle.background
        layer.borderColor = PhishingStyle.border.cgColor
        layer.borderWidth = 1
        layer.cornerRadius = 6
        accessibilityIdentifier = "phishingGuard"

        notice.text = PhishingText.notice(author)
        notice.font = .systemFont(ofSize: 15, weight: .semibold)
        notice.textColor = PhishingStyle.text
        notice.numberOfLines = 0

        toggle.setTitle(PhishingText.show, for: .normal)
        toggle.setTitleColor(PhishingStyle.text, for: .normal)
        toggle.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
        toggle.contentHorizontalAlignment = .leading
        toggle.accessibilityIdentifier = "phishingToggle"
        toggle.addTarget(self, action: #selector(toggleText), for: .touchUpInside)

        text.font = .systemFont(ofSize: 15)
        text.textColor = PhishingStyle.text
        text.numberOfLines = 0
        text.isHidden = true
        text.accessibilityIdentifier = "phishingText"

        let stack = UIStackView(arrangedSubviews: [notice, toggle, text])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func toggleText() {
        let reveal = text.isHidden
        // The text is made only when asked for.
        text.text = reveal ? PhishingText.defanged(body) : nil
        text.isHidden = !reveal
        toggle.setTitle(reveal ? PhishingText.hide : PhishingText.show, for: .normal)
        onToggle?()
    }
}

/// SwiftUI version (feed comments).
struct PhishingGuard: View {
    let author: String
    let text: String
    @State private var revealed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(PhishingText.notice(author))
                .font(.system(size: 15, weight: .semibold))
            Button(revealed ? PhishingText.hide : PhishingText.show) { revealed.toggle() }
                .font(.system(size: 14, weight: .medium))
                .accessibilityIdentifier("phishingToggle")
            if revealed {
                // Text(verbatim:) so the body is never read as Markdown (which would make links).
                Text(verbatim: PhishingText.defanged(text))
                    .font(.system(size: 15))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("phishingText")
            }
        }
        .foregroundColor(Color(PhishingStyle.text))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .background(Color(PhishingStyle.background))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(PhishingStyle.border), lineWidth: 1))
        .cornerRadius(6)
        .accessibilityElement(children: .contain)   // keeps the button's and text's own identifiers
        .accessibilityIdentifier("phishingGuard")
    }
}
