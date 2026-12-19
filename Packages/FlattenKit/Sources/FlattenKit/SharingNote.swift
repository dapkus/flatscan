import Foundation

/// What the capture app says, quietly, when a scan was not uploaded because the
/// person has not agreed to share. The app's upload decision lives in AppModel;
/// this is only the words, kept here so a test can pin them.
public enum SharingNote {
    /// The line under the capture, or nil when there is nothing to say.
    ///
    /// It is said only when the app carries a built-in upload key, the person has
    /// not typed settings of their own, and sharing is off. With no built-in key
    /// (other people's builds, the simulator) there is nothing that could have been
    /// shared. With their own settings, the On/Off of those settings applies.
    /// `ownEnabled` is part of the question but does not change the answer.
    public static func line(hasBuiltIn: Bool, hasOwnSettings: Bool,
                            ownEnabled: Bool, sharingAllowed: Bool) -> String? {
        guard hasBuiltIn else { return nil }
        if hasOwnSettings { return nil }
        if sharingAllowed { return nil }
        return offLine
    }

    public static let offLine = "Not shared: sharing is off (Settings)"
}
