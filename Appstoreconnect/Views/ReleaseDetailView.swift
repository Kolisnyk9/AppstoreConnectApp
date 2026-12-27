import SwiftUI

/// Build → pre-check → submit → release, on one screen.
struct ReleaseDetailView: View {
    @Bindable var viewModel: ReleaseViewModel
    var app: AppResource
    var editorVM: LocalizationEditorViewModel
    /// Jump to the section where an issue gets fixed.
    var onOpen: (EditorTab) -> Void

    /// A change that reaches customers or App Review, or can't be undone. Always confirmed first.
    private enum Confirmation {
        case submit, cancelReview, release, releaseToAll
        case encryption(ReleaseBuild, usesNonExempt: Bool)
    }

    @State private var confirmation: Confirmation?
    @State private var releaseType = "AFTER_APPROVAL"
    @State private var scheduledDate = Date().addingTimeInterval(24 * 3600)

    private var versionName: String { viewModel.version?.attributes.versionString ?? "" }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(
                appName: app.attributes.name,
                title: "Check & Submit",
                subtitle: "Attach a build, check that nothing is missing, and send the version to App Review."
            ) {
                IconButton(systemImage: "arrow.up.right.square", help: "Open in App Store Connect", action: openAppStoreConnect)
                IconButton(systemImage: "arrow.clockwise", help: "Reload status") {
                    Task { await reload() }
                }
                .disabled(viewModel.isBusy)
            }

            if !viewModel.hasLoaded {
                if viewModel.errors.isEmpty {
                    ProgressView("Loading release status…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    EmptyStateView(
                        icon: "exclamationmark.triangle",
                        title: "Couldn't load the release status",
                        message: viewModel.errors.joined(separator: "\n"),
                        tint: AppColors.warningOrange
                    ) {
                        Button("Try Again") { Task { await reload() } }
                            .buttonStyle(.borderedProminent)
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        messages
                        if viewModel.version != nil {
                            statusCard
                            buildCard
                            releaseOptionsCard
                            if viewModel.canSubmit || viewModel.isRejected { checkCard }
                        } else {
                            noVersionCard
                        }
                        if viewModel.livePhasedState != nil { livePhasedCard }
                    }
                    .padding(24)
                    .frame(maxWidth: 900, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.windowBg)
        // Unstructured on purpose: leaving the tab must not cancel a load halfway.
        .onAppear { Task { await reload() } }
        // A version created from the sidebar while this screen is open.
        .onChange(of: editorVM.allVersions.map(\.id)) { old, _ in
            if !old.isEmpty { Task { await reload() } }
        }
        .alert(
            confirmationTitle,
            isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            presenting: confirmation
        ) { action in
            confirmationButtons(action)
        } message: { action in
            Text(confirmationMessage(action))
        }
    }

    private func reload() async {
        if editorVM.hasLoaded { viewModel.preferredPlatform = editorVM.platform }
        await viewModel.load()
        syncReleaseOptions()
    }

    private func syncReleaseOptions() {
        releaseType = viewModel.releaseType
        if let date = viewModel.scheduledDate { scheduledDate = date }
    }

    private func openAppStoreConnect() {
        if let url = URL(string: "https://appstoreconnect.apple.com/apps/\(app.id)/distribution") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Messages

    @ViewBuilder
    private var messages: some View {
        if let label = viewModel.workingLabel {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(label).font(.callout).foregroundStyle(AppColors.textSecondary)
            }
        }
        if !viewModel.errors.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(viewModel.errors, id: \.self) { error in
                    Label(error, systemImage: "xmark.octagon.fill")
                        .font(.callout)
                        .foregroundStyle(AppColors.warningRed)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            .cardStyle()
        } else if let message = viewModel.message {
            Label(message, systemImage: "checkmark.circle.fill")
                .font(.callout)
                .foregroundStyle(AppColors.activeGreen)
                .cardStyle()
        }
    }

    private func cardTitle(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(AppColors.textPrimary)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(AppColors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Status

    private var statusCard: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    cardTitle("Version \(versionName)")
                    StatusBadge(label: LocaleHelper.versionStateLabel(viewModel.state), color: stateColor)
                }
                note(stateExplanation)
            }
            Spacer(minLength: 12)
            if viewModel.canSubmit {
                Button("Submit for Review…") {
                    Task {
                        await viewModel.runCheck()
                        if viewModel.issues != nil { confirmation = .submit }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isBusy || viewModel.attachedBuild == nil || editorVM.hasUnsavedChanges)
                .help(submitHelp)
            } else if viewModel.isWaitingForRelease {
                Button("Release Now…") { confirmation = .release }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.isBusy)
            } else if viewModel.canCancelReview {
                Button("Remove from Review…") { confirmation = .cancelReview }
                    .disabled(viewModel.isBusy)
            } else if viewModel.isRejected {
                Button("Open App Store Connect", action: openAppStoreConnect)
            }
        }
        .cardStyle()
    }

    private var submitHelp: String {
        if editorVM.hasUnsavedChanges { return "Save or discard your text changes first" }
        if viewModel.attachedBuild == nil { return "Attach a build first" }
        return "Runs the check, then asks before sending anything"
    }

    private var stateColor: Color {
        switch viewModel.state {
        case "REJECTED", "METADATA_REJECTED", "INVALID_BINARY": return AppColors.warningRed
        case "WAITING_FOR_REVIEW", "IN_REVIEW", "WAITING_FOR_EXPORT_COMPLIANCE": return AppColors.warningOrange
        case "PENDING_DEVELOPER_RELEASE", "PENDING_APPLE_RELEASE", "PROCESSING_FOR_DISTRIBUTION", "ACCEPTED": return AppColors.activeGreen
        default: return AppColors.selectedBlue
        }
    }

    private var stateExplanation: String {
        if viewModel.canSubmit, editorVM.hasUnsavedChanges {
            return "You have unsaved text changes. Save them first, because Apple reviews only what's saved."
        }
        switch viewModel.state {
        case "PREPARE_FOR_SUBMISSION": return "Not sent yet. Attach a build and submit when the check is clean."
        case "READY_FOR_REVIEW": return "Added to a draft submission, but not sent to App Review yet."
        case "DEVELOPER_REJECTED": return "You removed it from review. Make your changes and submit again."
        case "INVALID_BINARY": return "Apple couldn't accept the build. Upload and attach a new one."
        case "WAITING_FOR_REVIEW": return "Sent. App Review hasn't started yet."
        case "IN_REVIEW": return "App Review is looking at it now."
        case "REJECTED", "METADATA_REJECTED": return "App Review found a problem. Read their message and resubmit in App Store Connect."
        case "PENDING_DEVELOPER_RELEASE":
            return viewModel.releaseType == "SCHEDULED" ? "Approved. It goes live on the scheduled date, or release it now." : "Approved. It goes live when you release it."
        default: return "Apple is processing this version."
        }
    }

    private var noVersionCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            cardTitle("No version in progress")
            if let live = viewModel.liveVersion {
                note("Version \(live.attributes.versionString) is live. To ship an update, choose New Version… in the version menu on the left.")
            } else {
                note("Choose New Version… in the version menu on the left to start one.")
            }
        }
        .cardStyle()
    }

    // MARK: - Build

    private var buildCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            cardTitle("Build")
            if let build = viewModel.attachedBuild {
                buildRow(build, isAttached: true)
                if build.usesNonExemptEncryption == nil { encryptionQuestion(build) }
            } else {
                note("No build attached to version \(versionName).")
            }

            let others = viewModel.builds.filter { $0.id != viewModel.attachedBuild?.id && !$0.expired && !$0.internalOnly }
            if viewModel.canEdit {
                if others.isEmpty {
                    if viewModel.attachedBuild == nil {
                        note("Upload one for \(versionName) from Xcode. It appears here once Apple receives it, usually within minutes.")
                    }
                } else {
                    AppColors.divider.frame(height: 1)
                    ForEach(others) { buildRow($0, isAttached: false) }
                }
            }
        }
        .cardStyle()
    }

    private func buildRow(_ build: ReleaseBuild, isAttached: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isAttached ? "checkmark.circle.fill" : "shippingbox")
                .foregroundStyle(isAttached ? AppColors.activeGreen : AppColors.textTertiary)
            Text("Build \(build.number)")
                .font(.callout.weight(.semibold))
                .foregroundStyle(AppColors.textPrimary)
            if let date = build.uploadedDate {
                Text(date.formatted(date: .abbreviated, time: .shortened))
                    .font(.callout)
                    .foregroundStyle(AppColors.textSecondary)
            }
            if build.expired {
                StatusBadge(label: "Expired", color: AppColors.warningRed)
            } else if build.processingState != "VALID" {
                StatusBadge(
                    label: build.processingState.capitalized,
                    color: build.processingState == "PROCESSING" ? AppColors.warningOrange : AppColors.warningRed
                )
            }
            Spacer()
            if !isAttached {
                Button("Attach") { Task { await viewModel.attach(build) } }
                    .disabled(viewModel.isBusy || !build.isSelectable)
            }
        }
    }

    private func encryptionQuestion(_ build: ReleaseBuild) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Does this build use non-exempt encryption?")
                .font(.callout.weight(.semibold))
                .foregroundStyle(AppColors.warningOrange)
            note("Apple needs this export compliance answer before review. Apps that use only HTTPS or Apple's built-in encryption are usually exempt, but the answer is your legal declaration.")
            HStack {
                Button("No, or Only Exempt…") { confirmation = .encryption(build, usesNonExempt: false) }
                Button("Yes…") { confirmation = .encryption(build, usesNonExempt: true) }
                Link("Apple's Rules", destination: URL(string: "https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance")!)
                    .font(.callout)
            }
            .disabled(viewModel.isBusy)
        }
    }

    // MARK: - Release options

    private var releaseOptionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            cardTitle("After approval")
            Picker("Release", selection: $releaseType) {
                Text("Release automatically").tag("AFTER_APPROVAL")
                Text("Wait for me to release it").tag("MANUAL")
                Text("Release automatically, but not before a date").tag("SCHEDULED")
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            .disabled(!viewModel.canEdit || viewModel.isBusy)
            if releaseType == "SCHEDULED" {
                DatePicker("Not before", selection: $scheduledDate, displayedComponents: [.date, .hourAndMinute])
                    .font(.callout)
                    .fixedSize()
                    .disabled(!viewModel.canEdit || viewModel.isBusy)
            }
            if hasReleaseChanges, viewModel.canEdit {
                HStack {
                    Button("Save") {
                        Task {
                            await viewModel.setReleaseType(releaseType, date: scheduledDate)
                            if viewModel.errors.isEmpty { syncReleaseOptions() }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.isBusy || (releaseType == "SCHEDULED" && scheduledDate <= Date()))
                    Button("Cancel", action: syncReleaseOptions)
                }
            }

            if viewModel.isUpdate {
                AppColors.divider.frame(height: 1)
                Toggle(isOn: Binding(
                    get: { viewModel.phasedRelease != nil },
                    set: { enabled in Task { await viewModel.setPhased(enabled) } }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Phased release over 7 days")
                            .font(.callout)
                            .foregroundStyle(AppColors.textPrimary)
                        Text("Automatic updates reach 1% of users on day 1 and everyone on day 7. You can pause it.")
                            .font(.caption)
                            .foregroundStyle(AppColors.textTertiary)
                    }
                }
                .disabled(viewModel.isBusy || !(viewModel.canEdit || viewModel.isWaitingForRelease || VersionState.inReview.contains(viewModel.state)))
            }
        }
        .cardStyle()
    }

    private var hasReleaseChanges: Bool {
        if releaseType != viewModel.releaseType { return true }
        guard releaseType == "SCHEDULED" else { return false }
        guard let saved = viewModel.scheduledDate else { return true }
        return abs(saved.timeIntervalSince(scheduledDate)) >= 60
    }

    // MARK: - Pre-check

    private var checkCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                cardTitle("Check before submitting")
                if let date = viewModel.checkedAt, viewModel.issues != nil {
                    Text("Checked at \(date.formatted(date: .omitted, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                }
                Spacer()
                if viewModel.isChecking { ProgressView().controlSize(.small) }
                Button(viewModel.issues == nil ? "Run Check" : "Check Again") {
                    Task { await viewModel.runCheck() }
                }
                .disabled(viewModel.isBusy)
            }
            if let issues = viewModel.issues {
                if issues.isEmpty {
                    Label("Nothing missing that this check can see.", systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(AppColors.activeGreen)
                }
                issueList("Must fix", viewModel.blockers, icon: "xmark.octagon.fill", color: AppColors.warningRed)
                issueList("Worth a look", viewModel.warnings, icon: "exclamationmark.triangle.fill", color: AppColors.warningOrange)
            } else {
                note("Looks at the saved text, links, screenshots, previews, build and review contact for every language.")
            }
            Text("Not covered: app privacy answers, age rating, pricing and agreements. Apple checks those when you submit.")
                .font(.caption)
                .foregroundStyle(AppColors.textTertiary)
        }
        .cardStyle()
    }

    @ViewBuilder
    private func issueList(_ title: String, _ issues: [ReadinessIssue], icon: String, color: Color) -> some View {
        if !issues.isEmpty {
            Text("\(title) (\(issues.count))")
                .font(.caption.bold())
                .foregroundStyle(AppColors.textTertiary)
            ForEach(issues) { issue in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: icon).foregroundStyle(color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(issue.title)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(AppColors.textPrimary)
                        if let detail = issue.detail {
                            Text(detail).font(.caption).foregroundStyle(AppColors.textSecondary)
                        }
                        if !issue.locales.isEmpty {
                            Text(issue.locales.map { "\(LocaleHelper.displayName(for: $0)) (\($0))" }.joined(separator: ", "))
                                .font(.caption)
                                .foregroundStyle(AppColors.textTertiary)
                                .lineLimit(3)
                                .help(issue.locales.joined(separator: ", "))
                        }
                    }
                    Spacer(minLength: 8)
                    fixButton(issue)
                }
            }
        }
    }

    @ViewBuilder
    private func fixButton(_ issue: ReadinessIssue) -> some View {
        switch issue.destination {
        case .text: Button("Open Text") { onOpen(.text) }
        case .screenshots: Button("Open Screenshots") { onOpen(.screenshots) }
        case .previews: Button("Open Previews") { onOpen(.previews) }
        case .appStoreConnect: Button("App Store Connect", action: openAppStoreConnect)
        case .release: EmptyView()
        }
    }

    // MARK: - Live phased release

    private var livePhasedCard: some View {
        let state = viewModel.livePhasedState ?? ""
        let day = viewModel.livePhasedRelease?.attr("currentDayNumber")?.int
        let live = viewModel.liveVersion?.attributes.versionString ?? ""
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    cardTitle("Phased release of \(live)")
                    StatusBadge(label: state.capitalized, color: state == "PAUSED" ? AppColors.warningOrange : AppColors.activeGreen)
                }
                if state == "ACTIVE" || state == "PAUSED" {
                    note(day.map { "Day \($0) of 7." } ?? "Running.")
                } else if state == "COMPLETE" {
                    note("The update is available to everyone.")
                }
            }
            Spacer()
            if state == "ACTIVE" {
                Button("Pause") { Task { await viewModel.setLivePhased("PAUSED") } }
            } else if state == "PAUSED" {
                Button("Resume") { Task { await viewModel.setLivePhased("ACTIVE") } }
            }
            if state == "ACTIVE" || state == "PAUSED" {
                Button("Release to Everyone…") { confirmation = .releaseToAll }
            }
        }
        .disabled(viewModel.isBusy)
        .cardStyle()
    }

    // MARK: - Confirmations

    private var confirmationTitle: String {
        switch confirmation {
        case .submit: return "Submit \(app.attributes.name) \(versionName) for review?"
        case .cancelReview: return "Remove \(app.attributes.name) \(versionName) from review?"
        case .release: return "Release \(app.attributes.name) \(versionName) now?"
        case .releaseToAll: return "Release \(viewModel.liveVersion?.attributes.versionString ?? "") to everyone?"
        case .encryption(let build, _): return "Save the export compliance answer for build \(build.number)?"
        case nil: return ""
        }
    }

    @ViewBuilder
    private func confirmationButtons(_ action: Confirmation) -> some View {
        switch action {
        case .submit:
            Button(viewModel.blockers.isEmpty ? "Submit for Review" : "Submit Anyway") { run { await viewModel.submit() } }
        case .cancelReview:
            Button("Remove from Review", role: .destructive) { run { await viewModel.cancelReview() } }
        case .release:
            Button("Release Now") { run { await viewModel.release() } }
        case .releaseToAll:
            Button("Release to Everyone") { run { await viewModel.setLivePhased("COMPLETE"); return true } }
        case .encryption(let build, let usesNonExempt):
            Button(usesNonExempt ? "Save \"Yes\"" : "Save \"No\"") {
                run { await viewModel.answerEncryption(for: build, usesNonExempt: usesNonExempt); return true }
            }
        }
        Button("Cancel", role: .cancel) {}
    }

    /// Submitting and releasing change the version's state, so the sidebar's version menu follows.
    private func run(_ action: @escaping () async -> Bool) {
        Task {
            _ = await action()
            await editorVM.refreshVersionStates()
        }
    }

    private func confirmationMessage(_ action: Confirmation) -> String {
        switch action {
        case .submit:
            let build = viewModel.attachedBuild.map { "Build \($0.number)." } ?? ""
            let after: String
            switch viewModel.releaseType {
            case "MANUAL": after = "After approval it waits for you to release it."
            case "SCHEDULED":
                after = "After approval it goes live no earlier than \(viewModel.scheduledDate?.formatted(date: .abbreviated, time: .shortened) ?? "the scheduled date")."
            default: after = "After approval it goes live automatically."
            }
            var text = "\(build) \(after)"
            if !viewModel.blockers.isEmpty {
                text += "\n\nThe check found problems Apple is likely to refuse:\n" + viewModel.blockers.prefix(5).map { "• \($0.title)" }.joined(separator: "\n")
                if viewModel.blockers.count > 5 { text += "\n• and \(viewModel.blockers.count - 5) more" }
            } else if !viewModel.warnings.isEmpty {
                text += "\n\nWarnings to look at: \(viewModel.warnings.count)."
            }
            return text
        case .cancelReview:
            return "It loses its place in the review queue. You can submit it again later."
        case .release:
            return "It goes live on the App Store" + (viewModel.phasedRelease != nil ? " with a phased release." : " for everyone.") + " This can't be undone."
        case .releaseToAll:
            return "This ends the phased release and offers the update to all users at once. It can't be undone."
        case .encryption(_, let usesNonExempt):
            return usesNonExempt
                ? "You're declaring that the build uses non-exempt encryption. Apple may ask for documents in App Store Connect."
                : "You're declaring that the build uses no encryption, or only exempt encryption."
        }
    }
}
