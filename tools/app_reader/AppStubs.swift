// Stand-ins, for this command-line reader only, for app names that TextReader.swift
// mentions but the reader does not use. The real ones are in App/FlatScanCapture
// (Flattener.swift, PageLooks.swift, ShownPicture.swift), which need UIKit and are not built here. Only
// the share-sheet PDF path names them; the eval never calls it.
import Foundation

enum FlattenFiles {
    static let flattened = "flattened.jpg"
}

enum ScanLook: String {
    case original
}

enum LookStore {
    static func pictureURL(captureFolder: URL, look: ScanLook, file: String) -> URL? { nil }
}

enum PictureChoice: String {
    case flattened
}

struct ShownPicture {
    var url: URL
    var turns: Int
    var carriesText: Bool
    var isPhoto: Bool

    static func find(in captureFolder: URL, choice: PictureChoice, turnsOwed: Int) -> ShownPicture? { nil }
}
