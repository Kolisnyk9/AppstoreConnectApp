import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var apiKey = ""
    @State private var hasExistingKey = false
    @State private var statusMessage: String?
    @State private var isError = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack {
                Text("Settings")
                    .font(.title2.bold())
                    .foregroundStyle(AppColors.textPrimary)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(AppColors.textTertiary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 20)

            AppColors.divider.frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Gemini section
                    HStack(spacing: 10) {
                        Image(systemName: "sparkle")
                            .font(.title3)
                            .foregroundStyle(AppColors.selectedBlue)
                        Text("Gemini API Key")
                            .font(.headline)
                            .foregroundStyle(AppColors.textPrimary)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("API Key")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AppColors.textSecondary)
                        SecureField(hasExistingKey ? "Key saved in Keychain" : "Enter your Gemini API key", text: $apiKey)
                            .textFieldStyle(.plain)
                            .padding(10)
                            .background(AppColors.inputBg)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    HStack(spacing: 6) {
                        Image(systemName: "info.circle")
                            .font(.caption2)
                            .foregroundStyle(AppColors.textTertiary)
                        Text("Used by the AI translation feature to generate \"What's New\" text in multiple languages via Google Gemini.")
                            .font(.caption2)
                            .foregroundStyle(AppColors.textTertiary)
                    }

                    if let statusMessage {
                        HStack(spacing: 4) {
                            Image(systemName: isError ? "xmark.circle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(isError ? AppColors.warningRed : AppColors.activeGreen)
                            Text(statusMessage)
                                .foregroundStyle(isError ? AppColors.warningRed : AppColors.activeGreen)
                        }
                        .font(.caption)
                    }

                    HStack {
                        if hasExistingKey {
                            Button {
                                KeychainService.deleteGeminiKey()
                                apiKey = ""
                                hasExistingKey = false
                                statusMessage = "API key removed."
                                isError = false
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "trash")
                                    Text("Remove Key")
                                }
                                .font(.callout.weight(.medium))
                                .foregroundStyle(AppColors.warningRed)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(AppColors.warningRed.opacity(0.15))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }

                        Spacer()

                        Button {
                            saveKey()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "checkmark")
                                Text("Save Key")
                            }
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 8)
                            .background(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? AppColors.selectedBlue.opacity(0.4)
                                : AppColors.selectedBlue)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    HStack(spacing: 6) {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(AppColors.textTertiary)
                        Text("Your API key is stored securely in the system Keychain.")
                            .font(.caption2)
                            .foregroundStyle(AppColors.textTertiary)
                    }
                }
                .padding(24)
            }
        }
        .frame(width: 480, height: 380)
        .background(AppColors.cardBg)
        .onAppear {
            if let existing = KeychainService.loadGeminiKey(), !existing.isEmpty {
                hasExistingKey = true
            }
        }
    }

    private func saveKey() {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try KeychainService.saveGeminiKey(trimmed)
            hasExistingKey = true
            apiKey = ""
            statusMessage = "API key saved successfully."
            isError = false
        } catch {
            statusMessage = error.localizedDescription
            isError = true
        }
    }
}
