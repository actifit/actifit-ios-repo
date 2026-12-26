//
//  StoredSecret.swift
//  Actifit
//
//  A secret kept in one Keychain item. Older builds kept it in plain text (the plist, and for the
//  posting key also the Realm user); this moves it over without logging anyone out.
//

import Foundation

struct StoredSecret {
    /// Reads the Keychain item (nil when there is none or the Keychain is locked).
    let keychainGet: () -> String?
    /// Writes the Keychain item ("" deletes it). False when the Keychain refused.
    let keychainSet: (String) -> Bool
    /// Reads the old plist copy (nil when there is none).
    let plistGet: () -> String?
    /// Writes the old plist copy (nil removes it).
    let plistSet: (String?) -> Void

    /// A plist value ("" = cleared) is newer than the Keychain one: an older build wrote it, or the
    /// Keychain refused the last save. It moves to the Keychain here; if the Keychain refuses, it
    /// stays in the plist so the key is not lost.
    func read() -> String {
        if let plain = plistGet() {
            if keychainSet(plain) { plistSet(nil) }
            return plain
        }
        return keychainGet() ?? ""
    }

    func write(_ value: String) {
        if keychainSet(value) {
            plistSet(nil)
        } else {
            plistSet(value)
        }
    }

    /// Takes a copy that only an older store still holds (the Realm user, for the posting key) when
    /// neither the plist nor the Keychain has one. True when that older copy can now be erased:
    /// the plist is gone and the Keychain holds the key, or the older copy was empty anyway.
    @discardableResult
    func adopt(legacy: String) -> Bool {
        if plistGet() == nil, (keychainGet() ?? "").isEmpty, !legacy.isEmpty {
            write(legacy)
        }
        _ = read()
        guard plistGet() == nil else { return false }
        return legacy.isEmpty || !(keychainGet() ?? "").isEmpty
    }
}
