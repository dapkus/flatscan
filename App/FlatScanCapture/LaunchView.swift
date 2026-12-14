// What shows while the app starts: the system's launch picture, held a moment
// longer with a line under it, then faded to the camera. The picture and the
// colour are the ones the system shows first (project.yml, UILaunchScreen),
// in the same place, so the change from one to the other is not seen.
//
// The picture: a folded sheet in space, read by a line of light, and the same
// sheet flat on the plane below; the reader is a small hovering robot, the app itself. The flat sheet lies, among the plane's own people. After Edwin
// Abbott's Flatland (1884), whose line is under it.

import SwiftUI

struct LaunchView: View {
    @State private var shown = false

    var body: some View {
        ZStack {
            Color("LaunchBackground").ignoresSafeArea()
            Image("Launch")
                .accessibilityHidden(true)
        }
        .overlay(alignment: .bottom) {
            Text("Upward, not Northward.")
                .font(.footnote.italic())
                .fontDesign(.serif)
                .foregroundStyle(.white.opacity(0.6))
                .opacity(shown ? 1 : 0)
                .padding(.bottom, 56)
        }
        .onAppear {
            withAnimation(.easeIn(duration: 0.5)) { shown = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("FlatScan is starting")
    }
}
