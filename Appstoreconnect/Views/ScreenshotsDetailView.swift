import SwiftUI
import AppKit

struct ScreenshotsDetailView: View {
    @Bindable var viewModel: ScreenshotsViewModel
    var app: AppResource
    var editorVM: LocalizationEditorViewModel
    @State private var showBulkMerge = false
    @State private var showPendingList = false
    @State private var showDeleteAllConfirm = false
    @State private var showDeleteLegacyConfirm = false

    private var editableLocked: Bool {
        editorVM.selectedVersion?.id != editorVM.editableVersion?.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            folderBar
            AppColors.divider.frame(height: 1)

            if editorVM.isLoading {
                Spacer()
                HStack { Spacer(); ProgressView("Loading version…"); Spacer() }
                Spacer()
            } else if viewModel.isLoading {
                Spacer()
                HStack { Spacer(); ProgressView("Fetching current screenshots…"); Spacer() }
                Spacer()
            } else if viewModel.rows.isEmpty {
                emptyState
            } else {
                localesList
            }

            statusBar
        }
        .sheet(item: $viewModel.pendingMerge) { merge in
            ScreenshotMergeSheet(
                merge: merge,
                onConfirm: { resolved in
                    Task { await viewModel.applyMerge(resolved) }
                },
                onCancel: { viewModel.cancelMerge() }
            )
        }
        .sheet(isPresented: $showBulkMerge) {
            ScreenshotBulkMergeSheet(
                rows: viewModel.mergePendingRows,
                onApply: { selected, action in
                    showBulkMerge = false
                    Task { await viewModel.applyBulkMerge(selected: selected, selectedAction: action) }
                },
                onCancel: { showBulkMerge = false }
            )
        }
        .sheet(isPresented: $showPendingList) {
            PendingDeliverySheet(
                items: viewModel.pendingDeliveryItems,
                onRefresh: {
                    Task { await viewModel.loadExistingScreenshots() }
                },
                onClose: { showPendingList = false }
            )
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
                    Task { await viewModel.loadExistingScreenshots() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.title3)
                        .foregroundStyle(AppColors.selectedBlue)
                }
                .buttonStyle(.plain)
                .help("Refresh current App Store screenshots")
                .disabled(viewModel.isLoading)

                if viewModel.legacyScreenshotCount > 0 {
                    Button {
                        showDeleteLegacyConfirm = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.octagon.fill")
                            Text("Delete Legacy (\(viewModel.legacyScreenshotCount))")
                        }
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(AppColors.warningRed)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isSyncing || editableLocked)
                    .help("Delete screenshots stuck in legacy slots (iPhone 6.5\" / iPad 12.9\") that ASC's web UI can't remove. These trigger ASC's \"dimensions wrong\" error. Your current iPhone 6.9\" and iPad 13\" screenshots are kept.")
                    .alert("Delete legacy screenshots?", isPresented: $showDeleteLegacyConfirm) {
                        Button("Cancel", role: .cancel) { }
                        Button("Delete Legacy", role: .destructive) {
                            Task { await viewModel.deleteLegacyScreenshots() }
                        }
                    } message: {
                        Text("Removes \(viewModel.legacyScreenshotCount) screenshot\(viewModel.legacyScreenshotCount == 1 ? "" : "s") across \(viewModel.localesWithLegacyCount) locale\(viewModel.localesWithLegacyCount == 1 ? "" : "s") stuck in legacy slots (iPhone 6.5\" / iPad 12.9\"). Your current iPhone 6.9\" and iPad 13\" screenshots are kept.")
                    }
                }

                if viewModel.totalExistingCount > 0 {
                    Button {
                        showDeleteAllConfirm = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "trash.fill")
                            Text("Delete All")
                        }
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(AppColors.warningRed.opacity(0.85))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isSyncing || editableLocked)
                    .help("Delete every screenshot from every locale on this version. Use this to recover from a wedged ASC state. Cannot be undone.")
                    .alert("Delete all screenshots?", isPresented: $showDeleteAllConfirm) {
                        Button("Cancel", role: .cancel) { }
                        Button("Delete All", role: .destructive) {
                            Task { await viewModel.deleteAllScreenshots() }
                        }
                    } message: {
                        Text("This deletes \(viewModel.totalExistingCount) screenshot\(viewModel.totalExistingCount == 1 ? "" : "s") across \(viewModel.localesWithExistingCount) locale\(viewModel.localesWithExistingCount == 1 ? "" : "s"). This cannot be undone — you'll need to re-upload from your folder to restore them.")
                    }
                }

                if viewModel.pendingDeliveryCount > 0 {
                    Button {
                        showPendingList = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "hourglass")
                            Text("Still processing (\(viewModel.pendingDeliveryCount))")
                        }
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(AppColors.warningOrange.opacity(0.85))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .help("List every screenshot ASC still has in its processing pipeline — these are what block Add-for-Review.")
                }

                if mergeReadyCount >= 2 {
                    Button {
                        showBulkMerge = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "rectangle.stack.badge.person.crop")
                            Text("Bulk Merge (\(mergeReadyCount))")
                        }
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(AppColors.cardBg)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(AppColors.selectedBlue, lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isSyncing || editableLocked)
                    .help("Pick a subset of the \(mergeReadyCount) merge-pending locales and apply Keep/Replace in one batch.")
                }

                if viewModel.attentionRowCount > 0 {
                    Button {
                        Task { await viewModel.retryProblems() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "wrench.and.screwdriver.fill")
                            Text("Fix Problems (\(viewModel.attentionRowCount))")
                        }
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(AppColors.warningOrange)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isSyncing || editableLocked)
                    .help(fixProblemsHelp)
                }

                Button {
                    Task { await viewModel.syncAll() }
                } label: {
                    Text("Sync All")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(totalReadyCount == 0 ? AppColors.textTertiary : AppColors.selectedBlue)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(totalReadyCount == 0 || viewModel.isSyncing || editableLocked)
                .help(syncAllHelp)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 12)

            HStack {
                Text("Screenshots")
                    .font(.title.bold())
                    .foregroundStyle(AppColors.textPrimary)
                Spacer()
                if !viewModel.rows.isEmpty {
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

    private var directReadyCount: Int {
        viewModel.rows.filter { $0.status == .readyDirect }.count
    }

    private var mergeReadyCount: Int {
        viewModel.rows.filter { $0.status == .readyMerge }.count
    }

    private var totalReadyCount: Int { directReadyCount + mergeReadyCount }

    private var syncAllHelp: String {
        if totalReadyCount == 0 { return "No locales ready to sync" }
        var parts: [String] = []
        if directReadyCount > 0 { parts.append("\(directReadyCount) direct upload\(directReadyCount == 1 ? "" : "s")") }
        if mergeReadyCount > 0 { parts.append("\(mergeReadyCount) merge\(mergeReadyCount == 1 ? "" : "s")") }
        return "Sync " + parts.joined(separator: " + ")
    }

    private var fixProblemsHelp: String {
        let recoverable = viewModel.recoverableProblemCount
        if recoverable == 0 {
            return "Retry failed uploads. No ASC-flagged screenshots have a local replacement."
        }
        return "Re-upload \(recoverable) problem screenshot\(recoverable == 1 ? "" : "s") using matching files from the folder, plus retry failed direct uploads."
    }

    // MARK: - Folder bar

    private var folderBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "folder.fill")
                .foregroundStyle(AppColors.textTertiary)
            TextField("Paste path to localizations root (e.g. /Users/you/Downloads/localizations)", text: $viewModel.folderPathDisplay)
                .textFieldStyle(.plain)
                .font(.callout)
                .padding(8)
                .background(AppColors.inputBg)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .onSubmit {
                    let url = URL(fileURLWithPath: viewModel.folderPathDisplay)
                    viewModel.applyFolder(url)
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
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "photo.stack")
                .font(.system(size: 48))
                .foregroundStyle(AppColors.textTertiary)
            Text("No locales loaded")
                .font(.title3.bold())
                .foregroundStyle(AppColors.textPrimary)
            Text("Waiting for the editor to finish loading version localizations.")
                .font(.caption)
                .foregroundStyle(AppColors.textSecondary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Locales list

    private var localesList: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(viewModel.rows) { row in
                    LocaleScreenshotCard(row: row, editableLocked: editableLocked) {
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

// MARK: - Locale Row Card

private struct LocaleScreenshotCard: View {
    @Bindable var row: LocaleSyncRow
    let editableLocked: Bool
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
                if row.hasLegacyScreenshots {
                    legacyBadge
                }
                if row.hasPendingDelivery {
                    pendingBadge
                }
                if row.hasProblems {
                    problemBadge
                }
                statusBadge
                actionButton
            }

            countsLine

            if row.hasAnyIncoming || row.hasAnyExisting {
                deviceSections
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
            badge(text: "ready — empty target", color: AppColors.activeGreen)
        case .readyMerge:
            badge(text: "needs merge", color: AppColors.warningOrange)
        case .uploading(let current, let total):
            HStack(spacing: 5) {
                ProgressView().controlSize(.small)
                Text("\(current)/\(total)").font(.caption2).foregroundStyle(AppColors.textSecondary)
            }
        case .processing(let remaining):
            HStack(spacing: 5) {
                ProgressView().controlSize(.small)
                Text("ASC processing (\(remaining) left)")
                    .font(.caption2)
                    .foregroundStyle(AppColors.warningOrange)
            }
        case .stillProcessing(let remaining):
            badge(text: "ASC still processing \(remaining) — refresh later", color: AppColors.warningOrange)
                .help("Uploads finished; Apple hasn't finished processing yet. Nothing to retry — refresh in a few minutes.")
        case .completed(let count):
            badge(text: "uploaded \(count)", color: AppColors.activeGreen)
        case .failed(let msg):
            badge(text: msg, color: AppColors.warningRed).help(msg)
        }
    }

    private var legacyBadge: some View {
        let count = row.legacyScreenshots.count
        return HStack(spacing: 4) {
            Image(systemName: "exclamationmark.octagon.fill")
                .font(.system(size: 10))
            Text("\(count) legacy slot")
                .font(.system(size: 10, weight: .medium))
        }
        .foregroundStyle(AppColors.warningRed)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(AppColors.warningRed.opacity(0.18))
        .clipShape(Capsule())
        .help("This locale has \(count) screenshot\(count == 1 ? "" : "s") in a legacy slot (iPhone 6.5\" / iPad 12.9\"), which triggers ASC's \"dimensions wrong\" error. Use \"Delete Legacy\" to remove them.")
    }

    private var pendingBadge: some View {
        let pending = row.pendingScreenshots
        let count = pending.count
        let summary = pending
            .map { "\($0.device.label) #\($0.slot) — \($0.screenshot.deliveryStateLabel)" }
            .prefix(6)
            .joined(separator: "\n")
        return HStack(spacing: 4) {
            Image(systemName: "hourglass")
                .font(.system(size: 10))
            Text("\(count) pending")
                .font(.system(size: 10, weight: .medium))
        }
        .foregroundStyle(AppColors.warningOrange)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(AppColors.warningOrange.opacity(0.15))
        .clipShape(Capsule())
        .help(summary)
    }

    private var problemBadge: some View {
        let count = row.problemScreenshots.count
        let summary = row.problemScreenshots.compactMap { $0.screenshot.problemSummary }.first ?? "flagged by App Store Connect"
        return HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
            Text("\(count) problem\(count == 1 ? "" : "s")")
                .font(.system(size: 10, weight: .medium))
        }
        .foregroundStyle(AppColors.warningRed)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(AppColors.warningRed.opacity(0.15))
        .clipShape(Capsule())
        .help(summary)
    }

    private func badge(text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15))
            .clipShape(Capsule())
    }

    @ViewBuilder
    private var actionButton: some View {
        if row.status == .readyDirect || row.status == .readyMerge {
            Button {
                onSync()
            } label: {
                Text(row.status == .readyMerge ? "Merge…" : "Sync")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(AppColors.selectedBlue)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .disabled(editableLocked)
        }
    }

    private var countsLine: some View {
        HStack(spacing: 16) {
            ForEach(ScreenshotDisplayType.allCases, id: \.self) { device in
                let existingCount = row.existing[device]?.count ?? 0
                let incomingCount = row.incoming[device]?.count ?? 0
                if existingCount == 0 && incomingCount == 0 { EmptyView() }
                else {
                    HStack(spacing: 4) {
                        Image(systemName: device.iconName)
                            .font(.caption2)
                            .foregroundStyle(AppColors.textTertiary)
                        Text("\(device.label): current \(existingCount), incoming \(incomingCount)")
                            .font(.caption2)
                            .foregroundStyle(AppColors.textSecondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var deviceSections: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(ScreenshotDisplayType.allCases, id: \.self) { device in
                let existing = row.existing[device] ?? []
                let incoming = row.incoming[device] ?? []
                if !existing.isEmpty || !incoming.isEmpty {
                    DeviceThumbnailStrip(device: device, existing: existing, incoming: incoming)
                }
            }
        }
    }
}

// MARK: - Thumbnail Strip

private struct DeviceThumbnailStrip: View {
    let device: ScreenshotDisplayType
    let existing: [AppScreenshotResource]
    let incoming: [LocalScreenshot]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(device.label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppColors.textTertiary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 8) {
                    if !existing.isEmpty {
                        ThumbColumn(title: "Current", tint: AppColors.textSecondary) {
                            ForEach(existing) { shot in
                                RemoteThumbnail(screenshot: shot)
                            }
                        }
                    }
                    if !incoming.isEmpty {
                        ThumbColumn(title: "From folder", tint: AppColors.selectedBlue) {
                            ForEach(incoming) { shot in
                                LocalThumbnail(file: shot)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct ThumbColumn<Content: View>: View {
    let title: String
    let tint: Color
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(tint)
            HStack(alignment: .top, spacing: 6) {
                content
            }
        }
        .padding(6)
        .background(tint.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

// MARK: - Thumbnails

struct RemoteThumbnail: View {
    let screenshot: AppScreenshotResource

    private var thumbURL: URL? {
        guard let template = screenshot.attributes.imageAsset?.templateUrl else { return nil }
        let url = template
            .replacingOccurrences(of: "{w}", with: "200")
            .replacingOccurrences(of: "{h}", with: "360")
            .replacingOccurrences(of: "{f}", with: "png")
        return URL(string: url)
    }

    var body: some View {
        VStack(spacing: 2) {
            if let url = thumbURL {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let img):
                        img.resizable().aspectRatio(contentMode: .fit)
                    default:
                        placeholder
                    }
                }
                .frame(width: 60, height: 108)
                .background(AppColors.inputBg)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                placeholder
            }
            Text(screenshot.attributes.fileName ?? "—")
                .font(.system(size: 8))
                .foregroundStyle(AppColors.textTertiary)
                .lineLimit(1)
                .frame(maxWidth: 60)
        }
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(AppColors.inputBg)
            .frame(width: 60, height: 108)
            .overlay {
                Image(systemName: "photo")
                    .foregroundStyle(AppColors.textTertiary)
            }
    }
}

struct LocalThumbnail: View {
    let file: LocalScreenshot

    var body: some View {
        VStack(spacing: 2) {
            if let nsImage = NSImage(contentsOf: file.fileURL) {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 60, height: 108)
                    .background(AppColors.inputBg)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                RoundedRectangle(cornerRadius: 4)
                    .fill(AppColors.inputBg)
                    .frame(width: 60, height: 108)
                    .overlay {
                        Image(systemName: "photo")
                            .foregroundStyle(AppColors.textTertiary)
                    }
            }
            Text("#\(file.slot) \(file.fileName)")
                .font(.system(size: 8))
                .foregroundStyle(AppColors.textTertiary)
                .lineLimit(1)
                .frame(maxWidth: 60)
        }
    }
}
