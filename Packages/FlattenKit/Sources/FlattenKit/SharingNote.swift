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

/// The small sign of sharing under Documents on the scan screen: a cloud with an
/// arrow while scans are on their way to S3, a cloud with a tick once all sent
/// this session have arrived. Nothing when sharing is off, when nothing has been
/// sent yet, or when an upload failed (the "Not shared yet · retry" line says so).
public enum SharingSign: Equatable {
    case sending
    case shared

    public static func state(sharingOn: Bool, failed: Bool, sending: Bool, sentThisSession: Int) -> SharingSign? {
        guard sharingOn, !failed else { return nil }
        if sending { return .sending }
        return sentThisSession > 0 ? .shared : nil
    }

    /// The SF Symbol drawn.
    public var symbol: String {
        switch self {
        case .sending: return "icloud.and.arrow.up"
        case .shared: return "checkmark.icloud"
        }
    }

    /// What VoiceOver says.
    public var spoken: String {
        switch self {
        case .sending: return "Sharing scans"
        case .shared: return "Scans shared"
        }
    }
}
