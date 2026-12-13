// The result of flattening one capture: the unrolled page, the same photo
// corrected through a single plane, and the photo itself, to flip between.

import SwiftUI
import UIKit

enum FlattenPicture: String, CaseIterable, Identifiable {
    case flattened
    case plain
    case photo

    var id: String { rawValue }

    var title: String {
        switch self {
        case .flattened: return "Flattened"
        case .plain: return "Plain"
        case .photo: return "Photo"
        }
    }
}

struct FlattenResultView: View {
    let captureFolder: URL

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var picture: FlattenPicture = .flattened
    @State private var display = FlattenDisplay()
    @State private var loading = true
    /// Extra quarter turns clockwise, for viewing only.
    @State private var quarterTurns = 0

    private var name: String { captureFolder.lastPathComponent }

    private var redoing: Bool { model.flatteningName == name }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                Picker("Picture", selection: $picture) {
                    ForEach(FlattenPicture.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                ZStack {
                    Color.black
                    if let image = shownImage {
                        ZoomableImageView(image: image)
                    } else if loading || redoing {
                        ProgressView().tint(.white)
                    } else {
                        Text(missingText)
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                ScrollView {
                    words
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                }
                .frame(maxHeight: 190)
            }
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Redo") { redo() }
                        .disabled(redoing)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack {
                        Button {
                            quarterTurns = (quarterTurns + 1) % 4
                        } label: {
                            Image(systemName: "rotate.right")
                        }
                        .accessibilityLabel("Turn the picture")
                        Button("Done") { dismiss() }
                    }
                }
            }
            .onAppear { reload() }
            .onChange(of: model.flattenGeneration) { _, _ in reload() }
        }
    }

    /// The numbers in plain words, then warnings in red, then standing limits.
    @ViewBuilder
    private var words: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
            if redoing {
                Text(model.flattenStatus ?? "Flattening…")
                    .font(.callout)
            } else if let report = display.report {
                if !report.verdict.isEmpty {
                    // The quick answer first: move on, look again, or scan again.
                    Label(report.verdict == "good" ? "Good scan"
                            : report.verdict == "check" ? "Check: \(report.verdictReason)"
                            : "Retake: \(report.verdictReason)",
                          systemImage: report.verdict == "good" ? "checkmark.circle.fill"
                            : report.verdict == "check" ? "exclamationmark.triangle.fill" : "xmark.octagon.fill")
                        .font(.headline)
                        .foregroundStyle(report.verdict == "good" ? Color.green
                            : report.verdict == "check" ? Color.orange : Color.red)
                }
                Text(report.headline)
                    .font(.callout)
                ForEach(report.warnings.indices, id: \.self) { index in
                    Text(report.warnings[index])
                        .font(.callout)
                        .foregroundStyle(.red)
                }
                ForEach(report.details.indices, id: \.self) { index in
                    Text(report.details[index])
                        .font(.caption)
                }
                ForEach(report.notes.indices, id: \.self) { index in
                    Text(report.notes[index])
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if !loading {
                Text("No numbers were saved for this capture.")
                    .font(.callout)
            }
            if model.flattenStatusIsError, let status = model.flattenStatus {
                Text(status)
                    .font(.callout)
                    .foregroundStyle(.red)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var caption: String {
        switch picture {
        case .flattened: return "Flattened: the photo with the folds found in the depth data unrolled."
        case .plain: return "Plain: the same photo corrected as one flat plane, as an ordinary scanner would."
        case .photo: return "Photo: as taken."
        }
    }

    private var missingText: String {
        switch picture {
        case .flattened: return "No flattened picture. Tap Redo to try again."
        case .plain: return "No plain picture."
        case .photo: return "The photo could not be read."
        }
    }

    private var shownImage: UIImage? {
        let base: UIImage?
        switch picture {
        case .flattened: base = display.flattened
        case .plain: base = display.plain
        case .photo: base = display.photo
        }
        guard let base else { return nil }
        return FlattenResultView.turned(base, quarterTurns: quarterTurns)
    }

    /// The image marked to be drawn some quarter turns further clockwise. The
    /// pixels are not touched.
    private static func turned(_ image: UIImage, quarterTurns: Int) -> UIImage {
        guard quarterTurns % 4 != 0, let cgImage = image.cgImage else { return image }
        // Clockwise order of the orientations that only turn.
        let order: [UIImage.Orientation] = [.up, .right, .down, .left]
        let start = order.firstIndex(of: image.imageOrientation) ?? 0
        let next = order[(start + quarterTurns) % 4]
        return UIImage(cgImage: cgImage, scale: image.scale, orientation: next)
    }

    private func reload() {
        loading = true
        Flattener.loadDisplay(captureFolder: captureFolder) { loaded in
            display = loaded
            loading = false
        }
    }

    private func redo() {
        guard !redoing else { return }
        model.flatten(captureFolder: captureFolder, copyAfter: false)
    }
}

/// An image that can be pinched to zoom and dragged about. Double-tap zooms
/// in, and again back out. The zoom is kept when the image is swapped, so the
/// same spot can be compared between pictures.
struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> ZoomingImageScrollView {
        let view = ZoomingImageScrollView(frame: .zero)
        view.setImage(image)
        return view
    }

    func updateUIView(_ uiView: ZoomingImageScrollView, context: Context) {
        uiView.setImage(image)
    }
}

final class ZoomingImageScrollView: UIScrollView, UIScrollViewDelegate {
    private let imageView = UIImageView()
    private var laidOutSize = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 8
        bouncesZoom = true
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        backgroundColor = .black
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func setImage(_ image: UIImage) {
        if imageView.image !== image {
            imageView.image = image
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Fit the image to the view whenever the view's size changes. Zooming
        // and panning change only the bounds origin, so they are left alone.
        if bounds.size != laidOutSize {
            laidOutSize = bounds.size
            zoomScale = 1
            imageView.frame = CGRect(origin: .zero, size: bounds.size)
            contentSize = bounds.size
            contentOffset = .zero
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        if zoomScale > 1.01 {
            setZoomScale(1, animated: true)
        } else {
            let point = recognizer.location(in: imageView)
            let size = CGSize(width: bounds.width / 3, height: bounds.height / 3)
            zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                            width: size.width, height: size.height), animated: true)
        }
    }
}
