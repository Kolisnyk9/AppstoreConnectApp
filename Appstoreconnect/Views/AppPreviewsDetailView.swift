import SwiftUI
import AppKit

struct AppPreviewsDetailView: View {
    @Bindable var viewModel: AppPreviewsViewModel
    var app: AppResource
    var editorVM: LocalizationEditorViewModel
    @State private var showReplaceConfirm = false
    @State private var showDeleteAllConfirm = false

    private var editableLocked: Bool {
        editorVM.selectedVersion?.id != editorVM.editableVersion?.id
    }

    private var syncableCount: Int {
        viewModel.readyDirectCount + viewModel.readyReplaceCount + viewModel.retryableCount
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            folderBar
            AppColors.divider.frame(height: 1)

            if editorVM.isLoading {
                centered(ProgressView("Loading version…"))
            } else if viewModel.isLoading {
                centered(ProgressView("Fetching current previews…"))
            } else if viewModel.rows.isEmpty {
                centered(Text("Waiting for the editor to finish loading version localizations.")
                    .font(.caption)
                    .foregroundStyle(AppColors.textSecondary))
            } else {
                localesList
            }

            statusBar
        }
        .alert("Replace existing previews?", isPresented: $showReplaceConfirm) {
            Button("Cancel", role: .cancel) { }
            if viewModel.readyDirectCount > 0 {
                Button("Only Empty Slots") {
                    Task { await viewModel.syncAll(replaceExisting: false) }
                }
            }
            Button("Replace", role: .destructive) {
                Task { await viewModel.syncAll(replaceExisting: true) }
            }
        } message: {
            Text("\(viewModel.readyReplaceCount) locale\(viewModel.readyReplaceCount == 1 ? "" : "s") already have previews in slots your folder provides. Replacing deletes \(viewModel.replacedPreviewTotal) existing preview\(viewModel.replacedPreviewTotal == 1 ? "" : "s") on App Store Connect.")
        }
        .alert("Delete all previews?", isPresented: $showDeleteAllConfirm) {
            Button("Cancel", role: .cancel) { }
            Button("Delete All", role: .destructive) {
                Task { await viewModel.deleteAllPreviews() }
            }
        } message: {
            Text("This deletes \(viewModel.totalExistingCount) preview\(viewModel.totalExistingCount == 1 ? "" : "s") across \(viewModel.localesWithExistingCount) locale\(viewModel.localesWithExistingCount == 1 ? "" : "s"). This cannot be undone.")
        }
    }

    private func centered<V: View>(_ content: V) -> some View {
        VStack {
            Spacer()
            HStack { Spacer(); content; Spacer() }
            Spacer()
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                if let version = editorVM.selectedVersion ?? editorVM.editableVersion {
                    HStack(spacing: 6) {
                        Image(systemName: "app.fill")
                            .foregroundStyle(AppColors.selectedBlue)
                        Text(app.attributes.name)
                            .font(.callout)
                            .foregroundStyle(AppColors.textSecondary)
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(AppColors.textTertiary)
                        Text("v\(version.attributes.versionString)")
                            .font(.callout)
                            .foregroundStyle(AppColors.textSecondary)
                    }
                }

                Spacer()

                Button {
                    Task { await viewModel.loadExistingPreviews() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.title3)
                        .foregroundStyle(AppColors.selectedBlue)
                }
                .buttonStyle(.plain)
                .help("Refresh current App Store previews and their processing state")
                .disabled(viewModel.isLoading || viewModel.isSyncing)

                if viewModel.pendingDeliveryCount > 0 {
                    pill(icon: "hourglass", text: "Still processing (\(viewModel.pendingDeliveryCount))", color: AppColors.warningOrange.opacity(0.85))
                        .help("Apple is still ingesting or transcoding these videos. Add for Review is blocked until they finish — refresh to check.")
                }

                if viewModel.totalExistingCount > 0 {
                    Button {
                        showDeleteAllConfirm = true
                    } label: {
                        pill(icon: "trash.fill", text: "Delete All", color: AppColors.warningRed.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isSyncing || editableLocked)
                    .help("Delete every app preview from every locale on this version. Cannot be undone.")
                }

                Button {
                    if viewModel.readyReplaceCount > 0 {
                        showReplaceConfirm = true
                    } else {
                        Task { await viewModel.syncAll(replaceExisting: false) }
                    }
                } label: {
                    Text("Sync All")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(syncableCount == 0 ? AppColors.textTertiary : AppColors.selectedBlue)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(syncableCount == 0 || viewModel.isSyncing || viewModel.isScanning || editableLocked)
                .help(syncAllHelp)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 12)

            HStack {
                Text("App Previews")
                    .font(.title.bold())
                    .foregroundStyle(AppColors.textPrimary)
                Spacer()
                if viewModel.isScanning {
                    ProgressView().controlSize(.small)
                    Text("Reading videos…")
                        .font(.caption2)
                        .foregroundStyle(AppColors.textSecondary)
                } else if !viewModel.rows.isEmpty {
                    let matched = viewModel.rows.filter(\.hasAnyIncoming).count
                    Text("\(matched) of \(viewModel.rows.count) locales matched")
                        .font(.caption2)
                        .foregroundStyle(AppColors.selectedBlue)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(AppColors.selectedBlue.opacity(0.15))
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
    }

    private func pill(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
            Text(text)
        }
        .font(.callout.weight(.medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(color)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var syncAllHelp: String {
        if syncableCount == 0 { return "No locales ready to sync" }
        var parts: [String] = []
        if viewModel.readyDirectCount > 0 { parts.append("\(viewModel.readyDirectCount) new") }
        if viewModel.readyReplaceCount > 0 { parts.append("\(viewModel.readyReplaceCount) replacing existing") }
        if viewModel.retryableCount > 0 { parts.append("\(viewModel.retryableCount) retry") }
        return "Upload previews: " + parts.joined(separator: " + ")
    }

    // MARK: - Folder bar

    private var folderBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "folder.fill")
                    .foregroundStyle(AppColors.textTertiary)
                TextField("Paste path to previews root (e.g. /Users/you/appstoreConnectVideo)", text: $viewModel.folderPathDisplay)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .padding(8)
                    .background(AppColors.inputBg)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .onSubmit {
                        viewModel.applyFolder(URL(fileURLWithPath: viewModel.folderPathDisplay))
                    }
                Button {
                    viewModel.pickFolder()
                } label: {
                    Text("Browse…")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(AppColors.selectedBlue)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("Under App Sandbox, pasting a path only works for folders you've previously granted access to. Use Browse to pick a new folder.")
            }
            Text(viewModel.platform == .macOS
                 ? "Per-locale folders with video_mac.mp4 (video_2_mac.mp4, video_3_mac.mp4 for more slots)."
                 : "Per-locale folders with video.mp4 for iPhone 6.9\", video_ipad.mp4 for iPad 13\". Add _2 / _3 for extra slots (video_2.mp4).")
                .font(.caption2)
                .foregroundStyle(AppColors.textTertiary)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
    }

    // MARK: - Locales list

    private var localesList: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(viewModel.rows) { row in
                    LocalePreviewCard(
                        row: row,
                        displayTypes: viewModel.displayTypes,
                        actionsDisabled: editableLocked || viewModel.isSyncing || viewModel.isScanning
                    ) {
                        Task { await viewModel.syncLocale(row) }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Status bar

    private var statusBar: some View {
        HStack(spacing: 8) {
            if let err = viewModel.errorMessage {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(AppColors.warningRed)
                Text(err)
                    .font(.caption)
                    .foregroundStyle(AppColors.warningRed)
            } else if let success = viewModel.successMessage {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(AppColors.activeGreen)
                Text(success)
                    .font(.caption)
                    .foregroundStyle(AppColors.textSecondary)
            } else {
                Text(" ").font(.caption)
            }
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .background(AppColors.sidebarBg)
    }
}

// MARK: - Locale Card

private struct LocalePreviewCard: View {
    @Bindable var row: PreviewLocaleRow
    let displayTypes: [PreviewDisplayType]
    let actionsDisabled: Bool
    let onSync: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(LocaleHelper.flagEmoji(for: row.locale))
                    .font(.title2)
                VStack(alignment: .leading, spacing: 1) {
                    Text(LocaleHelper.displayName(for: row.locale))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(AppColors.textPrimary)
                    Text(row.locale)
                        .font(.caption2)
                        .foregroundStyle(AppColors.textTertiary)
                }
                Spacer()
                if !row.incomingWarnings.isEmpty {
                    capsule(icon: "exclamationmark.triangle", text: "spec warning", color: AppColors.warningOrange)
                        .help(row.incomingWarnings.joined(separator: "\n"))
                }
                if row.hasPendingDelivery {
                    capsule(icon: "hourglass", text: "\(row.pendingPreviews.count) processing", color: AppColors.warningOrange)
                        .help(row.pendingPreviews.map { "\($0.device.label) #\($0.slot) — \($0.preview.deliveryStateLabel)" }.joined(separator: "\n"))
                }
                if row.hasProblems {
                    capsule(icon: "exclamationmark.triangle.fill", text: "\(row.problemPreviews.count) problem\(row.problemPreviews.count == 1 ? "" : "s")", color: AppColors.warningRed)
                        .help(row.problemPreviews.compactMap { $0.preview.problemSummary }.joined(separator: "\n"))
                }
                statusBadge
                actionButton
            }

            if row.hasAnyIncoming || row.hasAnyExisting {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(displayTypes, id: \.self) { device in
                        let existing = row.existing[device] ?? []
                        let incoming = row.incoming[device] ?? []
                        if !existing.isEmpty || !incoming.isEmpty {
                            PreviewDeviceStrip(device: device, existing: existing, incoming: incoming)
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(AppColors.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch row.status {
        case .idle:
            EmptyView()
        case .noLocal:
            badge(text: "no folder match", color: AppColors.textTertiary)
        case .readyDirect:
            badge(text: "ready — new", color: AppColors.activeGreen)
        case .readyMerge:
            badge(text: "will replace \(row.replacedCount)", color: AppColors.warningOrange)
        case .uploading(let current, let total):
            HStack(spacing: 5) {
                ProgressView().controlSize(.small)
                Text("uploading \(current)/\(total)").font(.caption2).foregroundStyle(AppColors.textSecondary)
            }
        case .processing(let remaining):
            HStack(spacing: 5) {
                ProgressView().controlSize(.small)
                Text("ASC ingesting (\(remaining) left)")
                    .font(.caption2)
                    .foregroundStyle(AppColors.warningOrange)
            }
        case .stillProcessing(let remaining):
            badge(text: "ASC still processing \(remaining) — refresh later", color: AppColors.warningOrange)
        case .completed(let count):
            badge(text: "uploaded \(count)", color: AppColors.activeGreen)
        case .failed(let msg):
            badge(text: msg, color: AppColors.warningRed).help(msg)
        }
    }

    @ViewBuilder
    private var actionButton: some View {
        let label: String? = {
            switch row.status {
            case .readyDirect: return "Upload"
            case .readyMerge: return "Replace"
            case .failed where row.hasAnyIncoming: return "Retry"
            default: return nil
            }
        }()
        if let label {
            Button(action: onSync) {
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(row.status == .readyMerge ? AppColors.warningOrange : AppColors.selectedBlue)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .disabled(actionsDisabled)
        }
    }

    private func badge(text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15))
            .clipShape(Capsule())
    }

    private func capsule(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10))
            Text(text).font(.system(size: 10, weight: .medium))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(color.opacity(0.15))
        .clipShape(Capsule())
    }
}

// MARK: - Device Strip

private struct PreviewDeviceStrip: View {
    let device: PreviewDisplayType
    let existing: [AppPreviewResource]
    let incoming: [LocalPreview]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: device.iconName)
                Text(device.label)
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(AppColors.textTertiary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 8) {
                    if !existing.isEmpty {
                        column(title: "Current", tint: AppColors.textSecondary) {
                            ForEach(Array(existing.enumerated()), id: \.element.id) { index, preview in
                                RemotePreviewTile(preview: preview, slot: index + 1)
                            }
                        }
                    }
                    if !incoming.isEmpty {
                        column(title: "From folder", tint: AppColors.selectedBlue) {
                            ForEach(incoming) { file in
                                LocalPreviewTile(file: file)
                            }
                        }
                    }
                }
            }
        }
    }

    private func column<Content: View>(title: String, tint: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(tint)
            HStack(alignment: .top, spacing: 6) {
                content()
            }
        }
        .padding(6)
        .background(tint.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

private struct RemotePreviewTile: View {
    let preview: AppPreviewResource
    let slot: Int

    private var posterURL: URL? {
        guard let template = preview.attributes.previewImage?.templateUrl else { return nil }
        return URL(string: template
            .replacingOccurrences(of: "{w}", with: "200")
            .replacingOccurrences(of: "{h}", with: "360")
            .replacingOccurrences(of: "{f}", with: "png"))
    }

    var body: some View {
        VStack(spacing: 2) {
            Group {
                if let url = posterURL {
                    AsyncImage(url: url) { phase in
                        if case .success(let img) = phase {
                            img.resizable().aspectRatio(contentMode: .fit)
                        } else {
                            filmPlaceholder
                        }
                    }
                } else {
                    filmPlaceholder
                }
            }
            .frame(width: 60, height: 108)
            .background(AppColors.inputBg)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(alignment: .bottom) {
                if !preview.isComplete {
                    Text(preview.deliveryStateLabel)
                        .font(.system(size: 7, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 3)
                        .background((preview.isProblem ? AppColors.warningRed : AppColors.warningOrange).opacity(0.9))
                        .clipShape(Capsule())
                        .padding(3)
                }
            }
            Text("#\(slot) \(preview.attributes.fileName ?? "—")")
                .font(.system(size: 8))
                .foregroundStyle(AppColors.textTertiary)
                .lineLimit(1)
                .frame(maxWidth: 60)
        }
        .help(preview.problemSummary ?? preview.deliveryStateLabel)
    }

    private var filmPlaceholder: some View {
        Image(systemName: "film")
            .foregroundStyle(AppColors.textTertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct LocalPreviewTile: View {
    let file: LocalPreview

    var body: some View {
        VStack(spacing: 2) {
            VStack(spacing: 4) {
                Image(systemName: file.validationWarnings.isEmpty ? "film" : "exclamationmark.triangle")
                    .font(.title3)
                    .foregroundStyle(file.validationWarnings.isEmpty ? AppColors.selectedBlue : AppColors.warningOrange)
                Text(file.summary)
                    .font(.system(size: 8))
                    .foregroundStyle(AppColors.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(4)
            .frame(width: 60, height: 108)
            .background(AppColors.inputBg)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            Text("#\(file.slot) \(file.fileName)")
                .font(.system(size: 8))
                .foregroundStyle(AppColors.textTertiary)
                .lineLimit(1)
                .frame(maxWidth: 60)
        }
        .help(file.validationWarnings.isEmpty ? file.fileURL.path : file.validationWarnings.joined(separator: "\n"))
        .onTapGesture(count: 2) {
            NSWorkspace.shared.open(file.fileURL)
        }
    }
}
