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
