//
//  UserDefaults+Extension.swift
//  Actifit
//
//  Created by Ali Jaber on 05/07/2023.
//

import Foundation
import Security
//
//  UserDefaultHelper.swift
//  My Secrete Box
//
//  Created by Ali Jaber on 03/05/2023.
//

import Foundation

enum UserDefaultKeys: String {
  case tipsIds
  case showTips
  case lastGiftPrizeDate
  case lastPrizeAmount
  case lastPrizeType
  case lastChatDisplayDate
  case lastNotificationCount
  case freeReward
  case fiveKReward
  case sevenKReward
  case tenKReward
  case activeKey
  case fundsPassword
  case postcontent
  case xcstkn
  case username = "currentUserName"
  case ppkey = "currentUserPrivateKey"
  case authToken
  case mainSensorIsMobile
  case lastDateStepSynchronization
  case lastSynchronizedSteps
}

enum MainSensorType: String {
  case fitbit
  case Mobile
}

extension UserDefaults {

  var lastSynchronizedSteps : Int {
    get {
      return integer(forKey: UserDefaultKeys.lastSynchronizedSteps.rawValue)
    } set {
      set(newValue, forKey: UserDefaultKeys.lastSynchronizedSteps.rawValue)
    }
  }

  var isThirdPartySensor: Bool? {
    get {
      return bool(forKey: UserDefaultKeys.mainSensorIsMobile.rawValue)
    } set {
      set(newValue, forKey: UserDefaultKeys.mainSensorIsMobile.rawValue)
    }
  }

  var lastDateStepSynchronization : String? {
    get {
      return string(forKey: UserDefaultKeys.lastDateStepSynchronization.rawValue) ?? ""
    } set {
      set(newValue, forKey: UserDefaultKeys.lastDateStepSynchronization.rawValue)
    }
  }

  var username : String {
    get {
      return string(forKey: UserDefaultKeys.username.rawValue) ?? ""
    } set {
      set(newValue, forKey: UserDefaultKeys.username.rawValue)
    }
  }

  /// The Hive posting key, kept in one Keychain item. It stays readable after the first unlock, as
  /// the plist copy was, so token refresh still works in the background. It is not limited to this
  /// device: an encrypted or iCloud backup restores it to a new phone, together with the logged-in
  /// Realm user (which no longer holds the key). Older builds kept it in plain text here and in
  /// Realm; `securePostingKeyAtLaunch` moves it over.
  var privatePostingKey : String {
    get { UserDefaults.postingKeyLock.lock(); defer { UserDefaults.postingKeyLock.unlock() }
          return postingKeySecret.read() }
    set { UserDefaults.postingKeyLock.lock(); defer { UserDefaults.postingKeyLock.unlock() }
          postingKeySecret.write(newValue) }
  }
  static let postingKeyService = "io.actifit.postingKey"
  /// A read can move a plist copy into the Keychain; without this a login's write on another
  /// thread could be overwritten by that older value.
  private static let postingKeyLock = NSRecursiveLock()

  private var postingKeySecret: StoredSecret {
    let key = UserDefaultKeys.ppkey.rawValue
    return StoredSecret(
      keychainGet: { KeychainSecret.string(UserDefaults.postingKeyService) },
      keychainSet: { KeychainSecret.set($0, UserDefaults.postingKeyService,
                                        accessible: kSecAttrAccessibleAfterFirstUnlock) },
      plistGet: { self.string(forKey: key) },
      plistSet: {
        if let value = $0 { self.set(value, forKey: key) } else { self.removeObject(forKey: key) }
      })
  }

  /// Keychain items outlive a deleted app; the plist and Realm don't. On the first launch of an
  /// install, drop a key left by an earlier install, but only when Realm opens and holds no user:
  /// a logged-in user's key is never dropped, even if the plist (and so the marker) reads empty.
  /// Then move the plist copy, or a copy only the Realm user still holds, into the Keychain, and
  /// blank the Realm copies once the Keychain has the key.
  func securePostingKeyAtLaunch() {
    UserDefaults.postingKeyLock.lock(); defer { UserDefaults.postingKeyLock.unlock() }
    let marker = "postingKeyInstallMarker"
    if !bool(forKey: marker), let hasUser = User.anyStored() {
      if !hasUser { KeychainSecret.set("", UserDefaults.postingKeyService) }
      set(true, forKey: marker)
    }
    let legacy = User.legacyPostingKey()
    if postingKeySecret.adopt(legacy: legacy), !legacy.isEmpty {
      User.eraseLegacyPostingKeys()
    }
  }

  var authToken : String {
    get {
      return string(forKey: UserDefaultKeys.authToken.rawValue) ?? ""
    } set {
      set(newValue, forKey: UserDefaultKeys.authToken.rawValue)
    }
  }


  var getTipIds: [String] {
    get {
      return array(forKey: UserDefaultKeys.tipsIds.rawValue) as? [String] ?? []
    }
    set {
      set(newValue, forKey: UserDefaultKeys.tipsIds.rawValue)
    }
  }

  var showTips: Bool {
    get {
      return bool(forKey: UserDefaultKeys.showTips.rawValue)
    } set {
      set(newValue, forKey: UserDefaultKeys.showTips.rawValue)
    }
  }

  var getLatestAdDate : String {
    get {
      return string(forKey: UserDefaultKeys.lastGiftPrizeDate.rawValue) ?? ""
    } set {
      set(newValue, forKey: UserDefaultKeys.lastGiftPrizeDate.rawValue)
    }
  }



  var getLatestPrizeAmount : String {
    get {
      return string(forKey: UserDefaultKeys.lastPrizeAmount.rawValue) ?? ""
    } set {
      set(newValue, forKey: UserDefaultKeys.lastPrizeAmount.rawValue)
    }
  }

  var latestPrizeType : String {
    get {
      return string(forKey: UserDefaultKeys.lastPrizeType.rawValue) ?? ""
    } set {
      set(newValue, forKey: UserDefaultKeys.lastPrizeType.rawValue)
    }
  }

  var lastChatDateDisplay : String {
    get {
      return string(forKey: UserDefaultKeys.lastChatDisplayDate.rawValue) ?? ""
    } set {
      set(newValue, forKey: UserDefaultKeys.lastChatDisplayDate.rawValue)
    }
  }

  var lastNotificationCount : Int {
    get {
      return integer(forKey: UserDefaultKeys.lastNotificationCount.rawValue)
    } set {
      set(newValue, forKey: UserDefaultKeys.lastNotificationCount.rawValue)
    }
  }
  var freeReward : String {
    get {
      return string(forKey: UserDefaultKeys.freeReward.rawValue) ?? ""
    } set {
      set(newValue, forKey: UserDefaultKeys.freeReward.rawValue)
    }
  }

  var fiveKReward : String {
    get {
      return string(forKey: UserDefaultKeys.fiveKReward.rawValue) ?? ""
    } set {
      set(newValue, forKey: UserDefaultKeys.fiveKReward.rawValue)
    }
  }

  var sevenKReward : String {
    get {

      return string(forKey: UserDefaultKeys.sevenKReward.rawValue) ?? ""
    } set {
      set(newValue, forKey: UserDefaultKeys.sevenKReward.rawValue)
    }
  }


  var tenKReward : String {
    get {

      return string(forKey: UserDefaultKeys.tenKReward.rawValue) ?? ""
    } set {

      set(newValue, forKey: UserDefaultKeys.tenKReward.rawValue)
    }
  }

  /// The Hive active key, kept in the Keychain (it moves real funds). A plist value ("" = cleared) is newer than
  /// the Keychain one: an older build wrote it, or the Keychain refused the last save. It moves
  /// to the Keychain on the next read (the app reads it at launch).
  var activeKey : String {
    get {
      if let plain = string(forKey: UserDefaultKeys.activeKey.rawValue) {
        if KeychainSecret.set(plain, UserDefaults.activeKeyService) { removeObject(forKey: UserDefaultKeys.activeKey.rawValue) }
        return plain
      }
      return KeychainSecret.string(UserDefaults.activeKeyService) ?? ""
    } set {
      if KeychainSecret.set(newValue, UserDefaults.activeKeyService) {
        removeObject(forKey: UserDefaultKeys.activeKey.rawValue)
      } else {
        set(newValue, forKey: UserDefaultKeys.activeKey.rawValue)
      }
    }
  }
  static let activeKeyService = "io.actifit.activeKey"

  /// Keychain items outlive a deleted app; the plist doesn't. On the first launch of an install,
  /// drop a key left by an earlier install, then move any plist copy into the Keychain.
  func secureActiveKeyAtLaunch() {
    let marker = "activeKeyInstallMarker"
    if !bool(forKey: marker) {
      KeychainSecret.set("", UserDefaults.activeKeyService)
      set(true, forKey: marker)
    }
    _ = activeKey
  }

  var fundPassword : String {
    get {

      return string(forKey: UserDefaultKeys.fundsPassword.rawValue) ?? ""
    } set {

      set(newValue, forKey: UserDefaultKeys.fundsPassword.rawValue)
    }
  }

  var postContent : String? {
    get {

      return string(forKey: UserDefaultKeys.postcontent.rawValue)
    } set {

      set(newValue, forKey: UserDefaultKeys.postcontent.rawValue)
    }
  }

  var setXcstkn : String? {
    get {

      return string(forKey: UserDefaultKeys.xcstkn.rawValue)
    } set {

      set(newValue, forKey: UserDefaultKeys.xcstkn.rawValue)
    }
  }

}

