// What shows while the app starts: the system's launch picture, carried on
// with a laser sweeping the page. The picture and the colour are the same
// ones the system shows first (project.yml, UILaunchScreen), in the same
// place, so the change from one to the other is not seen.

import SwiftUI

struct LaunchView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var swept = false

    var body: some View {
        ZStack {
            Color("LaunchBackground").ignoresSafeArea()
            Image("Launch")
                .overlay {
                    // A bright line crossing the page at the foot of the picture.
                    GeometryReader { box in
                        Capsule()
                            .fill(Color(red: 0.49, green: 1, blue: 0.70))
                            .frame(width: 3, height: box.size.height * 0.17)
                            .shadow(color: Color(red: 0.49, green: 1, blue: 0.70), radius: 6)
                            .position(x: box.size.width * (swept ? 0.80 : 0.22), y: box.size.height * 0.75)
                            .opacity(reduceMotion ? 0 : 0.9)
                    }
                }
                .accessibilityHidden(true)
        }
        .overlay(alignment: .bottom) {
            Text("Warming up the lasers…")
                .font(.footnote.monospaced())
                .foregroundStyle(.white.opacity(0.7))
                .padding(.bottom, 48)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.1)) { swept = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("FlatScan is starting")
    }
}
