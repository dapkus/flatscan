import XCTest
@testable import FlattenKit

final class SharingNoteTests: XCTestCase {
    func say(_ builtIn: Bool, _ own: Bool, _ ownOn: Bool, _ allowed: Bool) -> String? {
        SharingNote.line(hasBuiltIn: builtIn, hasOwnSettings: own,
                         ownEnabled: ownOn, sharingAllowed: allowed)
    }

    func testSaysItWhenBuiltInKeyAndSharingOff() {
        XCTAssertEqual(say(true, false, false, false), "Not shared: sharing is off (Settings)")
    }

    func testSilentWhenSharingAllowed() {
        XCTAssertNil(say(true, false, false, true))
    }

    func testSilentWithoutBuiltInKey() {
        XCTAssertNil(say(false, false, false, false))
        XCTAssertNil(say(false, false, false, true))
    }

    func testSilentWhenPersonHasOwnSettings() {
        for ownOn in [true, false] {
            for allowed in [true, false] {
                XCTAssertNil(say(true, true, ownOn, allowed))
            }
        }
    }
}

final class SharingSignTests: XCTestCase {
    func testNothingWhenOffOrFailedOrNothingSent() {
        XCTAssertNil(SharingSign.state(sharingOn: false, failed: false, sending: true, sentThisSession: 3))
        XCTAssertNil(SharingSign.state(sharingOn: true, failed: true, sending: true, sentThisSession: 3))
        XCTAssertNil(SharingSign.state(sharingOn: true, failed: false, sending: false, sentThisSession: 0))
    }

    func testSendingThenShared() {
        XCTAssertEqual(SharingSign.state(sharingOn: true, failed: false, sending: true, sentThisSession: 0), .sending)
        XCTAssertEqual(SharingSign.state(sharingOn: true, failed: false, sending: false, sentThisSession: 2), .shared)
        XCTAssertEqual(SharingSign.shared.spoken, "Scans shared")
    }
}
