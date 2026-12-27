import SwiftUI

/// Creates the next App Store version. App Store Connect copies the current version's metadata
/// into it, so this only asks for what's new: the number and how it should be released.
struct NewVersionSheet: View {
    var viewModel: LocalizationEditorViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var versionString = ""
    @State private var releaseType = "AFTER_APPROVAL"
    @State private var scheduledDate = Self.defaultScheduledDate
    @State private var copyright = ""
    @State private var isCreating = false
    @State private var errorText: String?
    @State private var confirmDiscard = false

    /// Tomorrow at 10:00, rounded to the hour (App Store Connect schedules on the hour).
    private static var defaultScheduledDate: Date {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: Date()) ?? Date()
        return calendar.date(bySettingHour: 10, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    private var latest: String? { viewModel.latestVersionString }
    private var validation: String? {
        versionString.isEmpty ? nil : viewModel.validateNewVersion(versionString)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("New \(viewModel.platform.label) Version")
                    .font(.title2.bold())
                    .foregroundStyle(AppColors.textPrimary)
                Text((latest.map { "Latest is \($0). " } ?? "") + "Description, keywords, screenshots and other metadata are copied from the current version.")
                    .font(.callout)
                    .foregroundStyle(AppColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let blocking = viewModel.blockingVersion {
                Label("Version \(blocking.attributes.versionString) is \(LocaleHelper.versionStateLabel(blocking.attributes.appVersionState).lowercased()). App Store Connect allows one version in progress per platform.", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(AppColors.warningOrange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Version number
            VStack(alignment: .leading, spacing: 8) {
                Text("VERSION NUMBER")
                    .font(.caption.bold())
                    .foregroundStyle(AppColors.textTertiary)
                HStack(spacing: 8) {
                    TextField("e.g. 2.0.7", text: $versionString)
                        .textFieldStyle(.plain)
                        .font(.system(.title3, design: .monospaced))
                        .padding(10)
                        .background(AppColors.inputBg)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .frame(width: 160)
                    if let latest {
                        bumpButton("Patch", LocalizationEditorViewModel.bump(latest, .patch))
                        bumpButton("Minor", LocalizationEditorViewModel.bump(latest, .minor))
                        bumpButton("Major", LocalizationEditorViewModel.bump(latest, .major))
                    }
                }
                if let validation {
                    Text(validation)
                        .font(.caption)
                        .foregroundStyle(AppColors.warningRed)
                }
            }

            // Release
            VStack(alignment: .leading, spacing: 8) {
                Text("RELEASE")
                    .font(.caption.bold())
                    .foregroundStyle(AppColors.textTertiary)
                Picker("Release", selection: $releaseType) {
                    Text("Automatically after approval").tag("AFTER_APPROVAL")
                    Text("Manually").tag("MANUAL")
                    Text("Scheduled").tag("SCHEDULED")
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                if releaseType == "SCHEDULED" {
                    DatePicker("Not earlier than", selection: $scheduledDate, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                        .font(.callout)
                    Text("If approved later than this, it's released right after approval.")
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                }
            }

            // Copyright
            VStack(alignment: .leading, spacing: 8) {
                Text("COPYRIGHT (OPTIONAL)")
                    .font(.caption.bold())
                    .foregroundStyle(AppColors.textTertiary)
                TextField("e.g. \(Calendar.current.component(.year, from: Date())) Your Name", text: $copyright)
                    .textFieldStyle(.plain)
                    .padding(10)
                    .background(AppColors.inputBg)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("After creating")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppColors.textSecondary)
                Text("1. Write What's New (Text & Localizations)   2. Upload and attach a build   3. Check & Submit")
                    .font(.caption)
                    .foregroundStyle(AppColors.textTertiary)
            }

            if let errorText {
                Label(errorText, systemImage: "xmark.octagon.fill")
                    .font(.callout)
                    .foregroundStyle(AppColors.warningRed)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button {
                    if viewModel.hasUnsavedChanges { confirmDiscard = true } else { create() }
                } label: {
                    if isCreating {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Create Version \(versionString.isEmpty ? "" : versionString)")
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isCreating || viewModel.isSaving || versionString.isEmpty || validation != nil || viewModel.blockingVersion != nil)
            }
        }
        .padding(24)
        .frame(width: 520)
        .background(AppColors.windowBg)
        .alert("Discard unsaved changes?", isPresented: $confirmDiscard) {
            Button("Discard and Create", role: .destructive) { create() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The editor has edits that aren't saved to App Store Connect. Creating a version loads its text and loses them. Save or copy them first to keep them.")
        }
        .onAppear {
            if versionString.isEmpty, let latest {
                versionString = LocalizationEditorViewModel.bump(latest, .patch)
            }
        }
    }

    private func bumpButton(_ label: String, _ value: String) -> some View {
        Button {
            versionString = value
        } label: {
            VStack(spacing: 1) {
                Text(value).font(.callout.monospaced())
                Text(label).font(.system(size: 9)).foregroundStyle(AppColors.textTertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(versionString == value ? AppColors.selectedBlue.opacity(0.2) : AppColors.cardBg)
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    private func create() {
        isCreating = true
        errorText = nil
        Task {
            let error = await viewModel.createVersion(
                versionString: versionString,
                releaseType: releaseType,
                scheduledDate: scheduledDate,
                copyright: copyright
            )
            isCreating = false
            if let error { errorText = error } else { dismiss() }
        }
    }
}
