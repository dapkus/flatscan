// The form behind "Upload captures to S3". What is typed here stays on the
// phone: see S3Settings.swift.

import SwiftUI
import UIKit

struct S3SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var enabled = false
    @State private var bucket = ""
    @State private var region = S3Settings.defaultRegion
    @State private var accessKeyId = ""
    /// Only what is typed now. The stored key is never shown.
    @State private var secretKey = ""
    @State private var testing = false
    @State private var message: String?
    @State private var messageIsError = false

    /// The on/off switch is for settings typed on this phone. With only the
    /// built-in key it would do nothing, so it shows once there is nothing built
    /// in, settings are saved, or the person starts typing their own.
    private var showsOwnToggle: Bool {
        S3Settings.builtIn() == nil || model.s3HasOwnSettings
            || !bucket.isEmpty || !accessKeyId.isEmpty || !secretKey.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                if S3Settings.builtIn() != nil {
                    Section {
                        Text("This build already has a bucket and an upload key. Captures upload with nothing to fill in here. Anything typed below takes their place.")
                            .foregroundStyle(.secondary)
                    }
                }
                if showsOwnToggle {
                    Section {
                        Toggle("Upload after each capture", isOn: $enabled)
                    }
                } else {
                    Section {
                        Text("Uploads follow the switch \"Share my scans for testing\" in Settings.")
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    Button("Paste settings") { paste() }
                } footer: {
                    Text("Fills in everything below from one line copied on your Mac (flatscan-s3:bucket:region:key ID:secret), then clears the clipboard.")
                }
                Section {
                    TextField("Bucket", text: $bucket)
                    TextField("Region", text: $region)
                    TextField("Access key ID", text: $accessKeyId)
                    SecureField(model.s3HasSecretKey ? "Secret access key (saved)" : "Secret access key",
                                text: $secretKey)
                } footer: {
                    Text("Use the uploader's key. It can only add files to the bucket. The secret key is kept in the Keychain on this phone.")
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                Section {
                    Button("Test upload") { test() }
                        .disabled(testing)
                    if testing {
                        Text("Testing…")
                            .foregroundStyle(.secondary)
                    } else if let message {
                        Text(message)
                            .foregroundStyle(messageIsError ? Color.red : Color.green)
                    }
                }
                Section {
                    Button("Clear", role: .destructive) { clear() }
                }
            }
            .navigationTitle("Upload to S3")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        if save() {
                            dismiss()
                        } else {
                            message = "The secret key could not be stored in the Keychain."
                            messageIsError = true
                        }
                    }
                }
            }
            // Done is the only way out, so that what was typed is stored.
            .interactiveDismissDisabled()
            .onAppear { load() }
        }
    }

    private func load() {
        let settings = model.s3Settings
        enabled = settings.enabled
        bucket = settings.bucket
        region = settings.region
        accessKeyId = settings.accessKeyId
    }

    /// Stores the fields. Returns false if the secret key could not be stored.
    @discardableResult
    private func save() -> Bool {
        var settings = S3Settings()
        settings.enabled = enabled
        settings.bucket = bucket
        settings.region = region
        settings.accessKeyId = accessKeyId
        let stored = model.saveS3(settings, secretKey: secretKey)
        if stored {
            secretKey = ""
        }
        return stored
    }

    /// Fills the form from the one-line form of the settings on the clipboard.
    private func paste() {
        guard let text = UIPasteboard.general.string,
              let parsed = S3Settings.parseOneLine(text) else {
            message = "The clipboard does not hold a flatscan-s3 line."
            messageIsError = true
            return
        }
        enabled = parsed.settings.enabled
        bucket = parsed.settings.bucket
        region = parsed.settings.region
        accessKeyId = parsed.settings.accessKeyId
        secretKey = parsed.secretKey
        // The line holds the secret key: do not leave it where other apps can read it.
        UIPasteboard.general.string = ""
        message = "Filled in. Press Test upload."
        messageIsError = false
    }

    private func test() {
        guard save() else {
            message = "The secret key could not be stored in the Keychain."
            messageIsError = true
            return
        }
        testing = true
        model.testS3Upload { text, isError in
            testing = false
            message = text
            messageIsError = isError
        }
    }

    private func clear() {
        model.clearS3()
        enabled = false
        bucket = ""
        region = S3Settings.defaultRegion
        accessKeyId = ""
        secretKey = ""
        message = nil
    }
}
