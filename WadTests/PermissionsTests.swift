// PermissionsTests.swift
// Prüft, woran Wad ein hängendes Bedienungshilfen-Recht erkennt: war schon einmal erteilt, wirkt jetzt nicht.

import XCTest

final class PermissionsTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: "PermissionsTests")
        defaults.removePersistentDomain(forName: "PermissionsTests")
    }

    func testFreshInstallIsNotStale() {
        XCTAssertFalse(Permissions.isAccessibilityStale(isTrusted: false, defaults: defaults),
                       "Beim ersten Start fehlt das Recht einfach, es hängt nicht")
    }

    func testTrustedIsNeverStale() {
        XCTAssertFalse(Permissions.isAccessibilityStale(isTrusted: true, defaults: defaults))
        XCTAssertFalse(Permissions.isAccessibilityStale(isTrusted: true, defaults: defaults))
    }

    func testLostAfterBeingTrustedIsStale() {
        _ = Permissions.isAccessibilityStale(isTrusted: true, defaults: defaults)
        XCTAssertTrue(Permissions.isAccessibilityStale(isTrusted: false, defaults: defaults))
    }

    func testTrustedAgainIsFine() {
        _ = Permissions.isAccessibilityStale(isTrusted: true, defaults: defaults)
        _ = Permissions.isAccessibilityStale(isTrusted: false, defaults: defaults)
        XCTAssertFalse(Permissions.isAccessibilityStale(isTrusted: true, defaults: defaults))
    }
}
