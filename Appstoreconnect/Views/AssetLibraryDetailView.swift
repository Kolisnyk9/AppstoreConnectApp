import SwiftUI

struct AssetLibraryDetailView: View {
    @Bindable var viewModel: AssetLibraryViewModel
    var app: AppResource

    @State private var showSpecs = false
    /// Assets awaiting delete confirmation.
    @State private var pendingDelete: [LibraryAsset] = []

    private let inspectorWidth: CGFloat = 320

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(
                appName: app.attributes.name,
                title: "Asset Library",
                subtitle: "Every image and video uploaded for this app, including ones not yet submitted for review."
            ) {
                IconButton(systemImage: "ruler", help: "Accepted sizes and placements") { showSpecs = true }
                IconButton(systemImage: "arrow.up.right.square", help: "Open in App Store Connect") {
                    if let url = URL(string: "https://appstoreconnect.apple.com/apps/\(app.id)/distribution/asset-library") {
                        NSWorkspace.shared.open(url)
                    }
                }
                IconButton(systemImage: "arrow.clockwise", help: "Reload") {
                    Task { await viewModel.load() }
                }
                .disabled(viewModel.isLoading)
            }

            if viewModel.isLoading && viewModel.assets.isEmpty {
                ProgressView("Loading Asset Library…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let reason = viewModel.unavailableReason {
                EmptyStateView(icon: "photo.on.rectangle.angled", title: "Asset Library unavailable", message: reason) {
                    Button("Try Again") { Task { await viewModel.load() } }
                        .buttonStyle(.borderedProminent)
                }
            } else if let error = viewModel.errorMessage {
                EmptyStateView(
                    icon: "exclamationmark.triangle",
                    title: "Couldn't load the Asset Library",
                    message: error,
                    tint: AppColors.warningOrange
                ) {
                    Button("Try Again") { Task { await viewModel.load() } }
                        .buttonStyle(.borderedProminent)
                }
            } else if viewModel.assets.isEmpty {
                EmptyStateView(
                    icon: "photo.stack",
                    title: "No assets yet",
                    message: "Images and videos you upload in App Store Connect will appear here."
                )
            } else {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        filterBar
                        if viewModel.isSelecting {
                            selectionBar
                        }
                        if let warning = viewModel.videosWarning {
                            warningStrip(warning)
                        }
                        if viewModel.keptSubmittedCount > 0 {
                            keptSubmittedStrip
                        }
                        if !viewModel.deleteFailures.isEmpty {
                            deleteFailuresStrip
                        }
                        content
                    }
                    if let asset = viewModel.selectedAsset {
                        AppColors.divider.frame(width: 1)
                        AssetInspector(
                            asset: asset,
                            viewModel: viewModel,
                            onClose: { viewModel.selectedAssetID = nil },
                            onDelete: { pendingDelete = [asset] }
                        )
                        .frame(width: inspectorWidth)
                        .id(asset.id)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.windowBg)
        .task { await viewModel.loadIfNeeded() }
        .sheet(isPresented: $showSpecs) {
            AssetSpecsSheet(viewModel: viewModel)
        }
        .alert(deleteTitle, isPresented: Binding(
            get: { !pendingDelete.isEmpty },
            set: { if !$0 { pendingDelete = [] } }
        )) {
            Button("Cancel", role: .cancel) { pendingDelete = [] }
            Button("Delete", role: .destructive) {
                let targets = pendingDelete
                pendingDelete = []
                Task { await viewModel.delete(targets) }
            }
        } message: {
            Text("\(pendingDelete.count == 1 ? "It" : "They") will be removed from the app's Asset Library in App Store Connect. Apple may refuse assets that are still placed in a product page or experiment. This cannot be undone.")
        }
    }

    private var deleteTitle: String {
        if pendingDelete.count == 1, let asset = pendingDelete.first {
            return "Delete \"\(asset.name)\"?"
        }
        return "Delete \(pendingDelete.count) assets?"
    }

    // MARK: - Selection bar

    private var selectionBar: some View {
        let checkedCount = viewModel.checkedIDs.count
        return HStack(spacing: 12) {
            Button(viewModel.allShownChecked ? "Deselect All Shown" : "Select All Shown") {
                viewModel.toggleCheckAllShown()
            }
            .buttonStyle(.plain)
            .font(.caption.weight(.semibold))
            .foregroundStyle(AppColors.selectedBlue)
            .disabled(viewModel.isDeleting || viewModel.filteredAssets.isEmpty)

            if checkedCount > 0 {
                Button("Clear Selection") { viewModel.checkedIDs = [] }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppColors.textSecondary)
                    .disabled(viewModel.isDeleting)
            }

            Spacer(minLength: 8)

            if viewModel.isDeleting {
                ProgressView().controlSize(.small)
                Text("Deleting \(viewModel.deleteProgress.done) of \(viewModel.deleteProgress.total)…")
                    .font(.caption)
                    .foregroundStyle(AppColors.textSecondary)
            } else {
                Text("\(checkedCount) selected")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppColors.textSecondary)
            }

            Button(role: .destructive) {
                pendingDelete = viewModel.checkedAssets
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .controlSize(.small)
            .disabled(checkedCount == 0 || viewModel.isDeleting)

            Button("Done") { viewModel.isSelecting = false }
                .controlSize(.small)
                .disabled(viewModel.isDeleting)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .background(AppColors.selectedBlue.opacity(0.08))
        .overlay(alignment: .bottom) { AppColors.divider.frame(height: 1) }
    }

    /// Not an error: Apple keeps every asset that was sent to App Review, so these were left alone.
    private var keptSubmittedStrip: some View {
        let count = viewModel.keptSubmittedCount
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(AppColors.selectedBlue)
            Text("\(count) asset\(count == 1 ? " was" : "s were") kept: Apple doesn't allow deleting assets that were sent to App Review (Approved, In Review or Archived).")
                .font(.caption)
                .foregroundStyle(AppColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button { viewModel.dismissDeleteFailures() } label: {
                Image(systemName: "xmark")
                    .font(.caption.bold())
                    .foregroundStyle(AppColors.textTertiary)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .background(AppColors.selectedBlue.opacity(0.08))
    }

    private var deleteFailuresStrip: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(AppColors.warningRed)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(viewModel.deleteFailures.count) asset\(viewModel.deleteFailures.count == 1 ? "" : "s") couldn't be deleted")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppColors.textPrimary)
                ForEach(viewModel.deleteFailures.prefix(5), id: \.self) { failure in
                    Text(failure)
                        .font(.caption)
                        .foregroundStyle(AppColors.textSecondary)
                        .lineLimit(2)
                }
                if viewModel.deleteFailures.count > 5 {
                    Text("…and \(viewModel.deleteFailures.count - 5) more")
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                }
            }
            Spacer()
            Button { viewModel.dismissDeleteFailures() } label: {
                Image(systemName: "xmark")
                    .font(.caption.bold())
                    .foregroundStyle(AppColors.textTertiary)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .background(AppColors.warningRed.opacity(0.08))
    }

    // MARK: - Filter bar

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SearchField(text: $viewModel.searchText, prompt: "Search by file name, size or device")
                sortMenu
                IconButton(systemImage: "checkmark.circle", help: "Select assets to delete", isActive: viewModel.isSelecting) {
                    viewModel.isSelecting.toggle()
                }
                .disabled(viewModel.isDeleting)
                IconButton(systemImage: "square.grid.2x2", help: "Grid", isActive: viewModel.layout == .grid) {
                    viewModel.layout = .grid
                }
                IconButton(systemImage: "list.bullet", help: "List", isActive: viewModel.layout == .list) {
                    viewModel.layout = .list
                }
            }

            HStack(spacing: 6) {
                FilterChip(label: "All", count: viewModel.count(usage: nil), isSelected: viewModel.usageFilter == nil) {
                    viewModel.usageFilter = nil
                }
                ForEach(viewModel.presentUsages) { usage in
                    FilterChip(
                        label: usage.label,
                        icon: usage.icon,
                        count: viewModel.count(usage: usage),
                        isSelected: viewModel.usageFilter == usage
                    ) {
                        viewModel.usageFilter = viewModel.usageFilter == usage ? nil : usage
                    }
                }
                Spacer(minLength: 0)
            }

            if let usage = viewModel.usageFilter, usage.hasDeviceSizes {
                deviceRow(for: usage)
            }

            HStack(spacing: 6) {
                ForEach(viewModel.presentStatuses) { status in
                    FilterChip(
                        label: status.label,
                        count: viewModel.count(status: status),
                        isSelected: viewModel.statusFilter == status
                    ) {
                        viewModel.statusFilter = viewModel.statusFilter == status ? nil : status
                    }
                    .help(status.explanation)
                }
                StatusLegendButton(statuses: viewModel.presentStatuses)

                Spacer(minLength: 8)
                Text("\(viewModel.filteredAssets.count) shown")
                    .font(.caption)
                    .foregroundStyle(AppColors.textTertiary)
                if viewModel.hasActiveFilters {
                    Button("Clear") { viewModel.clearFilters() }
                        .buttonStyle(.plain)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppColors.selectedBlue)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { AppColors.divider.frame(height: 1) }
    }

    /// Device sizes for screenshots / previews, each a checkmark toggle. Nothing ticked = all sizes.
    private func deviceRow(for usage: AssetUsage) -> some View {
        let devices = viewModel.presentDevices(for: usage)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("SIZES")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(AppColors.textTertiary)
                ForEach(devices) { device in
                    let isOn = viewModel.deviceFilter.contains(device)
                    Button {
                        viewModel.toggleDevice(device, in: usage)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isOn ? "checkmark.square.fill" : "square")
                                .font(.caption)
                            Image(systemName: device.icon)
                                .font(.caption2)
                            Text(device.label)
                                .font(.caption.weight(.semibold))
                            Text("\(viewModel.count(device: device, usage: usage))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(isOn ? AppColors.selectedBlue : AppColors.textTertiary)
                        }
                        .foregroundStyle(isOn ? AppColors.selectedBlue : AppColors.textSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(isOn ? AppColors.selectedBlue.opacity(0.15) : AppColors.inputBg)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
                if !viewModel.deviceFilter.isEmpty {
                    Button("All sizes") { viewModel.deviceFilter = [] }
                        .buttonStyle(.plain)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppColors.selectedBlue)
                }
            }
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort", selection: $viewModel.sortOrder) {
                ForEach(AssetSortOrder.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.arrow.down")
                Text(viewModel.sortOrder.label)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(AppColors.textSecondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(AppColors.inputBg)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func warningStrip(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(AppColors.warningOrange)
            Text(text)
                .font(.caption)
                .foregroundStyle(AppColors.textSecondary)
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .background(AppColors.warningOrange.opacity(0.08))
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        let items = viewModel.filteredAssets
        if items.isEmpty {
            EmptyStateView(icon: "line.3.horizontal.decrease.circle", title: "No assets match these filters") {
                Button("Clear filters") { viewModel.clearFilters() }
                    .buttonStyle(.plain)
                    .foregroundStyle(AppColors.selectedBlue)
            }
        } else if viewModel.layout == .grid {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 230), spacing: 14)], spacing: 14) {
                    ForEach(items) { asset in
                        Button { toggleSelection(asset) } label: {
                            AssetGridCard(asset: asset, isSelected: viewModel.selectedAssetID == asset.id, isChecked: checkState(asset))
                        }
                        .buttonStyle(.plain)
                        .contextMenu { assetContextMenu(asset) }
                    }
                }
                .padding(24)
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        ForEach(items) { asset in
                            Button { toggleSelection(asset) } label: {
                                AssetListRow(asset: asset, isSelected: viewModel.selectedAssetID == asset.id, isChecked: checkState(asset))
                            }
                            .buttonStyle(.plain)
                            .contextMenu { assetContextMenu(asset) }
                            AppColors.divider.frame(height: 1)
                        }
                    } header: {
                        AssetListHeader(showsCheckbox: viewModel.isSelecting)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
    }

    /// Right-click delete. When the asset is one of several checked, offers to delete them all.
    @ViewBuilder
    private func assetContextMenu(_ asset: LibraryAsset) -> some View {
        if asset.canDelete {
            let checked = viewModel.checkedAssets
            if viewModel.isSelecting, checked.count > 1, viewModel.checkedIDs.contains(asset.id) {
                Button(role: .destructive) { pendingDelete = checked } label: {
                    Label("Delete \(checked.count) Selected Assets", systemImage: "trash")
                }
                .disabled(viewModel.isDeleting)
            }
            Button(role: .destructive) { pendingDelete = [asset] } label: {
                Label("Delete from Library", systemImage: "trash")
            }
            .disabled(viewModel.isDeleting)
        } else {
            Text("Sent to App Review — can't be deleted")
        }
    }

    /// In select mode a click checks/unchecks; otherwise it opens the inspector.
    private func toggleSelection(_ asset: LibraryAsset) {
        if viewModel.isSelecting, asset.canDelete {
            guard !viewModel.isDeleting else { return }
            viewModel.toggleChecked(asset)
        } else {
            // Submitted assets can't be checked; clicking one shows why in the inspector.
            viewModel.selectedAssetID = viewModel.selectedAssetID == asset.id ? nil : asset.id
        }
    }

    /// nil outside select mode and for assets Apple won't delete, so those cards don't draw a checkbox.
    private func checkState(_ asset: LibraryAsset) -> Bool? {
        viewModel.isSelecting && asset.canDelete ? viewModel.checkedIDs.contains(asset.id) : nil
    }
}

// MARK: - Shared bits

extension AssetStatus {
    var color: Color {
        switch self {
        case .approved: return AppColors.activeGreen
        case .inReview: return AppColors.selectedBlue
        case .notSubmitted: return AppColors.warningOrange
        case .processing: return AppColors.textSecondary
        case .rejected: return AppColors.warningRed
        case .archived: return AppColors.textTertiary
        case .other: return AppColors.textTertiary
        }
    }

    var icon: String? {
        switch self {
        case .approved: return "checkmark"
        case .rejected: return "xmark"
        case .archived: return "archivebox"
        default: return nil
        }
    }
}

// MARK: - Status explanations

/// One status with its meaning and next step — shared by the legend and the per-asset popover.
struct StatusExplanationRow: View {
    let status: AssetStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            StatusBadge(label: status.label, color: status.color, icon: status.icon)
            Text(status.explanation)
                .font(.callout)
                .foregroundStyle(AppColors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let next = status.nextStep {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.caption2)
                        .foregroundStyle(AppColors.selectedBlue)
                    Text(next)
                        .font(.caption)
                        .foregroundStyle(AppColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// ⓘ next to a single asset's status.
private struct StatusInfoButton: View {
    let status: AssetStatus
    @State private var isPresented = false

    var body: some View {
        Button { isPresented.toggle() } label: {
            Image(systemName: "info.circle")
                .font(.caption)
                .foregroundStyle(AppColors.textTertiary)
        }
        .buttonStyle(.plain)
        .help("What does \"\(status.label)\" mean?")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            StatusExplanationRow(status: status)
                .padding(16)
                .frame(width: 300)
        }
    }
}

/// ⓘ in the filter bar: every status in this library, explained.
private struct StatusLegendButton: View {
    let statuses: [AssetStatus]
    @State private var isPresented = false

    var body: some View {
        Button { isPresented.toggle() } label: {
            Image(systemName: "info.circle")
                .font(.callout)
                .foregroundStyle(AppColors.textTertiary)
        }
        .buttonStyle(.plain)
        .help("What do these statuses mean?")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Asset statuses")
                        .font(.headline)
                        .foregroundStyle(AppColors.textPrimary)
                    ForEach(statuses.isEmpty ? AssetStatus.allCases : statuses) { status in
                        StatusExplanationRow(status: status)
                        if status != (statuses.isEmpty ? AssetStatus.allCases : statuses).last {
                            AppColors.divider.frame(height: 1)
                        }
                    }
                }
                .padding(16)
            }
            .frame(width: 360)
            .frame(maxHeight: 520)
        }
    }
}

private enum AssetFormat {
    static let date: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f
    }()

    static func bytes(_ count: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
    }
}

private struct AssetThumbnail: View {
    let asset: LibraryAsset
    var maxSide: Int = 300

    var body: some View {
        ZStack {
            AppColors.inputBg
            if let url = asset.thumbnailURL(maxSide: maxSide) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().aspectRatio(contentMode: .fit)
                    case .failure:
                        placeholder
                    default:
                        ProgressView().controlSize(.small)
                    }
                }
            } else {
                placeholder
            }
        }
        .overlay(alignment: .bottomLeading) {
            if asset.kind == .video {
                Image(systemName: "play.fill")
                    .font(.caption2)
                    .foregroundStyle(.white)
                    .padding(5)
                    .background(.black.opacity(0.6))
                    .clipShape(Circle())
                    .padding(6)
            }
        }
    }

    private var placeholder: some View {
        Image(systemName: asset.kind.icon)
            .font(.title2)
            .foregroundStyle(AppColors.textTertiary)
    }
}

// MARK: - Grid card

/// Checkbox drawn on cards and rows in select mode.
private struct AssetCheckbox: View {
    let isChecked: Bool

    var body: some View {
        Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .symbolRenderingMode(.palette)
            .foregroundStyle(isChecked ? Color.white : AppColors.textTertiary, isChecked ? AppColors.selectedBlue : Color.clear)
            .background(Circle().fill(isChecked ? Color.clear : AppColors.cardBg.opacity(0.85)))
    }
}

private struct AssetGridCard: View {
    let asset: LibraryAsset
    let isSelected: Bool
    /// nil outside select mode.
    var isChecked: Bool?

    private var highlighted: Bool { isChecked ?? isSelected }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AssetThumbnail(asset: asset)
                .frame(height: 150)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .topTrailing) {
                    if let isChecked {
                        AssetCheckbox(isChecked: isChecked).padding(6)
                    }
                }

            Text(asset.name)
                .font(.callout.weight(.semibold))
                .foregroundStyle(AppColors.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)

            HStack(spacing: 6) {
                if let device = asset.deviceClass, device != .unknown {
                    Label(device.label, systemImage: device.icon)
                        .font(.caption2)
                        .foregroundStyle(AppColors.textTertiary)
                        .lineLimit(1)
                } else if asset.usage != .screenshot && asset.usage != .appPreview && asset.usage != .other {
                    Label(asset.usage.label, systemImage: asset.usage.icon)
                        .font(.caption2)
                        .foregroundStyle(AppColors.textTertiary)
                        .lineLimit(1)
                } else if let dims = asset.dimensionsText {
                    Text(dims)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppColors.textTertiary)
                }
                Spacer(minLength: 4)
                StatusBadge(label: asset.status.label, color: asset.status.color, icon: asset.status.icon)
            }
        }
        .padding(10)
        .background(highlighted ? AppColors.selectedBlue.opacity(0.15) : AppColors.cardBg)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(highlighted ? AppColors.selectedBlue : Color.clear, lineWidth: 1.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
    }
}

// MARK: - List row

private struct AssetListHeader: View {
    var showsCheckbox = false

    var body: some View {
        HStack(spacing: 12) {
            Text("ASSET").frame(maxWidth: .infinity, alignment: .leading)
            Text("SIZE").frame(width: 110, alignment: .leading)
            Text("USED FOR").frame(width: 170, alignment: .leading)
            Text("ADDED").frame(width: 100, alignment: .leading)
            Text("STATUS").frame(width: 120, alignment: .leading)
        }
        .font(.caption2.bold())
        .foregroundStyle(AppColors.textTertiary)
        .padding(.leading, showsCheckbox ? 108 : 72)
        .padding(.vertical, 10)
        .background(AppColors.windowBg)
    }
}

private struct AssetListRow: View {
    let asset: LibraryAsset
    let isSelected: Bool
    /// nil outside select mode.
    var isChecked: Bool?

    var body: some View {
        HStack(spacing: 12) {
            if let isChecked {
                AssetCheckbox(isChecked: isChecked)
                    .frame(width: 24)
            }
            AssetThumbnail(asset: asset, maxSide: 120)
                .frame(width: 60, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 6))

            HStack(spacing: 6) {
                Image(systemName: asset.kind.icon)
                    .font(.caption)
                    .foregroundStyle(AppColors.textTertiary)
                Text(asset.name)
                    .font(.callout)
                    .foregroundStyle(AppColors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(asset.dimensionsText ?? "—")
                .font(.caption.monospacedDigit())
                .foregroundStyle(AppColors.textSecondary)
                .frame(width: 110, alignment: .leading)

            Text(asset.deviceClass.map { "\(asset.usage.label) · \($0.label)" } ?? asset.usage.label)
                .font(.caption)
                .foregroundStyle(AppColors.textSecondary)
                .lineLimit(2)
                .frame(width: 170, alignment: .leading)

            Text(asset.createdDate.map { AssetFormat.date.string(from: $0) } ?? "—")
                .font(.caption)
                .foregroundStyle(AppColors.textSecondary)
                .frame(width: 100, alignment: .leading)

            StatusBadge(label: asset.status.label, color: asset.status.color, icon: asset.status.icon)
                .frame(width: 120, alignment: .leading)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .background((isChecked ?? isSelected) ? AppColors.selectedBlue.opacity(0.15) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }
}

// MARK: - Inspector

private struct AssetInspector: View {
    let asset: LibraryAsset
    @Bindable var viewModel: AssetLibraryViewModel
    let onClose: () -> Void
    let onDelete: () -> Void

    @State private var showRaw = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("DETAILS")
                        .font(.caption.bold())
                        .foregroundStyle(AppColors.textTertiary)
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.caption.bold())
                            .foregroundStyle(AppColors.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .help("Close")
                }

                AssetThumbnail(asset: asset, maxSide: 640)
                    .frame(maxWidth: .infinity)
                    .frame(height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 6) {
                    Text(asset.name)
                        .font(.headline)
                        .foregroundStyle(AppColors.textPrimary)
                        .textSelection(.enabled)
                    HStack(spacing: 6) {
                        StatusBadge(label: asset.status.label, color: asset.status.color, icon: asset.status.icon)
                        StatusInfoButton(status: asset.status)
                    }
                    Text(asset.status.explanation)
                        .font(.caption)
                        .foregroundStyle(AppColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(spacing: 8) {
                    detailRow("Type", asset.kind == .image ? "Image" : "Video")
                    detailRow("Used for", asset.usage.label)
                    if let device = asset.deviceClass { detailRow("Device", device.label) }
                    if let dims = asset.dimensionsText { detailRow("Dimensions", dims) }
                    if let size = asset.fileSize { detailRow("File size", AssetFormat.bytes(size)) }
                    if let date = asset.createdDate { detailRow("Added", AssetFormat.date.string(from: date)) }
                    if let category = asset.category { detailRow("Category", AssetLibraryText.humanize(category)) }
                    if let raw = asset.rawState { detailRow("State", raw) }
                    detailRow("ID", asset.id, copyable: true)
                }
                .cardStyle(padding: 12)

                placementsSection

                Button(role: .destructive, action: onDelete) {
                    Label("Delete from Library", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.regular)
                .disabled(viewModel.isDeleting || !asset.canDelete)

                if !asset.canDelete {
                    Text("This asset was sent to App Review, so Apple keeps it and it can't be deleted.")
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                DisclosureGroup(isExpanded: $showRaw) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(asset.attributes.keys.sorted(), id: \.self) { key in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(key)
                                    .font(.caption2.bold())
                                    .foregroundStyle(AppColors.textTertiary)
                                Text(asset.attributes[key]?.displayText ?? "—")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(AppColors.textSecondary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Text("All attributes")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppColors.textSecondary)
                }
            }
            .padding(16)
        }
        .background(AppColors.sidebarBg)
        .task { await viewModel.loadPlacementsIfNeeded(for: asset) }
    }

    @ViewBuilder
    private var placementsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("USED IN")
                .font(.caption.bold())
                .foregroundStyle(AppColors.textTertiary)

            if let items = viewModel.placements[asset.id] {
                if items.isEmpty {
                    Text("Not placed anywhere yet.")
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                } else {
                    ForEach(items) { placement in
                        HStack(spacing: 8) {
                            Image(systemName: "rectangle.on.rectangle")
                                .font(.caption)
                                .foregroundStyle(AppColors.selectedBlue)
                            Text(placementLabel(placement))
                                .font(.caption)
                                .foregroundStyle(AppColors.textSecondary)
                            Spacer()
                        }
                    }
                }
            } else if let error = viewModel.placementErrors[asset.id] {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(AppColors.textTertiary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }

    private func placementLabel(_ placement: LooseResource) -> String {
        let type = placement.attr("placementType")?.string.map(AssetLibraryText.humanize) ?? "Placement"
        let locale = placement.attr("locale")?.string.map { " · \(LocaleHelper.displayName(for: $0))" } ?? ""
        return type + locale
    }

    private func detailRow(_ label: String, _ value: String, copyable: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.caption)
                .foregroundStyle(AppColors.textTertiary)
            Spacer(minLength: 8)
            Text(value)
                .font(.caption.monospacedDigit())
                .foregroundStyle(AppColors.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            if copyable {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(value, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption2)
                        .foregroundStyle(AppColors.textTertiary)
                }
                .buttonStyle(.plain)
                .help("Copy")
            }
        }
    }
}

// MARK: - Specs sheet

private struct AssetSpecsSheet: View {
    @Bindable var viewModel: AssetLibraryViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Accepted sizes & placements")
                        .font(.title3.bold())
                        .foregroundStyle(AppColors.textPrimary)
                    Text("Live reference data from Apple.")
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)
            AppColors.divider.frame(height: 1)

            if viewModel.isLoadingSpecs {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = viewModel.specsError {
                EmptyStateView(icon: "exclamationmark.triangle", title: "Couldn't load specs", message: error, tint: AppColors.warningOrange)
            } else if viewModel.specs.isEmpty {
                EmptyStateView(icon: "ruler", title: "No specs returned")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        ForEach(AssetMediaKind.allCases) { kind in
                            let specs = viewModel.specs.filter { $0.kind == kind }
                            if !specs.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    Label(kind.label, systemImage: kind.icon)
                                        .font(.callout.bold())
                                        .foregroundStyle(AppColors.textPrimary)
                                    ForEach(specs) { spec in
                                        specRow(spec)
                                    }
                                }
                            }
                        }
                    }
                    .padding(20)
                }
            }
        }
        .frame(width: 560, height: 520)
        .background(AppColors.windowBg)
        .task { await viewModel.loadSpecsIfNeeded() }
    }

    private func specRow(_ spec: AssetSpec) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(spec.dimensions)
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .foregroundStyle(AppColors.textPrimary)
                Text("Aspect \(spec.aspectRatio)")
                    .font(.caption2)
                    .foregroundStyle(AppColors.textTertiary)
            }
            .frame(width: 170, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(spec.placements, id: \.self) { placement in
                    Text(AssetLibraryText.humanize(placement))
                        .font(.caption)
                        .foregroundStyle(AppColors.textSecondary)
                }
            }
            Spacer()
        }
        .cardStyle(padding: 12)
    }
}
