import SwiftUI

@main
struct FlatScanCaptureApp: App {
    @StateObject private var model = AppModel()
    /// The launch picture is still up.
    @State private var launching = true

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .environmentObject(model.documents)
                .overlay {
                    if launching {
                        LaunchView()
                            .transition(.opacity)
                    }
                }
                .task {
                    // Long enough for one sweep of the laser, no longer.
                    try? await Task.sleep(nanoseconds: 1_300_000_000)
                    withAnimation(.easeOut(duration: 0.35)) { launching = false }
                }
        }
    }
}
