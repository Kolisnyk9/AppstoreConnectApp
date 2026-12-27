import SwiftUI
import AppKit

struct CreateProfileView: View {
    var onCreate: (String, ProfileCredentials) -> Void
    var onCancel: () -> Void

    @State private var name = ""
    @State private var issuerID = ""
    @State private var keyID = ""
    @State private var privateKey = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 10) {
                Image(systemName: "key.fill")
                    .font(.title3)
                    .foregroundStyle(AppColors.selectedBlue)
                Text("App Store Connect API")
                    .font(.headline)
                    .foregroundStyle(AppColors.textPrimary)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Profile Name")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppColors.textSecondary)
                TextField("e.g. My App Team", text: $name)
                    .textFieldStyle(.plain)
                    .padding(10)
                    .background(AppColors.inputBg)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Issuer ID")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppColors.textSecondary)
                    TextField("xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx", text: $issuerID)
                        .textFieldStyle(.plain)
                        .padding(10)
                        .background(AppColors.inputBg)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Key ID")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppColors.textSecondary)
                    TextField("XXXXXXXXXX", text: $keyID)
                        .textFieldStyle(.plain)
                        .padding(10)
                        .background(AppColors.inputBg)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Private Key (.p8)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppColors.textSecondary)
                    Spacer()
                    Button {
                        openFile()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "folder")
                            Text("Browse")
                        }
                        .font(.caption)
                        .foregroundStyle(AppColors.selectedBlue)
                    }
                    .buttonStyle(.plain)
                }
                TextEditor(text: $privateKey)
                    .font(.system(.caption, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(AppColors.inputBg)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .frame(minHeight: 100)
            }

            HStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.caption2)
                    .foregroundStyle(AppColors.textTertiary)
                Text("Keys are stored securely in your system Keychain")
                    .font(.caption2)
                    .foregroundStyle(AppColors.textTertiary)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                }
                .buttonStyle(.plain)
                .foregroundStyle(AppColors.textSecondary)

                Button {
                    let creds = ProfileCredentials(
                        issuerID: issuerID.trimmingCharacters(in: .whitespacesAndNewlines),
                        keyID: keyID.trimmingCharacters(in: .whitespacesAndNewlines),
                        privateKey: privateKey
                    )
                    onCreate(name.trimmingCharacters(in: .whitespacesAndNewlines), creds)
                } label: {
                    HStack(spacing: 4) {
                        Text("Save Profile")
                        Image(systemName: "arrow.right")
                    }
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(isFormValid ? AppColors.selectedBlue : AppColors.selectedBlue.opacity(0.4))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(!isFormValid)
            }
        }
        .padding(24)
        .background(AppColors.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var isFormValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !issuerID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !keyID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !privateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func openFile() {
        let panel = NSOpenPanel()
        panel.allowedFileTypes = ["p8"]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        if panel.runModal() == .OK, let url = panel.url {
            if let data = try? Data(contentsOf: url),
               let contents = String(data: data, encoding: .utf8) {
                privateKey = contents
            }
        }
    }
}
