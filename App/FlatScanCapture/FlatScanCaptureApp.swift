import SwiftUI

@main
enum FlatScanMain {
    @MainActor
    static func main() {
        #if DEBUG && targetEnvironment(simulator)
        if UnitTestHost.isAsked {
            UnitTestHost.main()
            return
        }
        #endif
        FlatScanCaptureApp.main()
    }
}

struct FlatScanCaptureApp: App {
    @StateObject private var model = AppModel()
    /// The launch picture is still up.
    @State private var launching = true

    init() {
        #if DEBUG && targetEnvironment(simulator)
        // The UI tests' sample document, before the model reads the documents.
        UIScreensSample.seedIfAsked()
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
