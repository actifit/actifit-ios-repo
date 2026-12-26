//
//  User.swift
//  Actifit
//
//  Created by Hitender kumar on 13/08/18.
//  Copyright © 2018 actifit.io. All rights reserved.
//

import UIKit
import RealmSwift
import Realm

class User : Object {
    
    @objc dynamic var steemit_username: String = "vevita"
    /// Older builds kept the posting key here in plain text. It now lives in the Keychain
    /// (`UserDefaults.privatePostingKey`); this stays "" and is kept only so the schema doesn't change.
    @objc dynamic var private_posting_key: String = ""
    @objc dynamic var last_post_date: Date = Date()

    class var sharedInstance : User {
        return User()
    }
    
    class func saveWith(info : [String : Any]) {
        DispatchQueue.global().async {
            // Get new realm and table since we are in a new thread
            autoreleasepool {
                if let realm = AppDelegate.defaultRealm() {
                    realm.beginWrite()
                    realm.create(User.self, value: info)
                  do {
                    try realm.commitWrite()
                  } catch let error {
                    print(error.localizedDescription)
                  }
                }
            }
        }
    }
    
    //get current user(with credentials)
    class func current() -> User? {
        guard let realm = AppDelegate.defaultRealm() else { return nil }
        if let user = realm.objects(User.self).first {
            return User(value: user) // Return a detached copy
        }

        return nil
    }

    /// The logged-in user's posting key ("" when logged out). It comes from the Keychain; the Realm
    /// copy is only a fallback while an older copy could not be moved there yet.
    class var postingKey: String {
        guard let user = current() else { return "" }
        let key = UserDefaults.standard.privatePostingKey
        return key.isEmpty ? user.private_posting_key : key
    }

    /// Whether Realm holds any user; nil when Realm could not be opened.
    class func anyStored() -> Bool? {
        guard let realm = AppDelegate.defaultRealm() else { return nil }
        return !realm.objects(User.self).isEmpty
    }

    /// The first posting key an older build left in a Realm user ("" when there is none).
    class func legacyPostingKey() -> String {
        guard let realm = AppDelegate.defaultRealm() else { return "" }
        return realm.objects(User.self).first(where: { !$0.private_posting_key.isEmpty })?.private_posting_key ?? ""
    }

    /// Blanks every Realm copy of the posting key once the Keychain holds it, and asks for the
    /// Realm file to be compacted on the next launch so the old bytes leave the file too.
    class func eraseLegacyPostingKeys() {
        guard let realm = AppDelegate.defaultRealm() else { return }
        let users = realm.objects(User.self)
        guard users.contains(where: { !$0.private_posting_key.isEmpty }) else { return }
        do {
            try realm.write { users.setValue("", forKey: "private_posting_key") }
            UserDefaults.standard.set(true, forKey: User.compactRealmKey)
        } catch {
            print(error.localizedDescription)
        }
    }
    static let compactRealmKey = "compactRealmAfterKeyMove"

    //delete current user credentials
    class func deleteCurrentUser() {
        // Logging out: the next account must not find this one's keys filled in.
        UserDefaults.standard.activeKey = ""
        UserDefaults.standard.privatePostingKey = ""
        var config = Realm.Configuration.defaultConfiguration
        config.schemaVersion = CurrentRealmSchemaVersion //increase schemaversion if properties changed
        config.migrationBlock = { (migration, oldSchemaVersion) in
            // nothing to do
        }
        do {
            let realm =  try Realm.init(configuration: config)
            let objs = realm.objects(User.self)
            // A user an older build saved still holds the key; deleting it leaves the bytes in the
            // file's free space until the next launch compacts it.
            let heldKey = objs.contains(where: { !$0.private_posting_key.isEmpty })
            realm.beginWrite()
            realm.delete(objs)
            try! realm.commitWrite()
            if heldKey { UserDefaults.standard.set(true, forKey: User.compactRealmKey) }
        } catch {
            print(error.localizedDescription)
        }
    }
    
    //update the credentials
    func updateUser(steemit_username :String, private_posting_key : String, last_post_date : Date) {
        autoreleasepool {
            if let realm = AppDelegate.defaultRealm() {
                realm.beginWrite()
                self.steemit_username = steemit_username
                self.private_posting_key = private_posting_key
                self.last_post_date = last_post_date
                try! realm.commitWrite()
            }
        }
    }
    
}

