// Which picture a page is shown and saved as: the flattened page (the
// default), the plain one (the same photo corrected as one flat plane), or the
// photo as taken. The person chooses per page; the document keeps the choice,
// and the thumbnails, the PDF and the saved pictures all ask here for the file.
//
// The page's text was read on the flattened picture and its lines lie where
// they are there. Laid over another picture they would be in the wrong places,
// so a page saved as Plain or Photo goes into the PDF without its text.

import Foundation

enum PictureChoice: String {
    case flattened
    case plain
    case photo

    /// A saved value, or Flattened when there is none.
    init(stored: String?) {
        self = stored.flatMap { PictureChoice(rawValue: $0) } ?? .flattened
    }

    /// What is saved: nothing for the default.
    var stored: String? { self == .flattened ? nil : rawValue }
}

extension DocumentPage {
    var choice: PictureChoice { PictureChoice(stored: picture) }
}

/// The file a page is shown and saved from.
struct ShownPicture {
    var url: URL
    /// Quarter turns clockwise the file needs to stand as the page is read.
    var turns: Int
    /// The text read for the page lies where this picture shows it.
    var carriesText: Bool
    /// The photo as taken: no look is laid on it, and its size on paper is
    /// not known.
    var isPhoto: Bool

    /// The picture chosen, or the nearest there is. Nil when the page has no
    /// flattened picture and no other was asked for. `turnsOwed` are those the
    /// saved reading says the pictures still need (pages of older versions).
    /// Reads one small file; call it off the main thread.
    static func find(in captureFolder: URL, choice: PictureChoice, turnsOwed: Int) -> ShownPicture? {
        let fm = FileManager.default
        let flattened = captureFolder.appendingPathComponent(FlattenFiles.flattened)
        let made = fm.fileExists(atPath: flattened.path)
        let usual = made ? ShownPicture(url: flattened, turns: turnsOwed, carriesText: true, isPhoto: false) : nil
        if choice == .flattened { return usual }

        let facts = Flattener.savedFacts(in: captureFolder)
        // No page was found: the picture made is already the plain one, or
        // the photo, and the text was read on it.
        if made, let instead = facts?.noPagePicture, choice == .plain || instead == choice.rawValue { return usual }
        if choice == .plain {
            let plain = captureFolder.appendingPathComponent(FlattenFiles.plain)
            guard fm.fileExists(atPath: plain.path) else { return usual }
            return ShownPicture(url: plain, turns: turnsOwed, carriesText: false, isPhoto: false)
        }
        guard let photo = Flattener.photoFile(in: captureFolder, named: facts?.stillFile) else { return usual }
        // The photo is stored as the sensor has it; a page shot upright needs
        // one turn, and it then follows every turn the page was given.
        let turns = (facts?.turns ?? 1) + turnsOwed
        return ShownPicture(url: photo, turns: turns, carriesText: false, isPhoto: true)
    }
}
