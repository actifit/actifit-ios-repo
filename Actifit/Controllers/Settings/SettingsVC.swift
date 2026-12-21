//
//  SettingsVC.swift
//  Actifit
//
//  Settings, laid out like Android's: one white card per topic on a light grey page, red card
//  titles, and Save Settings pinned at the bottom. Labels use Android's keys, so the two apps
//  share translations. iOS differences: the data source is Apple Health or the phone's own
//  sensors (Android: Health Connect), and there is no dark mode, background tracking or
//  battery tip, since the app has no such modes on iOS.
//

import UIKit
import Localizr_swift

final class SettingsVC: UIViewController {

  // MARK: State (read from the saved settings each time the screen appears)

  private var trackingMode: TrackingMode = .device
  private var postToBlurt = false
  private var payout: Payout = .half
  private var notificationsActive = false
  private var notificationTypes: [NotificationServer] = []
  private var isMetric = true
  private var donateToCharity = false
  private var charities: [Charity] = []
  private var charityName = ""
  private var charityDisplayName = ""
  private var reminderOn = false
  private var reminderTime = Date()
  private var languageIndex = 0
  /// The account's settings on the server win over the phone's copy (another device may have
  /// changed them); nil until they load. Updated by a successful save.
  private var serverNotificationsActive: Bool?
  private var serverPostToBlurt: Bool?

  private enum Payout { case half, fullPower, liquid, decline }

  static let languages = ["English", "Portuguesa", "한국어", "العربية", "Yoruba", "Nederlands", "हिंदी", "Italiano", "Deutsche"]
  private static let localeCodes = ["en", "pt-PT", "ko", "ar", "yo", "nl", "hi", "it", "de"]

  // MARK: Views

  private let brandRed = UIColor.primaryRedColor()
  private let pageBg = UIColor(red: 0.96, green: 0.96, blue: 0.96, alpha: 1)
  private let onSurface = UIColor(red: 0.13, green: 0.13, blue: 0.13, alpha: 1)
  private let textSecondary = UIColor(red: 117/255, green: 117/255, blue: 117/255, alpha: 1)

  private let titleLabel = UILabel()
  private let backButton = UIButton(type: .system)
  private let scroll = UIScrollView()
  private let content = UIStackView()
  private let saveButton = UIButton(type: .system)
  private let activeKeyField = UITextField()
  private let timePicker = UIDatePicker()
  private let notificationList = UIStackView()
  private let charityRows = UIStackView()
  private let reminderRow = UIStackView()
  private var radioGroups: [String: [(button: UIButton, select: () -> Void)]] = [:]

  override var preferredStatusBarStyle: UIStatusBarStyle { return .darkContent }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = pageBg
    buildFrame()
    loadCharities()
    loadNotificationTypes()
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    // Kept alive in the More tab: what's on screen must match what was saved, not an unsaved edit.
    readSavedState()
    render()
    backButton.isHidden = (navigationController?.viewControllers.first === self) || navigationController == nil
  }

  // MARK: - Saved state

  private func readSavedState() {
    let settings = Settings.current()
    trackingMode = ActivityTrackingViewModel.storedTrackingMode == .health ? .health : .device
    isMetric = settings.map { $0.measurementSystem == MeasurementSystem.metric.rawValue } ?? true
    donateToCharity = settings?.isDonatingCharity ?? false
    charityName = settings?.charityName ?? ""
    charityDisplayName = settings?.charityDisplayName ?? ""
    postToBlurt = serverPostToBlurt ?? (settings?.blurtChain == "Blurt")
    notificationsActive = serverNotificationsActive ?? settings?.notificationSelected ?? false
    if settings?.is100SPSelected == true { payout = .fullPower }
    else if settings?.isLiquidHBDSelected == true { payout = .liquid }
    else if settings?.isDeclinePayoutSelected == true { payout = .decline }
    else { payout = .half }
    reminderOn = settings?.isReminderSelected ?? UserDefaults.standard.bool(forKey: "isReminderSelected")
    if let saved = UserDefaults.standard.string(forKey: "ReminderDate") {
      let f = DateFormatter()
      f.dateFormat = "HH:mm"
      if let d = f.date(from: saved) { reminderTime = d }
    }
    let language = UserDefaults.standard.string(forKey: "SelectedLanguage") ?? "English"
    languageIndex = SettingsVC.languages.firstIndex(of: language) ?? 0
    activeKeyField.text = UserDefaults.standard.activeKey
  }

  // MARK: - Layout

  private func buildFrame() {
    let header = UIView()
    header.backgroundColor = .white
    titleLabel.font = .systemFont(ofSize: 22, weight: .bold)
    titleLabel.textColor = brandRed
    backButton.setTitle("‹", for: .normal)
    backButton.titleLabel?.font = .systemFont(ofSize: 30, weight: .bold)
    backButton.setTitleColor(brandRed, for: .normal)
    backButton.accessibilityLabel = Copy.text("a11y_back", "Back")
    backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)

    scroll.alwaysBounceVertical = true
    scroll.keyboardDismissMode = .interactive
    content.axis = .vertical
    content.spacing = 8
    content.isLayoutMarginsRelativeArrangement = true
    content.layoutMargins = UIEdgeInsets(top: 16, left: 16, bottom: 24, right: 16)

    activeKeyField.isSecureTextEntry = true
    activeKeyField.autocapitalizationType = .none
    activeKeyField.autocorrectionType = .no
    activeKeyField.borderStyle = .roundedRect
    activeKeyField.font = .systemFont(ofSize: 15)
    activeKeyField.heightAnchor.constraint(equalToConstant: 44).isActive = true
    activeKeyField.accessibilityIdentifier = "settingsActiveKey"
    timePicker.datePickerMode = .time
    timePicker.preferredDatePickerStyle = .compact
    timePicker.tintColor = brandRed
    notificationList.axis = .vertical
    notificationList.spacing = 2
    charityRows.axis = .vertical
    charityRows.spacing = 8

    saveButton.backgroundColor = brandRed
    saveButton.setTitleColor(.white, for: .normal)
    saveButton.titleLabel?.font = .systemFont(ofSize: 17, weight: .bold)
    saveButton.layer.cornerRadius = 24
    saveButton.accessibilityIdentifier = "settingsSave"
    saveButton.addTarget(self, action: #selector(saveTapped), for: .touchUpInside)
    let saveBar = UIView()
    saveBar.backgroundColor = pageBg

    for v in [header, scroll, saveBar] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
    for v in [titleLabel, backButton] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; header.addSubview(v) }
    content.translatesAutoresizingMaskIntoConstraints = false
    scroll.addSubview(content)
    saveButton.translatesAutoresizingMaskIntoConstraints = false
    saveBar.addSubview(saveButton)

    NSLayoutConstraint.activate([
      header.topAnchor.constraint(equalTo: view.topAnchor),
      header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      backButton.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 8),
      backButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
      backButton.widthAnchor.constraint(equalToConstant: 40),
      titleLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
      titleLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 48),
      titleLabel.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -12),
      scroll.topAnchor.constraint(equalTo: header.bottomAnchor),
      scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: saveBar.topAnchor),
      content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
      content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
      content.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
      content.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
      content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
      saveBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      saveBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      saveBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
      saveButton.topAnchor.constraint(equalTo: saveBar.topAnchor, constant: 8),
      saveButton.bottomAnchor.constraint(equalTo: saveBar.bottomAnchor, constant: -8),
      saveButton.leadingAnchor.constraint(equalTo: saveBar.leadingAnchor, constant: 16),
      saveButton.trailingAnchor.constraint(equalTo: saveBar.trailingAnchor, constant: -16),
      saveButton.heightAnchor.constraint(equalToConstant: 48)
    ])
  }

  /// Rebuilds every card from the state (also after a language change, so the labels follow).
  private func render() {
    titleLabel.text = text("settings_title", "Settings")
    saveButton.setTitle(text("save_settings_btn_lbl", "Save Settings"), for: .normal)
    content.arrangedSubviews.forEach { $0.removeFromSuperview() }
    radioGroups = [:]

    // 1. Activity data source
    content.addArrangedSubview(card(text("activity_source_lbl", "Activity Data Source"), [
      radio("source", "Apple Health", selected: trackingMode == .health) { [weak self] in self?.trackingMode = .health },
      radio("source", text("device_sensors_option_lbl", "Phone Sensors"), selected: trackingMode == .device) { [weak self] in self?.trackingMode = .device }
    ], id: "settingsSource"))

    // 2. Posting: target chains and payout
    let hive = checkbox(text("post_hive", "Hive"), checked: true) { _ in }
    hive.isUserInteractionEnabled = false   // reports always go to Hive
    content.addArrangedSubview(card(text("post_target_bchain", "Post To"), [
      hive,
      checkbox(text("post_blurt", "Blurt"), checked: postToBlurt) { [weak self] on in self?.postToBlurt = on },
      sectionLabel(text("steem_post_payout", "Post Payout")),
      radio("payout", text("pay_option_50_50", "50% HBD - 50% HP"), selected: payout == .half) { [weak self] in self?.payout = .half },
      radio("payout", text("pay_option_full_sp", "100% HP"), selected: payout == .fullPower) { [weak self] in self?.payout = .fullPower },
      radio("payout", text("pay_option_liquid", "Liquid HBD/HP"), selected: payout == .liquid) { [weak self] in self?.payout = .liquid },
      radio("payout", text("pay_option_decline", "Decline Payout"), selected: payout == .decline) { [weak self] in self?.payout = .decline }
    ], id: "settingsPosting"))

    // 3. Active key
    activeKeyField.placeholder = text("activeKey", "Active Key")
    content.addArrangedSubview(card(text("activeKey", "Active Key"), [activeKeyField], id: "settingsActiveKeyCard"))

    // 4. Notifications
    fillNotificationList()
    content.addArrangedSubview(card(text("notifications_status_lbl", "Notification Status"), [
      radio("notif", text("active", "Active"), selected: notificationsActive) { [weak self] in self?.setNotificationsActive(true) },
      radio("notif", text("inactive", "Disabled"), selected: !notificationsActive) { [weak self] in self?.setNotificationsActive(false) },
      notificationList
    ], id: "settingsNotifications"))

    // 5. Popups
    content.addArrangedSubview(card(text("daily_tips_popup", "Daily Tips Popup"), [
      checkbox(text("show_daily_tip_main", "Show Daily Tip On App Load"), checked: UserDefaults.standard.showTips) { on in
        UserDefaults.standard.showTips = on
      }
    ], id: "settingsTips"))

    // 6. Language
    let language = pickerButton(SettingsVC.languages[languageIndex]) { [weak self] in self?.pickLanguage() }
    content.addArrangedSubview(card(text("language", "Language"), [language], id: "settingsLanguage"))

    // 7. Measurement system
    content.addArrangedSubview(card(text("measure_system_lbl", "Measurement System"), [
      radio("units", text("metric_system_option_lbl", "Metric"), selected: isMetric) { [weak self] in self?.isMetric = true },
      radio("units", text("us_system_option_lbl", "US"), selected: !isMetric) { [weak self] in self?.isMetric = false }
    ], id: "settingsUnits"))

    // 8. Charity
    fillCharityRows()
    content.addArrangedSubview(card(text("donate_charity_lbl", "Donate to Charity"), [
      checkbox(text("donate_charity_checkbox", "Donate Rewards to Charity"), checked: donateToCharity) { [weak self] on in
        self?.donateToCharity = on
        self?.fillCharityRows()
      },
      charityRows
    ], id: "settingsCharity"))

    // 9. Daily post reminder
    timePicker.date = reminderTime
    reminderRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
    reminderRow.addArrangedSubview(timePicker)
    reminderRow.addArrangedSubview(UIView())
    reminderRow.isHidden = !reminderOn
    content.addArrangedSubview(card(text("daily_post_reminder_lbl", "Daily Post Reminder"), [
      checkbox(text("post_reminder_checkbox", "Remind me to Post"), checked: reminderOn) { [weak self] on in
        self?.reminderOn = on
        self?.reminderRow.isHidden = !on
      },
      reminderRow
    ], id: "settingsReminder"))

    // 10. Account
    let logout = UIButton(type: .system)
    logout.setTitle(text("logout", "Logout"), for: .normal)
    logout.setTitleColor(brandRed, for: .normal)
    logout.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
    logout.layer.cornerRadius = 12
    logout.layer.borderWidth = 1.5
    logout.layer.borderColor = brandRed.cgColor
    logout.heightAnchor.constraint(equalToConstant: 44).isActive = true
    logout.accessibilityIdentifier = "settingsLogout"
    logout.addTarget(self, action: #selector(logoutTapped), for: .touchUpInside)
    if User.current() != nil { content.addArrangedSubview(card(nil, [logout], id: "settingsAccount")) }

    // Footer
    let version = footnote(text("app_version_string", "Actifit App Version") + " " + (UIApplication.appVersion ?? ""))
    let notice = footnote(text("app_no_affiliation_notice", "Actifit has no affiliation with or sponsorship by IFIT and/or ICON Health & Fitness (ifit.com)."))
    content.setCustomSpacing(16, after: content.arrangedSubviews.last!)
    content.addArrangedSubview(version)
    content.addArrangedSubview(notice)
  }

  private func fillNotificationList() {
    notificationList.arrangedSubviews.forEach { $0.removeFromSuperview() }
    for n in notificationTypes {
      notificationList.addArrangedSubview(checkbox(n.name, checked: n.isSelected, size: 15) { on in n.changeSelection(selected: on) })
    }
    notificationList.isHidden = !notificationsActive || notificationTypes.isEmpty
  }

  private func fillCharityRows() {
    charityRows.arrangedSubviews.forEach { $0.removeFromSuperview() }
    charityRows.isHidden = !donateToCharity
    guard donateToCharity else { return }
    charityRows.addArrangedSubview(sectionLabel(text("charity_options_lbl", "Available Charities")))
    let chosen = charityDisplayName.isEmpty ? "—" : charityDisplayName
    charityRows.addArrangedSubview(pickerButton(chosen) { [weak self] in self?.pickCharity() })
    if !charityName.isEmpty {
      charityRows.addArrangedSubview(sectionLabel(text("charity_info_lbl", "Charity Info")))
      let link = UIButton(type: .system)
      link.setTitle("https://hive.blog/@" + charityName, for: .normal)
      link.setTitleColor(brandRed, for: .normal)
      link.titleLabel?.font = .systemFont(ofSize: 14)
      link.contentHorizontalAlignment = .leading
      link.addTarget(self, action: #selector(charityLinkTapped), for: .touchUpInside)
      charityRows.addArrangedSubview(link)
    }
  }

  private func setNotificationsActive(_ on: Bool) {
    if on && User.current()?.steemit_username == nil {
      showAlertWith(title: nil, message: "Please login first to enable this")
      readSavedState()
      return render()
    }
    notificationsActive = on
    notificationList.isHidden = !on || notificationTypes.isEmpty
  }

  // MARK: - Building blocks

  private func text(_ key: String, _ english: String) -> String { return Copy.text(key, english) }

  private func card(_ title: String?, _ rows: [UIView], id: String) -> UIView {
    let v = UIView()
    v.backgroundColor = .white
    v.layer.cornerRadius = 16
    v.layer.shadowColor = UIColor.black.cgColor
    v.layer.shadowOpacity = 0.06
    v.layer.shadowRadius = 3
    v.layer.shadowOffset = CGSize(width: 0, height: 1)
    v.accessibilityIdentifier = id
    var views = rows
    if let title = title {
      let t = UILabel()
      t.text = title
      t.font = .systemFont(ofSize: 16, weight: .bold)
      t.textColor = brandRed
      t.numberOfLines = 0
      t.accessibilityTraits = UIAccessibilityTraitHeader
      views.insert(t, at: 0)
    }
    let s = UIStackView(arrangedSubviews: views)
    s.axis = .vertical
    s.spacing = 6
    s.translatesAutoresizingMaskIntoConstraints = false
    v.addSubview(s)
    NSLayoutConstraint.activate([
      s.topAnchor.constraint(equalTo: v.topAnchor, constant: 16),
      s.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -16),
      s.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 16),
      s.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -16)
    ])
    return v
  }

  private func sectionLabel(_ s: String) -> UILabel {
    let l = UILabel()
    l.text = s
    l.font = .systemFont(ofSize: 14, weight: .semibold)
    l.textColor = textSecondary
    l.numberOfLines = 0
    return l
  }

  private func footnote(_ s: String) -> UILabel {
    let l = sectionLabel(s)
    l.font = .systemFont(ofSize: 12)
    l.textAlignment = .center
    return l
  }

  private func row(_ title: String, size: CGFloat) -> UIButton {
    let b = UIButton(type: .system)
    b.setTitle("  " + title, for: .normal)
    b.setTitleColor(onSurface, for: .normal)
    b.setTitleColor(textSecondary, for: .disabled)
    b.titleLabel?.font = .systemFont(ofSize: size)
    b.titleLabel?.numberOfLines = 0
    b.contentHorizontalAlignment = .leading
    b.tintColor = brandRed
    b.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
    return b
  }

  /// One option of a group: picking it clears the others in the same group.
  private func radio(_ group: String, _ title: String, selected: Bool, onSelect: @escaping () -> Void) -> UIButton {
    let b = row(title, size: 16)
    let paint: (UIButton, Bool) -> Void = { button, on in
      button.setImage(UIImage(systemName: on ? "largecircle.fill.circle" : "circle"), for: .normal)
      button.accessibilityTraits = on ? UIAccessibilityTraitButton | UIAccessibilityTraitSelected : UIAccessibilityTraitButton
    }
    paint(b, selected)
    radioGroups[group, default: []].append((b, onSelect))
    b.addAction(UIAction { [weak self, weak b] _ in
      guard let self = self, let b = b else { return }
      for option in self.radioGroups[group] ?? [] { paint(option.button, option.button === b) }
      onSelect()
    }, for: .touchUpInside)
    return b
  }

  private func checkbox(_ title: String, checked: Bool, size: CGFloat = 16, onChange: @escaping (Bool) -> Void) -> UIButton {
    let b = row(title, size: size)
    // Kept out of isSelected: a system button draws a tinted block behind a selected title.
    var on = checked
    let paint: (UIButton) -> Void = { button in
      button.setImage(UIImage(systemName: on ? "checkmark.square.fill" : "square"), for: .normal)
      button.accessibilityTraits = on ? UIAccessibilityTraitButton | UIAccessibilityTraitSelected : UIAccessibilityTraitButton
    }
    paint(b)
    b.addAction(UIAction { [weak b] _ in
      guard let b = b else { return }
      on.toggle()
      paint(b)
      onChange(on)
    }, for: .touchUpInside)
    return b
  }

  private func pickerButton(_ title: String, action: @escaping () -> Void) -> UIButton {
    let b = UIButton(type: .system)
    b.setTitle(title + "  ▾", for: .normal)
    b.setTitleColor(onSurface, for: .normal)
    b.titleLabel?.font = .systemFont(ofSize: 16)
    b.contentHorizontalAlignment = .leading
    b.contentEdgeInsets = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
    b.layer.cornerRadius = 10
    b.layer.borderWidth = 1
    b.layer.borderColor = UIColor(white: 0.8, alpha: 1).cgColor
    b.heightAnchor.constraint(equalToConstant: 44).isActive = true
    b.addAction(UIAction { _ in action() }, for: .touchUpInside)
    return b
  }

  // MARK: - Pickers

  private func pickLanguage() {
    let sheet = UIAlertController(title: text("language", "Language"), message: nil, preferredStyle: .actionSheet)
    for (i, name) in SettingsVC.languages.enumerated() {
      sheet.addAction(UIAlertAction(title: name, style: .default) { [weak self] _ in
        self?.languageIndex = i
        self?.render()
      })
    }
    sheet.addAction(UIAlertAction(title: Copy.text("dialog_button_cancel", "Cancel"), style: .cancel))
    sheet.popoverPresentationController?.sourceView = view
    present(sheet, animated: true)
  }

  private func pickCharity() {
    guard !charities.isEmpty else { return showAlertWith(title: nil, message: "No Charity available") }
    let sheet = UIAlertController(title: text("charity_options_lbl", "Available Charities"), message: nil, preferredStyle: .actionSheet)
    for c in charities {
      sheet.addAction(UIAlertAction(title: c.display_name, style: .default) { [weak self] _ in
        self?.charityDisplayName = c.display_name
        self?.charityName = c.charity_name
        self?.fillCharityRows()
      })
    }
    sheet.addAction(UIAlertAction(title: Copy.text("dialog_button_cancel", "Cancel"), style: .cancel))
    sheet.popoverPresentationController?.sourceView = view
    present(sheet, animated: true)
  }

  @objc private func charityLinkTapped() {
    guard let url = URL(string: "https://hive.blog/@" + charityName) else { return }
    UIApplication.shared.open(url)
  }

  @objc private func backTapped() {
    navigationController?.popViewController(animated: true)
  }

  // MARK: - Logout

  @objc private func logoutTapped() {
    showAlertWith(title: text("dialog_title_confirm", "Please confirm"),
                  message: text("logout_confirmation", "Are you sure you want to logout?"),
                  okActionTitle: text("yes_button", "Yes"), cancelActionTitle: text("no_button", "No"),
                  okClickedCompletion: { [weak self] _ in self?.logout() }, cancelClickedCompletion: nil)
  }

  private func logout() {
    User.deleteCurrentUser()
    UserDefaults.standard.setXcstkn = nil
    UserDefaults.standard.username = ""
    UserDefaults.standard.authToken = ""
    UserDefaults.standard.privatePostingKey = ""
    if let appDelegate = UIApplication.shared.delegate as? AFAppDelegate {
      let loginVC = UIStoryboard(name: "Login", bundle: nil).instantiateViewController(withIdentifier: "LoginViewController") as! LoginViewController
      appDelegate.window?.rootViewController = loginVC
      appDelegate.window?.makeKeyAndVisible()
    }
  }

  // MARK: - Save

  @objc private func saveTapped() {
    view.endEditing(true)
    saveLocally()
    guard let username = User.current()?.steemit_username, !username.isEmpty else {
      return showToast(message: SettingsText.saved)
    }
    var json: [String: Any] = ["post_target_bchain": postToBlurt ? "HIVE|Blurt" : "HIVE",
                               "notifications_active": notificationsActive]
    for n in notificationTypes where n.isSelected { json[n.category] = true }
    let sentActive = notificationsActive, sentBlurt = postToBlurt
    saveButton.isEnabled = false
    APIMaster.updateUserSettings(username: username, settings: json, completion: { [weak self] info, _ in
      var ok = false
      if let s = info as? String, let json = (try? JSONSerialization.jsonObject(with: s.utf8Data())) as? [String: Any] {
        ok = json["success"] != nil
      }
      DispatchQueue.main.async {
        guard let self = self else { return }
        self.saveButton.isEnabled = true
        if ok {
          self.serverNotificationsActive = sentActive
          self.serverPostToBlurt = sentBlurt
        }
        self.showToast(message: ok ? SettingsText.saved : SettingsText.saveFailed)
      }
    }, failure: { [weak self] _ in
      DispatchQueue.main.async {
        self?.saveButton.isEnabled = true
        self?.showToast(message: SettingsText.saveFailed)
      }
    })
  }

  /// Everything kept on the phone. The server copy (chains, notifications) is sent by saveTapped.
  private func saveLocally() {
    // The dashboard switches source (and syncs Apple Health) when it next appears.
    ActivityTrackingViewModel.storedTrackingMode = trackingMode
    let languageChanged = UserDefaults.standard.string(forKey: "SelectedLanguage") != SettingsVC.languages[languageIndex]
    UserDefaults.standard.set(SettingsVC.languages[languageIndex], forKey: "SelectedLanguage")
    if languageChanged { applyLanguage(languageIndex) }
    UserDefaults.standard.activeKey = activeKeyField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    UserDefaults.standard.set(reminderOn, forKey: "isReminderSelected")
    UserDefaults.standard.setValue(notificationsActive, forKey: "notifications")
    if notificationsActive { UIApplication.shared.registerForRemoteNotifications() }
    else { UIApplication.shared.unregisterForRemoteNotifications() }

    let blurt = postToBlurt ? "Blurt" : ""
    if let settings = Settings.current() {
      settings.update(measurementSystem: isMetric ? .metric : .us, isDonatingCharity: donateToCharity,
                      charityName: charityName, charityDisplayName: charityDisplayName,
                      isDeviceSensorSystemSelected: true, isSbdSPPaySystemSelected: payout == .half,
                      isReminderSelected: reminderOn, fitBitMeasurement: false, appVersion: UIApplication.appVersion ?? "",
                      notificationSelected: notificationsActive, hiveChainSelected: "HIVE", steemChainSelected: "",
                      blurtChainSelected: blurt, isLiquidHBDSelected: payout == .liquid,
                      isDeclinePayoutSelected: payout == .decline, is100PSelected: payout == .fullPower)
    } else {
      Settings.saveWith(info: [SettingsKeys.measurementSystem: (isMetric ? MeasurementSystem.metric : MeasurementSystem.us).rawValue,
                               SettingsKeys.isDonatingCharity: donateToCharity, SettingsKeys.charityName: charityName,
                               SettingsKeys.charityDisplayName: charityDisplayName, SettingsKeys.datasource: true,
                               SettingsKeys.postpayout: payout == .half, SettingsKeys.reminder: reminderOn,
                               SettingsKeys.fitBitMeasurement: false, SettingsKeys.AppVersion: UIApplication.appVersion ?? "",
                               SettingsKeys.notifications: notificationsActive, SettingsKeys.hiveChain: "HIVE",
                               SettingsKeys.steemChain: "", SettingsKeys.blurtChain: blurt,
                               SettingsKeys.isLiquidHBD: payout == .liquid, SettingsKeys.isDeclinePayment: payout == .decline,
                               SettingsKeys.is100SP: payout == .fullPower])
    }

    reminderTime = timePicker.date
    UIApplication.shared.cancelAllLocalNotifications()
    if reminderOn { scheduleReminder(at: reminderTime) }
  }

  private func applyLanguage(_ index: Int) {
    let code = SettingsVC.localeCodes[index]
    Localizr.update(locale: code)
    L102Language.setAppleLAnguageTo(lang: code == "ar" ? "ar" : "en")
    UIView.appearance().semanticContentAttribute = code == "ar" ? .forceRightToLeft : .forceLeftToRight
    render()
  }

  private func scheduleReminder(at date: Date) {
    UserDefaults.standard.set(date.toString(dateFormat: "HH:mm"), forKey: "ReminderDate")
    let notification = UILocalNotification()
    notification.fireDate = date
    notification.repeatInterval = NSCalendar.Unit.day
    notification.timeZone = NSCalendar.current.timeZone
    notification.alertTitle = "Actifit Reminder"
    notification.alertBody = "You haven't posted today's activity report!"
    notification.hasAction = true
    notification.alertAction = "View"
    UIApplication.shared.scheduleLocalNotification(notification)
  }

  // MARK: - Server data

  private func loadCharities() {
    APIMaster.getCharities(completion: { [weak self] info, _ in
      guard let s = info as? String,
            let list = (try? JSONSerialization.jsonObject(with: s.utf8Data())) as? [[String: Any]] else { return }
      DispatchQueue.main.async { self?.charities = list.map { Charity(info: $0) } }
    }, failure: nil)
  }

  /// The notification types, then which of them this user has on (server settings).
  private func loadNotificationTypes() {
    APIMaster.getNotifications(completion: { [weak self] info, _ in
      guard let s = info as? String,
            let list = (try? JSONSerialization.jsonObject(with: s.utf8Data())) as? [[String: Any]] else { return }
      let types = list.map { NotificationServer(info: $0) }
      DispatchQueue.main.async {
        self?.notificationTypes = types
        self?.fillNotificationList()
        self?.loadServerSettings()
      }
    }, failure: nil)
  }

  private func loadServerSettings() {
    guard let username = User.current()?.steemit_username, !username.isEmpty else { return }
    APIMaster.getUserSettings(params: username, completion: { [weak self] info, _ in
      guard let s = info as? String,
            let json = (try? JSONSerialization.jsonObject(with: s.utf8Data())) as? [String: Any],
            let settings = json["settings"] as? [String: Any] else { return }
      DispatchQueue.main.async {
        guard let self = self else { return }
        for n in self.notificationTypes {
          if let on = settings[n.category] as? Bool { n.changeSelection(selected: on) }
        }
        if let active = settings["notifications_active"] as? Bool { self.serverNotificationsActive = active }
        if let target = settings["post_target_bchain"] as? String { self.serverPostToBlurt = target.contains("Blurt") }
        self.readSavedState()
        self.render()
      }
    }, failure: nil)
  }
}

/// Save results, as a toast.
enum SettingsText {
  static var saved: String { return Copy.text("settings_saved", "Settings saved") }
  static var saveFailed: String { return Copy.text("error_saving_settings", "There was an error saving settings!") }
}

extension Date {
  func toString(dateFormat format: String) -> String {
    let dateFormatter = DateFormatter()
    dateFormatter.dateFormat = format
    return dateFormatter.string(from: self)
  }
}
