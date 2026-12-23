//
//  ReferralsPopupViewController.swift
//  Actifit
//
//  Created by Ali Jaber on 28/08/2023.
//

import UIKit
import Down
import WebKit

class ReferralsPopupViewController: UIViewController {
    var referralsList: [ReferralObject] = []
    @IBOutlet weak var referralsCountLabel: UILabel!
    @IBOutlet weak var checkMarkImageView: UIImageView!
    @IBOutlet weak var shareBtn: UIButton!
    @IBOutlet weak var copyBtn: UIButton!
    @IBOutlet weak var fullReferralLinkLabel: UILabel!
    @IBOutlet weak var referralLinkLabel: UILabel!
    @IBOutlet weak var sucessfulReferralsLabel: UILabel!
    var reportView: ReportPreView!
    @IBOutlet weak var referralView: UIView!

    @IBOutlet weak var titleLabel: UILabel!

    override func viewDidLoad() {
        super.viewDidLoad()
        updateMarkDownView()
        setUI()
        getReferrals()
        addSignupLinksButton()
        
        // Do any additional setup after loading the view.
    }
    
    static func create() ->ReferralsPopupViewController {
        let vc = UIStoryboard(name: "ReferralsPopup", bundle: nil).instantiateViewController(withIdentifier: "ReferralsPopupViewController") as! ReferralsPopupViewController
        vc.modalPresentationStyle = .overFullScreen
        return vc
    }
    
    func getReferrals() {
        if let userName = User.current()?.steemit_username {
            API().getReferrals(username: userName) { info, statusCode in
                if let response = info as? String {
                    let data = response.utf8Data()
                    let decoder = JSONDecoder()
                    do {
                        self.referralsList = try decoder.decode([ReferralObject].self, from: data)
                        print(self.referralsList)
                        DispatchQueue.main.async {
                            self.referralsCountLabel.text = String(self.referralsList.count)
                        }
                       
                    } catch let error {
                        print(error.localizedDescription)
                    }
                }
            } failure: { error in
                
            }

        }
    }
    
    
    func updateMarkDownView(){
        let webView = WKWebView(frame: referralView.bounds)
              webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
       
        referralView.addSubview(webView)

              // Define the HTML content
        let htmlContent = """
              <style>
                  body {
                      font-family: -apple-system, system-ui, BlinkMacSystemFont, "Segoe UI", "Helvetica Neue", Arial, sans-serif;
                      font-size: 48px; /* Adjust the font size as needed */
                      color: black;
                  }
              </style>
              For every referral that signs up to actifit using your referral link, you earn:<br><br>
              <ul>
                  <li>One-time AFIT amount equal to 20% of the AFIT rewards your referral earns upon successful signup! (usually minimum 20 AFIT)</li>
                  <li>Up to 35% of your referral's actifit report rewards for one month, across all tokens rewarded (AFIT, HIVE, ...)</li>
              </ul>
              """
              webView.loadHTMLString(htmlContent, baseURL: nil)

    }

    
    @IBAction func copyBtnTapped(_ sender: Any) {
        if let username = User.current()?.steemit_username {
            UIPasteboard.general.string = "https://actifit.io/signup?referrer=\(username)"
            showToast(message: "Copied", width: 80, height: 40)
            rotateImage(rotateButton: copyBtn)
           
        }
    }
    
    @objc func rotateImage(rotateButton: UIButton) {
        // Create a basic animation for the rotation
        let rotationAnimation = CABasicAnimation(keyPath: "transform.rotation")
        rotationAnimation.fromValue = 0.0
        rotationAnimation.toValue = Double.pi * 2.0 // 360 degrees in radians
        rotationAnimation.duration = 1.0 // Adjust the duration as needed

        // Set the animation properties
        rotationAnimation.repeatCount = 1
        rotationAnimation.isRemovedOnCompletion = false

        // Add the animation to the button's layer
        rotateButton.layer.add(rotationAnimation, forKey: "rotate")
        

    }
    
    
    @IBAction func shareBtnTapped(_ sender: Any) {
        if let username = User.current()?.steemit_username {
            rotateImage(rotateButton: shareBtn)
            let itemsToShare = ["https://actifit.io/signup?referrer=\(username)"]
            
            // Create an instance of UIActivityViewController with the items to share
            let activityViewController = UIActivityViewController(activityItems: itemsToShare, applicationActivities: nil)
            
            // On iPad, you need to specify a source view and arrow direction
         //   if let popoverController = activityViewController.popoverPresentationController {
               // popoverController.sourceView = sender
                //popoverController.sourceRect = sender.bounds
          //  }
            
            // Present the UIActivityViewController
            self.present(activityViewController, animated: true, completion: nil)
        }
    }

    private func setUI() {
        referralsCountLabel.textColor = .primaryGreenColor()
        checkMarkImageView.image = ApplicationHelper.generateImageFromUnicode(unicode: 10003)
        shareBtn.setAttributedTitle(NSAttributedString.generateFontAwesomeString(code: AwesomeButtonCodes.shareIcon.rawValue, size: 25), for: .normal)
        copyBtn.setAttributedTitle(NSAttributedString.generateFontAwesomeString(code: AwesomeButtonCodes.copyIcon.rawValue, size: 25), for: .normal)
        sucessfulReferralsLabel.text = NSLocalizedString("successful_referrals", comment: "")
        referralLinkLabel.text = NSLocalizedString("your_referral_link", comment: "")
        if let userName = User.current()?.steemit_username {
            fullReferralLinkLabel.text = "https://actifit.io/signup?referrer=\(userName)"
        }
    }
    
    @IBAction func closeBtnTapped(_ sender: Any) {
        dismiss(animated: true)
    }
    
    
}

extension ReferralsPopupViewController {
    /// "Free signup links", placed above Close in the popup's column.
    func addSignupLinksButton() {
        let b = UIButton(type: .system)
        b.setTitle(SignupLinksText.button, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        b.setTitleColor(.primaryRedColor(), for: .normal)
        b.accessibilityIdentifier = "freeSignupLinks"
        b.addTarget(self, action: #selector(openSignupLinks), for: .touchUpInside)
        b.heightAnchor.constraint(equalToConstant: 40).isActive = true
        if let column = referralView?.superview as? UIStackView {
            column.insertArrangedSubview(b, at: max(column.arrangedSubviews.count - 1, 0))
        } else {
            b.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(b)
            NSLayoutConstraint.activate([
                b.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                b.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12)
            ])
        }
    }

    @objc func openSignupLinks() {
        present(FreeSignupLinksViewController(), animated: true)
    }
}

/// The user's free signup links: claim a new batch when one is open, copy or share each link.
final class FreeSignupLinksViewController: UIViewController {
    private let stack = UIStackView()
    private let claimButton = UIButton(type: .system)
    private let linksStack = UIStackView()
    private let spinner = UIActivityIndicatorView(activityIndicatorStyle: .gray)
    private var user: String { return (User.current()?.steemit_username ?? "").lowercased() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20)
        ])

        let header = UIStackView()
        header.axis = .horizontal
        let title = UILabel()
        title.text = SignupLinksText.title
        title.font = .systemFont(ofSize: 20, weight: .bold)
        title.accessibilityTraits = UIAccessibilityTraitHeader
        let close = UIButton(type: .system)
        close.setTitle(SignupLinksText.done, for: .normal)
        close.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        close.setContentHuggingPriority(.required, for: .horizontal)
        header.addArrangedSubview(title)
        header.addArrangedSubview(close)
        stack.addArrangedSubview(header)

        let desc = UILabel()
        desc.text = SignupLinksText.desc
        desc.numberOfLines = 0
        desc.font = .systemFont(ofSize: 15)
        desc.textColor = .darkGray
        stack.addArrangedSubview(desc)

        claimButton.setTitle(SignupLinksText.claim, for: .normal)
        claimButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .bold)
        claimButton.setTitleColor(.white, for: .normal)
        claimButton.backgroundColor = .primaryRedColor()
        claimButton.layer.cornerRadius = 10
        claimButton.heightAnchor.constraint(equalToConstant: 46).isActive = true
        claimButton.addTarget(self, action: #selector(claimTapped), for: .touchUpInside)
        claimButton.isHidden = true
        stack.addArrangedSubview(claimButton)

        let available = UILabel()
        available.text = SignupLinksText.available
        available.font = .systemFont(ofSize: 16, weight: .semibold)
        stack.addArrangedSubview(available)
        linksStack.axis = .vertical
        linksStack.spacing = 10
        stack.addArrangedSubview(linksStack)
        stack.addArrangedSubview(spinner)
        load()
    }

    @objc private func closeTapped() { dismiss(animated: true) }

    /// A session call (x-acti-token). A missing or expired session logs in again quietly and
    /// retries once, as the badge claim does; that reply means nothing was processed.
    private func call(_ path: String, post: Bool = false, mayRefresh: Bool = true, done: @escaping (Any?) -> Void) {
        let retry = { [weak self] in
            TokenManager.shared.refreshToken { ok in
                DispatchQueue.main.async {
                    if ok { self?.call(path, post: post, mayRefresh: false, done: done) } else { done(nil) }
                }
            }
        }
        if mayRefresh && UserDefaults.standard.authToken.isEmpty { return retry() }
        guard let url = URL(string: "https://api.actifit.io/" + path) else { return done(nil) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.addBroadCastHeaderWhenAfitSent()   // Content-Type and x-acti-token: Bearer <session>
        if post {
            request.httpMethod = "POST"
            request.httpBody = Data("{}".utf8)
        }
        URLSession.shared.dataTask(with: request) { data, _, _ in
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) }
            DispatchQueue.main.async {
                if mayRefresh, let doc = json as? [String: Any], SessionReply.isExpired(doc) { return retry() }
                done(json)
            }
        }.resume()
    }

    private func load() {
        let u = HiveURL.component(user)
        spinner.startAnimating()
        // One after the other, so a stale session is renewed once, not twice at the same time.
        call("claimableFreeAccounts/" + u) { [weak self] claimable in
            self?.claimButton.isHidden = !SignupLinks.canClaim(claimable)
            self?.call("myFreeSignupLinks/?user=" + u) { json in
                self?.spinner.stopAnimating()
                self?.show(SignupLinks.codes(json))
            }
        }
    }

    private func show(_ codes: [String]) {
        linksStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let links = codes.compactMap { SignupLinks.url(code: $0, referrer: user) }
        guard !links.isEmpty else {
            let none = UILabel()
            none.text = SignupLinksText.none
            none.textColor = .gray
            none.numberOfLines = 0
            linksStack.addArrangedSubview(none)
            return
        }
        for link in links { linksStack.addArrangedSubview(row(link)) }
    }

    private func row(_ link: String) -> UIView {
        let label = UILabel()
        label.text = link
        label.font = .systemFont(ofSize: 13)
        label.numberOfLines = 0
        label.lineBreakMode = .byCharWrapping
        let copy = UIButton(type: .system)
        copy.setImage(UIImage(systemName: "doc.on.doc"), for: .normal)
        copy.accessibilityLabel = SignupLinksText.copyLink
        copy.addAction(UIAction { [weak self] _ in
            UIPasteboard.general.string = link
            self?.showToast(message: SignupLinksText.copied)
        }, for: .touchUpInside)
        let share = UIButton(type: .system)
        share.setImage(UIImage(systemName: "square.and.arrow.up"), for: .normal)
        share.accessibilityLabel = SignupLinksText.shareLink
        share.addAction(UIAction { [weak self, weak share] _ in
            let sheet = UIActivityViewController(activityItems: [SignupLinksText.shareText(link)], applicationActivities: nil)
            sheet.popoverPresentationController?.sourceView = share
            self?.present(sheet, animated: true)
        }, for: .touchUpInside)
        [copy, share].forEach {
            $0.setContentHuggingPriority(.required, for: .horizontal)
            $0.widthAnchor.constraint(equalToConstant: 36).isActive = true
        }
        let row = UIStackView(arrangedSubviews: [label, copy, share])
        row.axis = .horizontal
        row.spacing = 8
        row.alignment = .center
        row.layoutMargins = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 6)
        row.isLayoutMarginsRelativeArrangement = true
        row.backgroundColor = UIColor(white: 0.96, alpha: 1)
        row.layer.cornerRadius = 8
        return row
    }

    @objc private func claimTapped() {
        claimButton.isEnabled = false
        // POST with the session (bot 0.3.30; the old GET claim answers 404).
        call("claimFreeSignupAccounts/" + HiveURL.component(user), post: true) { [weak self] json in
            guard let self = self else { return }
            self.claimButton.isEnabled = true
            if SignupLinks.claimed(json) {
                self.claimButton.isHidden = true
                self.load()
            } else {
                self.showAlertWith(title: nil, message: SignupLinks.refusal(json) ?? SignupLinksText.claimFailed)
            }
        }
    }
}

extension ReferralsPopupViewController: WKNavigationDelegate {
    
}
