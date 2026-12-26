import XCTest

/// The posting key moves from plain text (plist, Realm) into one Keychain item without logging
/// anyone out, and without losing the key when the Keychain refuses a write.
final class StoredSecretTests: XCTestCase {

    /// In-memory stand-ins for the Keychain item and the plist value.
    final class Stores {
        var keychain: String?
        var plist: String?
        var keychainWorks = true
        var keychainWrites = 0

        init(keychain: String? = nil, plist: String? = nil) {
            self.keychain = keychain
            self.plist = plist
        }

        var secret: StoredSecret {
            StoredSecret(
                keychainGet: { self.keychainWorks ? self.keychain : nil },
                keychainSet: { value in
                    guard self.keychainWorks else { return false }
                    self.keychainWrites += 1
                    self.keychain = value.isEmpty ? nil : value
                    return true
                },
                plistGet: { self.plist },
                plistSet: { self.plist = $0 })
        }
    }

    func testAnOlderBuildsPlistKeyMovesToTheKeychainOnRead() {
        let s = Stores(plist: "5Kold")
        XCTAssertEqual(s.secret.read(), "5Kold")
        XCTAssertEqual(s.keychain, "5Kold")
        XCTAssertNil(s.plist, "the plain-text copy is removed once the Keychain has it")
        XCTAssertEqual(s.secret.read(), "5Kold", "later reads come from the Keychain")
    }

    func testAPlistValueIsNewerThanTheKeychain() {
        // An older build logged in as someone else after this build had stored a key.
        let s = Stores(keychain: "5Kfirst", plist: "5Ksecond")
        XCTAssertEqual(s.secret.read(), "5Ksecond")
        XCTAssertEqual(s.keychain, "5Ksecond")
        // An older build logged out: "" in the plist clears the Keychain item.
        s.plist = ""
        XCTAssertEqual(s.secret.read(), "")
        XCTAssertNil(s.keychain)
        XCTAssertNil(s.plist)
    }

    func testALockedKeychainKeepsThePlistCopy() {
        let s = Stores(plist: "5Kold")
        s.keychainWorks = false
        XCTAssertEqual(s.secret.read(), "5Kold", "the key is still usable")
        XCTAssertEqual(s.plist, "5Kold", "and not thrown away")
        s.keychainWorks = true
        XCTAssertEqual(s.secret.read(), "5Kold")
        XCTAssertNil(s.plist)
        XCTAssertEqual(s.keychain, "5Kold")
    }

    func testWriteGoesToTheKeychainAndFallsBackToThePlist() {
        let s = Stores()
        s.secret.write("5Knew")
        XCTAssertEqual(s.keychain, "5Knew")
        XCTAssertNil(s.plist)
        s.keychainWorks = false
        s.secret.write("5Knewer")
        XCTAssertEqual(s.plist, "5Knewer", "a refused save is kept, so the next read returns it")
        XCTAssertEqual(s.secret.read(), "5Knewer")
        s.keychainWorks = true
        s.secret.write("")
        XCTAssertNil(s.keychain)
        XCTAssertNil(s.plist)
        XCTAssertEqual(s.secret.read(), "")
    }

    func testARealmOnlyKeyIsAdoptedAndThenErasable() {
        let s = Stores()
        XCTAssertTrue(s.secret.adopt(legacy: "5Krealm"))
        XCTAssertEqual(s.keychain, "5Krealm")
        XCTAssertNil(s.plist)
    }

    func testTheUsualUpgradeKeepsThePlistKeyAndErasesRealm() {
        // Older builds wrote the same key to both; the plist one wins.
        let s = Stores(plist: "5Kboth")
        XCTAssertTrue(s.secret.adopt(legacy: "5Kboth"))
        XCTAssertEqual(s.keychain, "5Kboth")
        XCTAssertNil(s.plist)
    }

    func testAKeychainKeyIsNotReplacedByAStaleRealmCopy() {
        let s = Stores(keychain: "5Kcurrent")
        XCTAssertTrue(s.secret.adopt(legacy: "5Kstale"))
        XCTAssertEqual(s.keychain, "5Kcurrent")
    }

    func testRealmIsKeptWhenTheKeychainRefuses() {
        let s = Stores()
        s.keychainWorks = false
        XCTAssertFalse(s.secret.adopt(legacy: "5Krealm"), "the Realm copy is the only one left")
        XCTAssertEqual(s.plist, "5Krealm", "the refused save is parked in the plist")
        s.keychainWorks = true
        XCTAssertTrue(s.secret.adopt(legacy: "5Krealm"), "the next launch finishes the move")
        XCTAssertEqual(s.keychain, "5Krealm")
        XCTAssertNil(s.plist)
    }

    func testNothingStoredStaysEmpty() {
        let s = Stores()
        XCTAssertTrue(s.secret.adopt(legacy: ""))
        XCTAssertNil(s.keychain)
        XCTAssertNil(s.plist)
        XCTAssertEqual(s.keychainWrites, 0)
    }

    func testALoggedOutUpgradeDoesNotRestoreTheKey() {
        // Logged out in an older build: plist "" and no Realm user.
        let s = Stores(keychain: "5Kleft", plist: "")
        XCTAssertTrue(s.secret.adopt(legacy: ""))
        XCTAssertNil(s.keychain)
        XCTAssertNil(s.plist)
    }
}
