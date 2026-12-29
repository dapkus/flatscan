import SwiftUI
#if DEBUG && targetEnvironment(simulator)
extension UIApplication {
    @objc func diagSendEvent(_ event: UIEvent) {
        for t in event.allTouches ?? [] where t.phase == .began || t.phase == .ended || t.phase == .cancelled {
            let p = t.location(in: nil)
            NSLog("DIAG touch phase=%d at %.0f,%.0f view=%@", t.phase.rawValue, p.x, p.y, t.view.map { String(describing: type(of: $0)) } ?? "nil")
        }
        diagSendEvent(event)
    }
    static func diagInstall() {
        let a = class_getInstanceMethod(UIApplication.self, #selector(UIApplication.sendEvent(_:)))!
        let b = class_getInstanceMethod(UIApplication.self, #selector(UIApplication.diagSendEvent(_:)))!
        method_exchangeImplementations(a, b)
    }
}
#endif

@main
struct FlatScanCaptureApp: App {
    @StateObject private var model = AppModel()
    /// The launch picture is still up.
    @State private var launching = true

    init() {
        #if DEBUG && targetEnvironment(simulator)
        // The UI tests' sample document, before the model reads the documents.
        UIScreensSample.seedIfAsked()
        UIApplication.diagInstall()
        // A simulated scanning session's settings (-simCapture).
        SimCapturePlayer.prepareIfAsked()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .environmentObject(model.documents)
                .overlay {
                    if launching {
                        LaunchView()
                            .transition(.opacity)
                            // A tap skips it.
                            .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { launching = false } }
                    }
                }
                .task {
                    // The scene plays once through, no longer.
                    try? await Task.sleep(nanoseconds: UInt64(LaunchView.playSeconds * 1_000_000_000))
                    withAnimation(.easeOut(duration: 0.35)) { launching = false }
                }
        }
    }
}
