// The page screen itself, shown in a window: a page in a look keeps it on
// screen while other pages finish.

import SwiftUI
import XCTest
@testable import FlatScanCapture

final class PageLookScreenTests: LibraryTestCase {
    /// The picture the page screen shows.
    @MainActor
    private func picture(in view: UIView?) -> UIImage? {
        guard let view else { return nil }
        if view is ZoomingImageScrollView {
            return view.subviews.lazy.compactMap { ($0 as? UIImageView)?.image }.first
        }
        return view.subviews.lazy.compactMap { self.picture(in: $0) }.first
    }

    /// The Greyscale look is saved in grey; the page as it came out is in colour.
    private func isGrey(_ image: UIImage?) -> Bool {
        image?.cgImage?.colorSpace?.model == .monochrome
    }

    /// Before PR 52 each page that finished, anywhere, put the open page back in
    /// its Original picture until its look had been read again.
    @MainActor
    func testAPageKeepsItsLookOnScreenWhileAnotherFinishes() throws {
        let folder = try makeCapture("a")
        try makeCapture("b")
        let pages = [DocumentPage(id: "p1", capture: "a", state: .done, verdict: "good", mark: "fine", look: "greyscale"),
                     DocumentPage(id: "p2", capture: "b", state: .done, verdict: "good", mark: "fine")]
        XCTAssertTrue(DocumentStore.save(ScanDocument(id: "looks", name: "Looks", nameIsDefault: false,
                                                      created: Date(), pages: pages)))
        let model = AppModel()
        let document = try XCTUnwrap(model.documents.document("looks"))

        var found: UIWindowScene?
        waitUntil("the host's window") {
            found = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            return found != nil
        }
        let window = UIWindow(windowScene: try XCTUnwrap(found))
        window.rootViewController = UIHostingController(rootView:
            FlattenResultView(captureFolder: folder, look: document.pageLook(document.pages[0]), title: "Page 1 of 2")
                .environmentObject(model))
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        waitUntil("the look", seconds: 60) { isGrey(picture(in: window)) }

        // From here on, every picture drawn is looked at: each time the main thread
        // has done what there was to do and what changed is on its way to the screen.
        var looks = 0
        var originals = 0
        let watch = CFRunLoopObserverCreateWithHandler(
            nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue, true, CFIndex.max) { _, _ in
                guard let shown = self.picture(in: window) else { return }
                if self.isGrey(shown) { looks += 1 } else { originals += 1 }
            }
        CFRunLoopAddObserver(CFRunLoopGetMain(), watch, .commonModes)
        defer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), watch, .commonModes) }

        for _ in 0..<5 {
            model.simPageMade(capture: "b")
            // The screen loads the page again; so does the test, to know about when.
            var loaded = false
            Flattener.loadDisplay(captureFolder: folder) { _ in loaded = true }
            waitUntil("the page to load again") { loaded }
            letRun(0.2)
        }
        XCTAssertEqual(originals, 0, "times the page was shown in its Original picture")
        XCTAssertGreaterThan(looks, 5)

        // The screen does load again: a page that is itself made anew shows its new picture, in its look.
        try drawPage(in: folder, blockAtRight: true)
        model.simPageMade(capture: "a")
        waitUntil("the new picture in its look", seconds: 60) {
            let shown = picture(in: window)
            return isGrey(shown) && (try? isDark(shown, x: 0.9, y: 0.1)) == true
        }
    }
}
