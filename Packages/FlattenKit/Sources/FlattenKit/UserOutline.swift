import Foundation

/// The outline the person drew for a page, as the app keeps it beside the capture
/// (`outline_user.json`, docs/CAPTURE_FORMAT.md). The corners are named as in the marked
/// outlines of the test set (`photo`, `width`, `height`, `corners`), so that each
/// correction can be read as one.
public struct UserOutline: Codable, Equatable {
    public static let fileName = "outline_user.json"

    public var version = 1
    /// The photo's file name in the capture, and its size in pixels as stored.
    public var photo: String
    public var width: Int
    public var height: Int
    /// [x, y] in pixels of the photo as stored (sensor orientation, never turned), in order
    /// round the page: clockwise from the top left as the page was shown.
    public var corners: [[Double]]
    /// The outline it replaced, in the same units; nil when none had been found.
    public var replaced: [[Double]]?
    /// The app that wrote it ("0.29 (123)"), and when (ISO 8601).
    public var app: String
    public var time: String

    public init(photo: String, width: Int, height: Int, corners: [Vec2], replaced: [[Double]]? = nil,
                app: String, time: Date) {
        self.photo = photo; self.width = width; self.height = height
        self.corners = corners.map { [($0.x * 10).rounded() / 10, ($0.y * 10).rounded() / 10] }
        self.replaced = replaced
        self.app = app
        self.time = ISO8601DateFormatter().string(from: time)
    }

    /// The corners for `FlattenOptions.givenOutline`, for a photo decoded at `width` by
    /// `height`. Nil when the file does not hold an outline that can be used.
    public func outline(width w: Int, height h: Int) -> [Vec2]? {
        guard width > 0, height > 0, corners.count == 4, corners.allSatisfy({ $0.count == 2 }) else { return nil }
        let sx = Double(w) / Double(width), sy = Double(h) / Double(height)
        let scaled = corners.map { Vec2($0[0] * sx, $0[1] * sy) }
        return GivenOutline.problem(corners: scaled, photoWidth: w, photoHeight: h) == nil ? scaled : nil
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// The outline kept in a capture's folder, if any. Blocking.
    public static func load(from folder: URL) -> UserOutline? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(fileName)) else { return nil }
        return try? JSONDecoder().decode(UserOutline.self, from: data)
    }
}
