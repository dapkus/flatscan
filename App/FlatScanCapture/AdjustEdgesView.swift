// Adjust edges: the plain photo with the page's outline on it, its four corners
// to drag, and a magnified view of the spot being moved. Done makes the page
// again inside the outline shown; Reset puts back the automatic one. Sideways
// the buttons and words stand beside the photo, which gets the whole height.

import SwiftUI
import UIKit

struct AdjustEdgesView: View {
    let edges: EdgesToAdjust
    /// Done, with the corners in pixels of the stored photo.
    let use: ([CGPoint]) -> Void
    /// Done, with the automatic outline put back in place of a drawn one.
    let useAutomatic: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The corners as shares of the picture shown, in order round the page.
    @State private var corners: [CGPoint]
    /// The outline shown is the automatic one, untouched.
    @State private var isAutomatic: Bool
    @State private var moved = false
    /// The corner being dragged, and how far from it the finger went down.
    @State private var dragged: Int?
    @State private var grip = CGSize.zero

    private static let names = ["Top left", "Top right", "Bottom right", "Bottom left"]
    /// Room round the photo, so that a corner at its rim can be taken hold of.
    private static let margin: CGFloat = 24
    /// How near a corner a finger must go down to take hold of it.
    private static let reach: CGFloat = 64
    private static let loupeSize: CGFloat = 132
    private static let loupeZoom: CGFloat = 3

    init(edges: EdgesToAdjust, use: @escaping ([CGPoint]) -> Void, useAutomatic: @escaping () -> Void) {
        self.edges = edges
        self.use = use
        self.useAutomatic = useAutomatic
        _corners = State(initialValue: edges.corners.map { edges.share(of: $0) })
        _isAutomatic = State(initialValue: !edges.drawnBefore)
    }

    private var photoCorners: [CGPoint] { corners.map { edges.point(at: $0) } }

    private var problem: String? { edges.problem(with: photoCorners) }

    var body: some View {
        if sideways {
            sidewaysScreen
        } else {
            uprightScreen
        }
    }

    /// The phone is held sideways (on an iPhone, a compact height).
    private var sideways: Bool { heightClass == .compact }

    private var uprightScreen: some View {
        NavigationStack {
            VStack(spacing: 0) {
                photoArea
                footer
            }
            .navigationTitle("Adjust edges")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { cancelButton }
                ToolbarItem(placement: .topBarTrailing) {
                    doneButton.buttonStyle(.borderedProminent)
                }
            }
        }
    }

    /// No bar across the top or bottom: both would come off the photo's
    /// height. The column scrolls when large text does not fit.
    private var sidewaysScreen: some View {
        HStack(spacing: 0) {
            photoArea
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Adjust edges")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    doneButton.buttonStyle(.borderedProminent)
                    cancelButton.buttonStyle(.bordered)
                    resetButton
                    hintText
                }
                .padding()
            }
            .frame(width: typeSize.isAccessibilitySize ? 260 : 200)
            .background(.bar)
        }
        .background(Color(uiColor: .systemBackground))
    }

    private var photoArea: some View {
        GeometryReader { space in
            canvas(in: space.size)
        }
        .background(Color.black)
    }

    private var cancelButton: some View {
        Button { dismiss() } label: {
            Text("Cancel")
                .frame(maxWidth: sideways ? .infinity : nil)
        }
        .accessibilityIdentifier("edgesCancel")
    }

    private var doneButton: some View {
        Button { finish() } label: {
            Text("Done")
                .frame(maxWidth: sideways ? .infinity : nil)
        }
        .accessibilityIdentifier("edgesDone")
    }

    /// Reset, when there is something to go back from.
    @ViewBuilder
    private var resetButton: some View {
        if !isAutomatic {
            Button { reset() } label: {
                Text("Reset")
                    .frame(maxWidth: sideways ? .infinity : nil)
            }
            .buttonStyle(.bordered)
            .accessibilityHint("Puts back the automatic outline")
            .accessibilityIdentifier("edgesReset")
        }
    }

    /// What to do, or what is wrong with the outline.
    private var hintText: some View {
        Text(hint)
            .font(.footnote)
            .foregroundStyle(problem == nil ? Color.secondary : Color.orange)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("edgesHint")
    }

    /// Upright, under the photo: the words and Reset.
    private var footer: some View {
        HStack(spacing: 12) {
            hintText
            resetButton
        }
        .frame(minHeight: 36)
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var hint: String {
        if let problem { return problem }
        if isAutomatic, edges.drawnBefore { return "Done goes back to the automatic outline." }
        return "Drag each corner onto a corner of the page."
    }

    // MARK: The photo and its outline

    private func canvas(in space: CGSize) -> some View {
        let frame = photoFrame(in: space)
        return ZStack(alignment: .topLeading) {
            Color.black
            Image(uiImage: edges.picture)
                .resizable()
                .frame(width: frame.width, height: frame.height)
                .accessibilityLabel("Photo of the page")
                .accessibilityIdentifier("edgesPhoto")
                .position(x: frame.midX, y: frame.midY)
            shade(frame: frame)
            outline(frame: frame)
                .stroke(lineColor, lineWidth: 2)
            ForEach(corners.indices, id: \.self) { index in
                handle(index, frame: frame)
            }
            if let dragged {
                loupe(at: dragged, frame: frame, space: space)
            }
        }
        .frame(width: space.width, height: space.height)
        .clipped()
        .contentShape(Rectangle())
        .gesture(drag(frame: frame))
        .accessibilityElement(children: .contain)
    }

    private var lineColor: Color { problem == nil ? .yellow : .orange }

    private func photoFrame(in space: CGSize) -> CGRect {
        let size = edges.picture.size
        let roomWide = max(1, space.width - 2 * Self.margin)
        let roomHigh = max(1, space.height - 2 * Self.margin)
        let scale = min(roomWide / max(1, size.width), roomHigh / max(1, size.height))
        let width = size.width * scale
        let height = size.height * scale
        return CGRect(x: (space.width - width) / 2, y: (space.height - height) / 2, width: width, height: height)
    }

    private func place(_ share: CGPoint, in frame: CGRect) -> CGPoint {
        CGPoint(x: frame.minX + share.x * frame.width, y: frame.minY + share.y * frame.height)
    }

    private func outline(frame: CGRect) -> Path {
        Path { path in
            path.addLines(corners.map { place($0, in: frame) })
            path.closeSubpath()
        }
    }

    /// What lies outside the outline, darker.
    private func shade(frame: CGRect) -> some View {
        var path = Path(frame)
        path.addPath(outline(frame: frame))
        return path.fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))
            .accessibilityHidden(true)
    }

    private func handle(_ index: Int, frame: CGRect) -> some View {
        let at = place(corners[index], in: frame)
        let across = Int((corners[index].x * 100).rounded())
        let down = Int((corners[index].y * 100).rounded())
        return Circle()
            .fill(Color.white.opacity(dragged == index ? 0 : 0.35))
            .overlay { Circle().stroke(lineColor, lineWidth: 3) }
            .frame(width: 26, height: 26)
            .frame(width: 44, height: 44)
            .accessibilityElement()
            .accessibilityLabel("\(Self.names[index]) corner")
            .accessibilityValue("\(across) percent across, \(down) percent down")
            .accessibilityIdentifier("edgeCorner\(index)")
            .accessibilityAction(named: "Move left") { nudge(index, x: -0.01, y: 0) }
            .accessibilityAction(named: "Move right") { nudge(index, x: 0.01, y: 0) }
            .accessibilityAction(named: "Move up") { nudge(index, x: 0, y: -0.01) }
            .accessibilityAction(named: "Move down") { nudge(index, x: 0, y: 0.01) }
            .position(at)
    }

    /// The spot being moved, magnified, clear of the finger that covers it.
    private func loupe(at index: Int, frame: CGRect, space: CGSize) -> some View {
        let share = corners[index]
        let width = frame.width * Self.loupeZoom
        let height = frame.height * Self.loupeZoom
        let large = CGRect(x: 0, y: 0, width: width, height: height)
        return ZStack {
            Color.black
            ZStack(alignment: .topLeading) {
                Image(uiImage: edges.picture)
                    .resizable()
                    .frame(width: width, height: height)
                outline(frame: large)
                    .stroke(lineColor, lineWidth: 1.5)
            }
            .frame(width: width, height: height)
            .offset(x: (0.5 - share.x) * width, y: (0.5 - share.y) * height)
            Circle()
                .stroke(Color.white, lineWidth: 1)
                .frame(width: 10, height: 10)
        }
        .frame(width: Self.loupeSize, height: Self.loupeSize)
        .clipShape(Circle())
        .overlay { Circle().stroke(Color.white, lineWidth: 2) }
        .position(loupePlace(place(share, in: frame), space: space))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Above the finger; beside it where there is no room above.
    private func loupePlace(_ at: CGPoint, space: CGSize) -> CGPoint {
        let half = Self.loupeSize / 2
        let away = half + 44
        var x = at.x
        var y = at.y - away
        if y < half {
            y = max(half, at.y)
            x = at.x < space.width / 2 ? at.x + away : at.x - away
        }
        return CGPoint(x: min(max(x, half), max(half, space.width - half)), y: y)
    }

    // MARK: Moving

    private func drag(frame: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragged == nil { takeHold(at: value.startLocation, frame: frame) }
                guard let dragged else { return }
                let x = value.location.x + grip.width
                let y = value.location.y + grip.height
                let share = CGPoint(x: (x - frame.minX) / max(1, frame.width),
                                    y: (y - frame.minY) / max(1, frame.height))
                // A touch that has not moved changes nothing.
                if value.translation != .zero { move(dragged, to: share) }
            }
            .onEnded { _ in dragged = nil }
    }

    /// The corner nearest the finger, if one is near enough. The corner keeps
    /// its distance from the finger, so it does not jump when touched.
    private func takeHold(at start: CGPoint, frame: CGRect) {
        var nearest: (index: Int, distance: CGFloat)?
        for index in corners.indices {
            let at = place(corners[index], in: frame)
            let distance = hypot(at.x - start.x, at.y - start.y)
            if distance < (nearest?.distance ?? Self.reach) { nearest = (index, distance) }
        }
        guard let nearest else { return }
        let at = place(corners[nearest.index], in: frame)
        grip = CGSize(width: at.x - start.x, height: at.y - start.y)
        dragged = nearest.index
    }

    private func move(_ index: Int, to share: CGPoint) {
        corners[index] = CGPoint(x: min(max(share.x, 0), 1), y: min(max(share.y, 0), 1))
        moved = true
        isAutomatic = false
    }

    private func nudge(_ index: Int, x: CGFloat, y: CGFloat) {
        move(index, to: CGPoint(x: corners[index].x + x, y: corners[index].y + y))
    }

    private func reset() {
        corners = edges.automatic.map { edges.share(of: $0) }
        isAutomatic = true
        moved = false
    }

    private func finish() {
        if isAutomatic, edges.drawnBefore {
            useAutomatic()
        } else if isAutomatic, edges.automaticFound {
            // Nothing was changed: the page is already made so.
        } else if !isAutomatic, !moved {
            // The outline drawn before, as it was.
        } else if problem != nil {
            // The line under the photo says what is wrong.
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        } else {
            use(photoCorners)
        }
        dismiss()
    }
}
