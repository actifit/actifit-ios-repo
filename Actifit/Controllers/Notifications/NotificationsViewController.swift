//
//  NotificationsViewController.swift
//  Actifit
//
//  Created by Ali Jaber on 25/07/2023.
//

import UIKit
import SafariServices
import Combine
class NotificationsViewController: UIViewController {
    @IBOutlet weak var backButton: UIButton!
    let refreshControl = UIRefreshControl()

    @IBOutlet weak var tableView: UITableView!
    let notificationModel = NotificationViewModel()
    // True while this screen's own loader is up, so leaving never hides another screen's loader.
    private var isShowingLoader = false
    override func viewDidLoad() {
        super.viewDidLoad()
        setUI()

        // Do any additional setup after loading the view.
    }
    
    // The loader sits on the window, and once this screen is gone nothing else would hide it.
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setLoaderStatus(showLoader: false)
    }
    
    // The model keeps these subscriptions and this screen keeps the model, so they hold self weakly.
    private func setBinding() {
        notificationModel.loaderStatusPublisher.sink { [weak self] showLoader in
            self?.setLoaderStatus(showLoader: showLoader)
        }.store(in: &notificationModel.cancellables)
        
        // Rows already on screen are checked again when @hiveio's phishing list changes.
        NotificationCenter.default.publisher(for: PhishingList.changed).receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.tableView.reloadData()
        }.store(in: &notificationModel.cancellables)

        notificationModel.notificationsPublisher.receive(on: DispatchQueue.main).sink { [weak self] dataReceived in
            if dataReceived {
                self?.tableView.reloadData()
            }
        }.store(in: &notificationModel.cancellables)
    }
    
    
    @IBAction func onBackTapped(_ sender: Any) {
        navigationController?.popViewController(animated: true)
    }
    
    private func setUI() {
        refreshControl.addTarget(self, action: #selector(pullToRefresh), for: .valueChanged)
        refreshControl.tintColor = .gray
        refreshControl.attributedTitle = NSAttributedString(string: "Pull to refresh")
        tableView.refreshControl = refreshControl

        backButton.tintColor = UIColor.white
        setBinding()
        tableView.register(UINib(nibName: "NotificationsCell", bundle: nil), forCellReuseIdentifier: "NotificationsCell")
        self.navigationController?.navigationBar.isHidden = true
    }

    @objc func pullToRefresh(_ sender: Any) {
        Task {
            await notificationModel.getNotifications()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            self.refreshControl.endRefreshing()
        }
    }

    static func create() -> NotificationsViewController {
        let vc = UIStoryboard(name: "Notifications", bundle: nil).instantiateViewController(withIdentifier: "NotificationsViewController") as! NotificationsViewController
        return vc
    }
    
    private func openLink(url: String) {
        if let finalURL = URL(string: url) {
            present(SFSafariViewController(url: finalURL), animated: true)
        }
    }
    
    private func setLoaderStatus(showLoader: Bool) {
        guard showLoader != isShowingLoader else { return }
        isShowingLoader = showLoader
        showLoader ? SwiftLoader().sharedInstance.show(animated: true) : SwiftLoader().sharedInstance.hide()
    }
    

}

extension NotificationsViewController: UITableViewDelegate {
    
}

extension NotificationsViewController: UITableViewDataSource {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return notificationModel.notificationsList.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "NotificationsCell") as? NotificationsCell
        let notification = notificationModel.notificationsList[indexPath.row]
        cell?.notificationModel = notification
        cell?.onLinkTapped = { [weak self] url in
            // Friend notifications open the native Friends screen instead of the web page.
            if let tabs = self?.tabBarController as? TabbarController,
               notification.type == "friendship_request" || notification.type == "friendship_acceptance" {
                tabs.showFriends(tab: notification.type == "friendship_request" ? .requests : .friends)
                return
            }
            // Arena links open the native challenge screen, in the Arena tab so Back leads there.
            if let tabs = self?.tabBarController as? TabbarController, let id = ArenaLogic.challengeId(fromURL: url) {
                tabs.showArena(challengeId: id)
                return
            }
            // A gadget gift (Frosty Friend) or a gadget reward (Sleigh Bell, Spotlight Star) opens
            // the Market tab, as on Android: by its market link, or by type whatever the link.
            if let tabs = self?.tabBarController as? TabbarController,
               GadgetDisplay.isMarketLink(url) || notification.type == "gadget_reward" {
                tabs.showMarket()
                return
            }
            // The logged-in user's own badge reminder opens Badge progress.
            if let tabs = self?.tabBarController as? TabbarController, BadgeLogic.badgesUser(fromURL: url) == arenaCurrentUser() {
                tabs.showBadges()
                return
            }
            self?.openLink(url: url)
        }
        return cell!
    }
    
    
}
