import SwiftUI
import ImageIO

/// Header & Search Results: one screen, two placements, switched like App Store Connect's tabs.
struct ProductPageHeaderDetailView: View {
    var headerVM: ProductPageHeaderViewModel
    var searchVM: ProductPageHeaderViewModel
    var app: AppResource
    var editorVM: LocalizationEditorViewModel
    var onOpenGuide: () -> Void

    @Binding var placement: CreativePlacement
    @State private var confirmReplace = false

    private var viewModel: ProductPageHeaderViewModel {
        placement == .header ? headerVM : searchVM
    }

    private var isEditable: Bool {
        editorVM.selectedVersion == nil || editorVM.selectedVersion?.id == editorVM.editableVersion?.id
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(
                appName: app.attributes.name,
                title: "Header & Search Results",
                subtitle: "Creative assets for iOS 27 and iPadOS 27, one per language. \(placement.summary)"
            ) {
                Picker("Placement", selection: $placement) {
                    ForEach(CreativePlacement.allCases) { item in
                        Label(item.title, systemImage: item.icon).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(headerVM.isUploading || searchVM.isUploading)
                IconButton(systemImage: "questionmark.circle", help: "Folder layout and specs", action: onOpenGuide)
                IconButton(systemImage: "arrow.clockwise", help: "Reload what's on App Store Connect") {
                    Task { await viewModel.loadExisting() }
                }
                .disabled(viewModel.isLoadingExisting || viewModel.isUploading)
            }

            if !isEditable {
                strip(
                    icon: "lock.fill",
                    color: AppColors.warningOrange,
                    text: "This version is read-only. Pick the version in Prepare for Submission from the sidebar to change creative assets."
                )
            }

            folderBar

            if let error = viewModel.errorMessage {
                strip(icon: "exclamationmark.triangle.fill", color: AppColors.warningRed, text: error)
            } else if let success = viewModel.successMessage {
                strip(icon: "checkmark.circle.fill", color: AppColors.activeGreen, text: success)
            }

            if !viewModel.unmatchedFolders.isEmpty {
                strip(
                    icon: "questionmark.folder",
                    color: AppColors.textSecondary,
                    text: "Not on this version, so skipped: \(viewModel.unmatchedFolders.joined(separator: ", ")). Add those languages in Text & Localizations first."
                )
            }

            if viewModel.rows.isEmpty {
                ProgressView("Loading languages…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(viewModel.rows) { row in
                            HeaderRowView(row: row, placement: placement, canEdit: isEditable && !viewModel.isUploading) {
                                Task { await viewModel.removeHeader(from: row) }
                            }
                        }
                    }
                    .padding(24)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.windowBg)
        .onAppear { syncEditable() }
        .onChange(of: isEditable) { syncEditable() }
        .onChange(of: placement) {
            if !viewModel.hasLoadedExisting { Task { await viewModel.loadExisting() } }
        }
        .confirmationDialog(
            "Replace the \(placement.title.lowercased()) asset on \(viewModel.replaceCount) language\(viewModel.replaceCount == 1 ? "" : "s")?",
            isPresented: $confirmReplace,
            titleVisibility: .visible
        ) {
            Button("Upload and Replace") { Task { await viewModel.uploadAll(onlyEmpty: false) } }
            Button("Only Languages Without One") { Task { await viewModel.uploadAll(onlyEmpty: true) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Those languages already have a \(placement.title.lowercased()) asset on this version. The new one is attached first, then the old one is detached. The old file stays in the Asset Library.")
        }
    }

    private func syncEditable() {
        headerVM.isVersionEditable = isEditable
        searchVM.isVersionEditable = isEditable
    }

    // MARK: - Folder bar

    private var folderBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                        .foregroundStyle(AppColors.textTertiary)
                    Text(viewModel.folderURL?.path ?? "No folder chosen — one subfolder per language, each with \(placement.fileStem).mp4 or \(placement.fileStem).png")
                        .font(.callout)
                        .foregroundStyle(viewModel.folderURL == nil ? AppColors.textTertiary : AppColors.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.head)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(AppColors.inputBg)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                Button("Browse…") { viewModel.pickFolder() }
                    .disabled(viewModel.isUploading)
                if viewModel.folderURL != nil {
                    IconButton(systemImage: "arrow.triangle.2.circlepath", help: "Scan the folder again") { viewModel.rescan() }
                        .disabled(viewModel.isUploading || viewModel.isScanning)
                }
            }

            HStack(spacing: 8) {
                stat("\(viewModel.rows.count)", "languages")
                stat("\(viewModel.withHeaderCount)", "have one")
                stat("\(viewModel.readyRows.count)", "ready to upload")
                if viewModel.warningCount > 0 {
                    StatusBadge(label: "\(viewModel.warningCount) spec warnings", color: AppColors.warningOrange, icon: "exclamationmark")
                }
                if viewModel.isScanning || viewModel.isLoadingExisting {
                    ProgressView().controlSize(.small)
                    Text(viewModel.isScanning ? "Checking files and finding poster frames…" : "Reading current headers…")
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                }
                Spacer()
                if viewModel.isUploading {
                    ProgressView().controlSize(.small)
                    Text("Uploading…")
                        .font(.caption)
                        .foregroundStyle(AppColors.textSecondary)
                } else {
                    Button {
                        if viewModel.replaceCount > 0 {
                            confirmReplace = true
                        } else {
                            Task { await viewModel.uploadAll(onlyEmpty: false) }
                        }
                    } label: {
                        Label(uploadLabel, systemImage: "icloud.and.arrow.up")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.readyRows.isEmpty || !isEditable || viewModel.isScanning || viewModel.isLoadingExisting)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { AppColors.divider.frame(height: 1) }
    }

    private var uploadLabel: String {
        let langs = viewModel.readyRows.count
        let files = viewModel.uniqueUploadCount
        if langs == 0 { return "Upload" }
        return files < langs
            ? "Upload \(files) files to \(langs) languages"
            : "Upload to \(langs) language\(langs == 1 ? "" : "s")"
    }

    private func stat(_ value: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(value)
                .font(.callout.weight(.semibold).monospacedDigit())
                .foregroundStyle(AppColors.textPrimary)
            Text(label)
                .font(.caption)
                .foregroundStyle(AppColors.textTertiary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(AppColors.cardBg)
        .clipShape(Capsule())
    }

    private func strip(icon: String, color: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).foregroundStyle(color)
            Text(text)
                .font(.caption)
                .foregroundStyle(AppColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .background(color.opacity(0.08))
    }
}

// MARK: - Row

private struct HeaderRowView: View {
    let row: HeaderLocaleRow
    let placement: CreativePlacement
    let canEdit: Bool
    let onRemove: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(LocaleHelper.flagEmoji(for: row.locale))
                    Text(LocaleHelper.displayName(for: row.locale))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(AppColors.textPrimary)
                        .lineLimit(1)
                }
                Text(row.locale)
                    .font(.caption2.monospaced())
                    .foregroundStyle(AppColors.textTertiary)
                statusBadge
            }
            .frame(width: 190, alignment: .leading)

            side(title: "ON APP STORE CONNECT") {
                if let existing = row.existing {
                    HStack(spacing: 10) {
                        RemoteThumb(url: existing.thumbnailURL, kind: existing.kind, size: placement.thumbSize)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(existing.fileName ?? (existing.kind == .video ? "Video" : "Image"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppColors.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(AssetStatus(rawState: existing.mediaState).label + (existing.placementState.map { " · \(Self.placementLabel($0))" } ?? ""))
                                .font(.caption2)
                                .foregroundStyle(AppColors.textTertiary)
                                .lineLimit(2)
                        }
                    }
                } else {
                    Text(row.isExistingKnown ? "Nothing placed" : "Not read yet")
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                }
            }

            Image(systemName: "arrow.right")
                .font(.caption)
                .foregroundStyle(row.isReady ? AppColors.selectedBlue : AppColors.textTertiary.opacity(0.4))

            side(title: "FROM FOLDER") {
                if let local = row.local {
                    HStack(spacing: 10) {
                        LocalThumb(url: local.posterURL ?? (local.kind == .image ? local.fileURL : nil), kind: local.kind, size: placement.thumbSize)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(row.local?.folderName ?? "")/\(local.fileName)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppColors.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(local.summary)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(AppColors.textTertiary)
                            if let tc = local.posterTimeCode {
                                Text("Poster frame \(tc)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(AppColors.selectedBlue)
                                    .help("Matched \(placement.fileStem)_poster to this frame of the video")
                            }
                            ForEach(local.validationWarnings, id: \.self) { warning in
                                Label(warning, systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(AppColors.warningOrange)
                            }
                        }
                    }
                } else {
                    Text("No \(placement.fileStem).* in folder")
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                }
            }

            Menu {
                Button("Remove \(placement.title) Asset from This Language", role: .destructive, action: onRemove)
                    .disabled(row.existing == nil || !canEdit)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(AppColors.textTertiary)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(12)
        .background(AppColors.cardBg)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(borderColor, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var borderColor: Color {
        switch row.status {
        case .failed: return AppColors.warningRed.opacity(0.6)
        case .placed: return AppColors.activeGreen.opacity(0.5)
        default: return .clear
        }
    }

    private func side<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(AppColors.textTertiary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch row.status {
        case .idle: EmptyView()
        case .noLocal: StatusBadge(label: "no file", color: AppColors.textTertiary)
        case .currentUnknown:
            StatusBadge(label: "current unknown", color: AppColors.textTertiary)
                .help("What this language has on App Store Connect hasn't been read yet. Reload if this doesn't go away.")
        case .readyNew: StatusBadge(label: "ready — new", color: AppColors.selectedBlue)
        case .readyReplace: StatusBadge(label: "will replace", color: AppColors.warningOrange)
        case .working(let step): StatusBadge(label: step, color: AppColors.selectedBlue)
        case .placed: StatusBadge(label: "placed", color: AppColors.activeGreen, icon: "checkmark")
        case .failed(let message):
            StatusBadge(label: "failed", color: AppColors.warningRed, icon: "xmark")
                .help(message)
            Text(message)
                .font(.caption2)
                .foregroundStyle(AppColors.warningRed)
                .lineLimit(3)
        }
    }

    static func placementLabel(_ raw: String) -> String {
        switch raw {
        case "ASSET_PROCESSING": return "processing"
        case "FAILED": return "failed"
        case "PARENT_PREPARE_FOR_SUBMISSION": return "ships with next submission"
        case "PARENT_READY_FOR_REVIEW", "PARENT_WAITING_FOR_REVIEW": return "waiting for review"
        case "PARENT_IN_REVIEW": return "in review"
        case "PARENT_APPROVED": return "live"
        default: return AssetLibraryText.humanize(raw).lowercased()
        }
    }
}

// MARK: - Thumbnails

private extension CreativePlacement {
    /// 21:9 for the header, 3:2 for search results.
    var thumbSize: CGSize { self == .header ? CGSize(width: 140, height: 60) : CGSize(width: 96, height: 64) }
}

private struct RemoteThumb: View {
    let url: URL?
    let kind: HeaderMediaKind
    let size: CGSize

    var body: some View {
        ZStack {
            AppColors.inputBg
            if let url {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image.resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: kind == .video ? "video" : "photo").foregroundStyle(AppColors.textTertiary)
                    }
                }
            } else {
                Image(systemName: kind == .video ? "video" : "photo").foregroundStyle(AppColors.textTertiary)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

private struct LocalThumb: View {
    let url: URL?
    let kind: HeaderMediaKind
    let size: CGSize
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            AppColors.inputBg
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: kind == .video ? "video" : "photo").foregroundStyle(AppColors.textTertiary)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(alignment: .bottomLeading) {
            if kind == .video {
                Image(systemName: "play.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(.white)
                    .padding(4)
                    .background(.black.opacity(0.6))
                    .clipShape(Circle())
                    .padding(4)
            }
        }
        .task(id: url) {
            guard let url else { image = nil; return }
            image = await Task.detached(priority: .utility) { () -> NSImage? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                          kCGImageSourceCreateThumbnailFromImageAlways: true,
                          kCGImageSourceThumbnailMaxPixelSize: 320,
                      ] as CFDictionary) else { return nil }
                return NSImage(cgImage: cg, size: .zero)
            }.value
        }
    }
}
