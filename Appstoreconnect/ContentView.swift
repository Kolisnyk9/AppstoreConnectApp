import SwiftUI
import UniformTypeIdentifiers

/// Sidebar groups, mirroring App Store Connect's section headings.
enum SectionGroup: String, CaseIterable, Identifiable {
    case metadata = "Metadata"
    case media = "Media"
    case feedback = "Feedback"
    case growth = "Growth"
    case release = "Release"
    var id: String { rawValue }
}

enum EditorTab: String, CaseIterable, Identifiable {
    case text, screenshots, previews, header, assets, reviews, aso, release
    var id: String { rawValue }
    var label: String {
        switch self {
        case .text: return "Text & Localizations"
        case .screenshots: return "Screenshots"
        case .previews: return "App Previews"
        case .header: return "Header & Search"
        case .assets: return "Asset Library"
        case .reviews: return "Ratings & Reviews"
        case .aso: return "ASO"
        case .release: return "Check & Submit"
        }
    }
    var icon: String {
        switch self {
        case .text: return "text.alignleft"
        case .screenshots: return "photo.stack"
        case .previews: return "film.stack"
        case .header: return "rectangle.inset.topleft.filled"
        case .assets: return "photo.on.rectangle.angled"
        case .reviews: return "star.bubble"
        case .aso: return "chart.line.uptrend.xyaxis"
        case .release: return "paperplane"
        }
    }
    var group: SectionGroup {
        switch self {
        case .text: return .metadata
        case .screenshots, .previews, .header, .assets: return .media
        case .reviews: return .feedback
        case .aso: return .growth
        case .release: return .release
        }
    }
    var isNew: Bool { self == .assets || self == .header || self == .release }
    /// ⌘1…⌘8 in sidebar order.
    var shortcut: KeyEquivalent {
        KeyEquivalent(Character(String((EditorTab.allCases.firstIndex(of: self) ?? 0) + 1)))
    }
}

/// Anything that replaces what's in the editor, and so would drop unsaved edits.
private enum SwitchTarget {
    case app(AppResource)
    case version(AppStoreVersionResource)
    case platform(AppPlatform)
    case profile(Profile)
}

struct ContentView: View {
    @State private var profileVM = ProfileViewModel()
    @State private var appVM: AppSelectionViewModel?
    @State private var editorVM: LocalizationEditorViewModel?
    @State private var screenshotsVM: ScreenshotsViewModel?
    @State private var previewsVM: AppPreviewsViewModel?
    @State private var reviewsVM: ReviewsViewModel?
    @State private var asoVM: ASOViewModel?
    @State private var asoOptimizerVM: ASOOptimizerViewModel?
    @State private var assetsVM: AssetLibraryViewModel?
    @State private var releaseVM: ReleaseViewModel?
    @State private var headerVM: ProductPageHeaderViewModel?
    @State private var searchAssetVM: ProductPageHeaderViewModel?
    @State private var creativePlacement: CreativePlacement = .header
    @State private var showAppSwitcher = false
    @State private var appSearch = ""
    @State private var showGuide = false
    @State private var guideTopic: GuideTopic = .gettingStarted
    @State private var editorTab: EditorTab = .text
    @State private var selectedApp: AppResource?
    /// Where the user asked to go while there are unsaved edits, held until they confirm.
    @State private var pendingSwitch: SwitchTarget?
    @State private var showCreateProfile = false
    @State private var sidebarWidth: CGFloat = 240
    @State private var dragStartWidth: CGFloat?
    @State private var favoriteAppIDs: [String] = []
    @State private var draggingAppID: String?
    @State private var isEditingProfileName = false
    @State private var editingProfileName = ""
    @State private var showDeleteConfirmation = false
    @State private var showSettings = false
    @State private var showNewVersion = false

    private let minSidebarWidth: CGFloat = 180
    private let maxSidebarWidth: CGFloat = 400

    private var favoriteApps: [AppResource] {
        guard let appVM else { return [] }
        return favoriteAppIDs.compactMap { id in appVM.apps.first { $0.id == id } }
    }

    private var nonFavoriteApps: [AppResource] {
        guard let appVM else { return [] }
        return appVM.apps.filter { !favoriteAppIDs.contains($0.id) }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            resizableDivider
            mainContent
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if let profile = profileVM.selectedProfile {
                switchProfile(profile)
            }
        }
        .onChange(of: favoriteAppIDs) {
            saveFavorites()
        }
        .onReceive(NotificationCenter.default.publisher(for: .openGuide)) { note in
            guideTopic = (note.object as? GuideTopic) ?? .gettingStarted
            showGuide = true
        }
        .alert(
            "Discard unsaved changes?",
            isPresented: Binding(
                get: { pendingSwitch != nil },
                set: { if !$0 { pendingSwitch = nil } }
            ),
            presenting: pendingSwitch
        ) { target in
            Button("Discard Changes", role: .destructive) { performSwitch(target) }
            Button("Cancel", role: .cancel) {}
        } message: { target in
            Text(discardMessage(for: target))
        }
        .onChange(of: asoSource) { old, new in
            // nil means the editor is still loading an app, whose ASO screen starts fresh anyway.
            guard old != nil, new != nil, let asoOptimizerVM else { return }
            asoOptimizerVM.invalidate()
            if editorTab == .aso, !showGuide { Task { await asoOptimizerVM.reloadInvalidated() } }
        }
    }

    /// What the ASO screens read from App Store Connect depends on. They keep their own copy, so it's
    /// read again when a version is created or switched platform, or when text is saved.
    private var asoSource: String? {
        guard let editorVM, editorVM.hasLoaded else { return nil }
        return "\(editorVM.platform.rawValue)|\(editorVM.editableVersion?.id ?? "")|\(editorVM.saveCount)"
    }

    // MARK: - Resizable Divider

    private var resizableDivider: some View {
        Rectangle()
            .fill(AppColors.divider)
            .frame(width: 1)
            .overlay {
                Rectangle()
                    .fill(Color.clear)
                    .frame(width: 8)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if dragStartWidth == nil {
                                    dragStartWidth = sidebarWidth
                                }
                                let newWidth = (dragStartWidth ?? sidebarWidth) + value.translation.width
                                sidebarWidth = min(max(newWidth, minSidebarWidth), maxSidebarWidth)
                            }
                            .onEnded { _ in
                                dragStartWidth = nil
                            }
                    )
                    .onHover { hovering in
                        if hovering {
                            NSCursor.resizeLeftRight.push()
                        } else {
                            NSCursor.pop()
                        }
                    }
            }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            profilePicker
            AppColors.divider.frame(height: 1)
            if appVM != nil {
                appSwitcher
                    .padding(.horizontal, 10)
                    .padding(.top, 10)
                if selectedApp != nil, let editorVM {
                    versionMenu(editorVM)
                        .padding(.horizontal, 10)
                        .padding(.top, 6)
                }
            }
            if selectedApp != nil {
                sectionNavigation
            }
            Spacer(minLength: 0)
            helpSection
            AppColors.divider.frame(height: 1)
            addProfileButton
        }
        .frame(width: sidebarWidth)
        .background(AppColors.sidebarBg)
    }

    // MARK: - Section Navigation

    private var sectionNavigation: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(SectionGroup.allCases) { group in
                    Text(group.rawValue.uppercased())
                        .font(.caption2.bold())
                        .foregroundStyle(AppColors.textTertiary)
                        .padding(.horizontal, 12)
                        .padding(.top, 14)
                        .padding(.bottom, 4)
                    ForEach(EditorTab.allCases.filter { $0.group == group }) { tab in
                        sectionRow(tab)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 12)
        }
    }

    private func sectionRow(_ tab: EditorTab) -> some View {
        let isSelected = editorTab == tab && !showGuide
        return Button {
            editorTab = tab
            showGuide = false
        } label: {
            HStack(spacing: 10) {
                Image(systemName: tab.icon)
                    .font(.callout)
                    .foregroundStyle(isSelected ? AppColors.selectedBlue : AppColors.textTertiary)
                    .frame(width: 20)
                Text(tab.label)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? AppColors.textPrimary : AppColors.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                sectionAccessory(tab)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(isSelected ? AppColors.selectedBlue.opacity(0.2) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(tab.shortcut, modifiers: .command)
        .help("\(tab.label) (⌘\(tab.shortcut.character))")
    }

    /// Small trailing hint per section: unsaved edits, unanswered reviews, or a "New" marker.
    @ViewBuilder
    private func sectionAccessory(_ tab: EditorTab) -> some View {
        switch tab {
        case .text:
            if let editorVM, !(editorVM.dirtyVersionLocIDs.isEmpty && editorVM.dirtyAppInfoLocIDs.isEmpty) {
                Circle()
                    .fill(AppColors.warningOrange)
                    .frame(width: 7, height: 7)
                    .help("Unsaved changes")
            }
        case .reviews:
            if let reviewsVM, reviewsVM.hasLoaded {
                let unanswered = reviewsVM.reviews.lazy.filter { $0.developerResponse == nil }.count
                if unanswered > 0 {
                    Text("\(unanswered)")
                        .font(.caption2.bold().monospacedDigit())
                        .foregroundStyle(AppColors.selectedBlue)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(AppColors.selectedBlue.opacity(0.15))
                        .clipShape(Capsule())
                        .help("\(unanswered) reviews need a reply")
                }
            }
        default:
            if tab.isNew { NewBadge() }
        }
    }

    // MARK: - Help Section

    /// Always visible, even before an app is chosen, so new users can find the guide.
    private var helpSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("HELP")
                .font(.caption2.bold())
                .foregroundStyle(AppColors.textTertiary)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 4)
            helpRow(.gettingStarted, label: "Guide", icon: "book")
            helpRow(.starterKit, label: "Starter Kit", icon: "shippingbox")
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }

    private func helpRow(_ topic: GuideTopic, label: String, icon: String) -> some View {
        // "Guide" stays highlighted for every topic except the starter kit, which has its own row.
        let isSelected = showGuide && ((topic == .starterKit) == (guideTopic == .starterKit))
        return Button {
            guideTopic = topic
            showGuide = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.callout)
                    .foregroundStyle(isSelected ? AppColors.selectedBlue : AppColors.textTertiary)
                    .frame(width: 20)
                Text(label)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? AppColors.textPrimary : AppColors.textSecondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(isSelected ? AppColors.selectedBlue.opacity(0.2) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Version Menu

    private func versionMenu(_ vm: LocalizationEditorViewModel) -> some View {
        let current = vm.selectedVersion ?? vm.editableVersion
        let isEditable = current != nil && current?.id == vm.editableVersion?.id
        return Menu {
            Button {
                showNewVersion = true
            } label: {
                Label("New Version…", systemImage: "plus")
            }
            .disabled(vm.blockingVersion != nil)
            if vm.availablePlatforms.count > 1 {
                Divider()
                Picker("Platform", selection: Binding(
                    get: { vm.platform },
                    set: { if $0 != vm.platform { requestSwitch(.platform($0)) } }
                )) {
                    ForEach(vm.availablePlatforms, id: \.self) { platform in
                        Text(platform.label).tag(platform)
                    }
                }
                .pickerStyle(.inline)
            }
            Divider()
            ForEach(vm.allVersions, id: \.id) { version in
                Button {
                    requestSwitch(.version(version))
                } label: {
                    let editable = vm.editableVersion?.id == version.id
                    Label(
                        "v\(version.attributes.versionString) — \(LocaleHelper.versionStateLabel(version.attributes.appVersionState))",
                        systemImage: version.id == current?.id ? "checkmark" : (editable ? "pencil" : "clock")
                    )
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isEditable ? "pencil.circle.fill" : "clock")
                    .foregroundStyle(isEditable ? AppColors.selectedBlue : AppColors.textTertiary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(current.map { "Version \($0.attributes.versionString)" } ?? noVersionLabel(vm))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppColors.textPrimary)
                    if let current {
                        Text(LocaleHelper.versionStateLabel(current.attributes.appVersionState))
                            .font(.caption2)
                            .foregroundStyle(AppColors.textTertiary)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9))
                    .foregroundStyle(AppColors.textTertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(AppColors.inputBg)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help(vm.blockingVersion == nil ? "Switch version, or create a new one" : "Switch app version")
        .sheet(isPresented: $showNewVersion) {
            NewVersionSheet(viewModel: vm)
        }
    }

    private func noVersionLabel(_ vm: LocalizationEditorViewModel) -> String {
        if vm.isLoading || !vm.hasLoaded { return "Loading versions…" }
        if vm.loadFailed { return "Couldn't load versions" }
        return vm.allVersions.isEmpty ? "No versions yet" : "No editable version"
    }

    // MARK: - Profile Picker

    private var profilePicker: some View {
        VStack(spacing: 8) {
            if let profile = profileVM.selectedProfile {
                if isEditingProfileName {
                    // Inline rename field
                    HStack(spacing: 8) {
                        TextField("Profile name", text: $editingProfileName)
                            .textFieldStyle(.plain)
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(AppColors.inputBg)
                            .clipShape(Capsule())
                            .onSubmit {
                                if !editingProfileName.trimmingCharacters(in: .whitespaces).isEmpty {
                                    profileVM.renameProfile(profile, to: editingProfileName)
                                }
                                isEditingProfileName = false
                            }
                        Button {
                            if !editingProfileName.trimmingCharacters(in: .whitespaces).isEmpty {
                                profileVM.renameProfile(profile, to: editingProfileName)
                            }
                            isEditingProfileName = false
                        } label: {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.title3)
                                .foregroundStyle(AppColors.activeGreen)
                        }
                        .buttonStyle(.plain)
                        Button {
                            isEditingProfileName = false
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title3)
                                .foregroundStyle(AppColors.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                } else {
                    // Capsule profile display with menu
                    Menu {
                        ForEach(profileVM.profiles) { p in
                            Button {
                                requestSwitch(.profile(p))
                            } label: {
                                HStack {
                                    Text(p.name)
                                    if p.id == profile.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                        Divider()
                        Button {
                            editingProfileName = profile.name
                            isEditingProfileName = true
                        } label: {
                            Label("Rename", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            showDeleteConfirmation = true
                        } label: {
                            Label("Delete Profile", systemImage: "trash")
                        }
                        Divider()
                        Button {
                            showCreateProfile = true
                        } label: {
                            Label("Add Profile...", systemImage: "plus")
                        }
                    } label: {
                        HStack(spacing: 10) {
                            AvatarView(name: profile.name, size: 36)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(profile.name)
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(AppColors.textPrimary)
                                    .lineLimit(1)
                                Text("App Store Connect")
                                    .font(.caption2)
                                    .foregroundStyle(AppColors.textTertiary)
                            }
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 10))
                                .foregroundStyle(AppColors.textTertiary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(AppColors.cardBg)
                        .clipShape(Capsule())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                    .alert("Delete Profile", isPresented: $showDeleteConfirmation) {
                        Button("Cancel", role: .cancel) {}
                        Button("Delete", role: .destructive) {
                            let deletedProfile = profile
                            profileVM.deleteProfile(deletedProfile)
                            selectedApp = nil
                            editorVM = nil
                            appVM = nil
                            if let next = profileVM.profiles.first {
                                switchProfile(next)
                            }
                        }
                    } message: {
                        Text("Are you sure you want to delete \"\(profile.name)\"? This cannot be undone.")
                    }
                }
            } else {
                // No profile selected
                Button {
                    showCreateProfile = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "person.crop.circle.badge.plus")
                            .font(.title3)
                            .foregroundStyle(AppColors.selectedBlue)
                        Text("Add Profile")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(AppColors.textSecondary)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(AppColors.cardBg)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            }
        }
    }

    // MARK: - App Switcher

    private var appSwitcher: some View {
        Button {
            showAppSwitcher.toggle()
        } label: {
            HStack(spacing: 8) {
                if let selectedApp {
                    appIcon(for: selectedApp)
                        .frame(width: 26, height: 26)
                    Text(selectedApp.attributes.name)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(AppColors.textPrimary)
                        .lineLimit(1)
                } else {
                    Image(systemName: "square.grid.2x2")
                        .foregroundStyle(AppColors.textTertiary)
                        .frame(width: 26, height: 26)
                    Text(appVM?.isLoading == true ? "Loading apps…" : "Choose an app")
                        .font(.callout)
                        .foregroundStyle(AppColors.textSecondary)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(AppColors.textTertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(AppColors.cardBg)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut("o", modifiers: [.command, .shift])
        .help("Switch app (⇧⌘O)")
        .popover(isPresented: $showAppSwitcher, arrowEdge: .trailing) {
            appSwitcherPopover
        }
    }

    private func matchesAppSearch(_ app: AppResource) -> Bool {
        let query = appSearch.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        return app.attributes.name.localizedCaseInsensitiveContains(query)
            || app.attributes.bundleId.localizedCaseInsensitiveContains(query)
    }

    private var appSwitcherPopover: some View {
        VStack(alignment: .leading, spacing: 0) {
            SearchField(text: $appSearch, prompt: "Search apps")
                .padding(10)
            AppColors.divider.frame(height: 1)
            appsSection
        }
        .frame(width: 300, height: 420)
        .background(AppColors.sidebarBg)
    }

    // MARK: - Apps Section

    private var appsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let appVM {
                if appVM.isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                } else if appVM.apps.isEmpty {
                    Text("No apps found")
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                        .padding(16)
                } else {
                    let pinned = favoriteApps.filter(matchesAppSearch)
                    let others = nonFavoriteApps.filter(matchesAppSearch)
                    ScrollView {
                        VStack(spacing: 2) {
                            if !pinned.isEmpty {
                                appListHeading("PINNED")
                                ForEach(pinned) { app in
                                    appRow(app, isFavorite: true)
                                        .onDrag {
                                            draggingAppID = app.id
                                            return NSItemProvider(object: app.id as NSString)
                                        }
                                        .onDrop(
                                            of: [UTType.text],
                                            delegate: FavoriteReorderDelegate(
                                                targetAppID: app.id,
                                                favoriteIDs: $favoriteAppIDs,
                                                draggingAppID: $draggingAppID
                                            )
                                        )
                                }
                            }
                            if !others.isEmpty {
                                appListHeading(pinned.isEmpty ? "APPS" : "ALL APPS")
                                ForEach(others) { app in
                                    appRow(app, isFavorite: false)
                                }
                            }
                            if pinned.isEmpty && others.isEmpty {
                                Text("No apps match \"\(appSearch)\"")
                                    .font(.caption)
                                    .foregroundStyle(AppColors.textTertiary)
                                    .padding(16)
                            }
                        }
                        .padding(.bottom, 8)
                    }
                }
            }
        }
    }

    private func appListHeading(_ title: String) -> some View {
        HStack {
            Text(title)
                .font(.caption.bold())
                .foregroundStyle(AppColors.textTertiary)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    // MARK: - App Grid (no app selected)

    private var appGrid: some View {
        let apps = favoriteApps + nonFavoriteApps
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Choose an app")
                    .font(.title2.bold())
                    .foregroundStyle(AppColors.textPrimary)
                Text("Pinned apps come first. Right-click an app to pin it.")
                    .font(.callout)
                    .foregroundStyle(AppColors.textSecondary)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            SearchField(text: $appSearch, prompt: "Search apps")
                .frame(maxWidth: 360)
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 240), spacing: 14)], spacing: 14) {
                    ForEach(apps.filter(matchesAppSearch)) { app in
                        let isFavorite = favoriteAppIDs.contains(app.id)
                        Button {
                            requestSwitch(.app(app))
                        } label: {
                            HStack(spacing: 12) {
                                appIcon(for: app)
                                    .frame(width: 44, height: 44)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(app.attributes.name)
                                        .font(.callout.weight(.semibold))
                                        .foregroundStyle(AppColors.textPrimary)
                                        .lineLimit(1)
                                    Text(app.attributes.bundleId)
                                        .font(.caption2)
                                        .foregroundStyle(AppColors.textTertiary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer(minLength: 0)
                                if isFavorite {
                                    Image(systemName: "star.fill")
                                        .font(.caption2)
                                        .foregroundStyle(AppColors.warningOrange)
                                }
                            }
                            .cardStyle(padding: 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                toggleFavorite(app.id)
                            } label: {
                                Label(isFavorite ? "Unpin" : "Pin to Top", systemImage: isFavorite ? "star.slash" : "star.fill")
                            }
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AppColors.windowBg)
    }

    private func appRow(_ app: AppResource, isFavorite: Bool) -> some View {
        let isSelected = selectedApp?.id == app.id

        return Button {
            showAppSwitcher = false
            appSearch = ""
            requestSwitch(.app(app))
        } label: {
            HStack(spacing: 8) {
                appIcon(for: app)
                    .frame(width: 22, height: 22)
                Text(app.attributes.name)
                    .font(.callout)
                    .foregroundStyle(isSelected ? AppColors.textPrimary : AppColors.textSecondary)
                    .lineLimit(1)
                Spacer()
                if isFavorite {
                    Image(systemName: "star.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(AppColors.warningOrange)
                }
                if isSelected {
                    Circle()
                        .fill(AppColors.selectedBlue)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(isSelected ? AppColors.selectedBlue.opacity(0.2) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .contextMenu {
            Button {
                toggleFavorite(app.id)
            } label: {
                Label(
                    isFavorite ? "Unpin" : "Pin to Top",
                    systemImage: isFavorite ? "star.slash" : "star.fill"
                )
            }
        }
    }

    @ViewBuilder
    private func appIcon(for app: AppResource) -> some View {
        if let iconURL = appVM?.appIcons[app.id] {
            AsyncImage(url: iconURL) { phase in
                switch phase {
                case .success(let image):
                    image.resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                default:
                    appIconPlaceholder
                }
            }
        } else {
            appIconPlaceholder
        }
    }

    private var appIconPlaceholder: some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(AppColors.cardBg)
            .overlay {
                Image(systemName: "app.fill")
                    .font(.caption)
                    .foregroundStyle(AppColors.textTertiary)
            }
    }

    // MARK: - Add Profile Button

    private var addProfileButton: some View {
        HStack(spacing: 8) {
            Button {
                showCreateProfile = true
            } label: {
                HStack {
                    Image(systemName: "plus.circle.fill")
                    Text("Add Profile")
                }
                .font(.callout.weight(.medium))
                .foregroundStyle(AppColors.selectedBlue)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(AppColors.selectedBlue.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)

            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.callout)
                    .foregroundStyle(AppColors.textSecondary)
                    .frame(width: 36, height: 36)
                    .background(AppColors.cardBg)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .help("Settings")
        }
        .padding(12)
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
    }

    // MARK: - Main Content

    @ViewBuilder
    private var mainContent: some View {
        if showGuide {
            GuideView(
                topic: $guideTopic,
                editorVM: selectedApp == nil ? nil : editorVM,
                appName: selectedApp?.attributes.name,
                onClose: { showGuide = false }
            )
        } else if profileVM.profiles.isEmpty || showCreateProfile {
            createProfileContent
        } else if appVM == nil {
            emptyStateView(
                icon: "person.crop.circle",
                title: "Select a Profile",
                subtitle: "Choose a profile from the sidebar to get started"
            )
        } else if appVM?.isLoading == true {
            loadingView("Loading apps...")
        } else if selectedApp == nil {
            appGrid
        } else if let editorVM {
            editorContentArea(editorVM)
        } else {
            emptyStateView(
                icon: "square.grid.2x2",
                title: "Select an App",
                subtitle: "Choose an app from the sidebar to view its localizations"
            )
        }
    }

    // MARK: - Editor Content Area

    @ViewBuilder
    private func editorContentArea(_ vm: LocalizationEditorViewModel) -> some View {
        VStack(spacing: 0) {
            switch editorTab {
            case .text:
                LocalizationsDetailView(viewModel: vm, app: selectedApp!)
            case .screenshots where hasNoLanguages(vm),
                 .previews where hasNoLanguages(vm),
                 .header where hasNoLanguages(vm):
                noLanguagesView(vm)
            case .screenshots:
                if let shotsVM = screenshotsVM {
                    ScreenshotsDetailView(viewModel: shotsVM, app: selectedApp!, editorVM: vm)
                } else {
                    ProgressView("Preparing…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .previews:
                if let previewsVM {
                    AppPreviewsDetailView(viewModel: previewsVM, app: selectedApp!, editorVM: vm)
                } else {
                    ProgressView("Preparing…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .header:
                if let headerVM, let searchAssetVM {
                    ProductPageHeaderDetailView(
                        headerVM: headerVM,
                        searchVM: searchAssetVM,
                        app: selectedApp!,
                        editorVM: vm,
                        onOpenGuide: {
                            guideTopic = .header
                            showGuide = true
                        },
                        placement: $creativePlacement
                    )
                } else {
                    ProgressView("Preparing…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .assets:
                if let assetsVM {
                    AssetLibraryDetailView(viewModel: assetsVM, app: selectedApp!)
                        // New view model = new app: reset the view so its .task loads that app's data.
                        .id(ObjectIdentifier(assetsVM))
                } else {
                    ProgressView("Preparing…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .reviews:
                if let reviewsVM {
                    ReviewsDetailView(viewModel: reviewsVM, app: selectedApp!)
                        .id(ObjectIdentifier(reviewsVM))
                } else {
                    ProgressView("Preparing…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .aso:
                if let asoVM, let asoOptimizerVM {
                    ASODetailView(viewModel: asoVM, optimizer: asoOptimizerVM, app: selectedApp!)
                        .id(ObjectIdentifier(asoVM))
                } else {
                    ProgressView("Preparing…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .release:
                if let releaseVM {
                    ReleaseDetailView(viewModel: releaseVM, app: selectedApp!, editorVM: vm) { editorTab = $0 }
                        .id(ObjectIdentifier(releaseVM))
                } else {
                    ProgressView("Preparing…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.windowBg)
        // Also on appear: the version can be switched from the sidebar while the guide covers this view.
        .onAppear { prepareMedia(for: editorTab, editorVM: vm) }
        .onChange(of: editorTab) { _, newTab in prepareMedia(for: newTab, editorVM: vm) }
        // Version switched, or languages added.
        .onChange(of: vm.localizations.map(\.id)) { prepareMedia(for: editorTab, editorVM: vm) }
    }

    /// Loaded, but without a version whose languages could hold media.
    private func hasNoLanguages(_ vm: LocalizationEditorViewModel) -> Bool {
        vm.hasLoaded && !vm.isLoading && vm.localizations.isEmpty
    }

    @ViewBuilder
    private func noLanguagesView(_ vm: LocalizationEditorViewModel) -> some View {
        if vm.loadFailed {
            EmptyStateView(
                icon: "exclamationmark.triangle",
                title: "Couldn't load this app's versions",
                message: vm.errorMessage,
                tint: AppColors.warningOrange
            ) {
                Button("Try Again") { Task { await vm.loadVersionAndLocalizations() } }
                    .buttonStyle(.borderedProminent)
            }
        } else if let blocking = vm.blockingVersion {
            EmptyStateView(
                icon: "lock",
                title: "Version \(blocking.attributes.versionString) is \(LocaleHelper.versionStateLabel(blocking.attributes.appVersionState).lowercased())",
                message: "Media can be changed on the next version, which can be created once this one is released. Pick a version in the sidebar to see its media."
            )
        } else {
            EmptyStateView(
                icon: "plus.app",
                title: "No version to edit",
                message: "Media can only be changed on a version in Prepare for Submission. Create a new version, or pick a released one in the sidebar to see its media."
            ) {
                Button("Create New Version…") { showNewVersion = true }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private func prepareMedia(for tab: EditorTab, editorVM: LocalizationEditorViewModel) {
        switch tab {
        case .screenshots: prepareScreenshotsIfNeeded(editorVM: editorVM)
        case .previews: preparePreviewsIfNeeded(editorVM: editorVM)
        case .header: prepareHeaderIfNeeded(editorVM: editorVM)
        default: break
        }
    }

    /// Every version has its own localization IDs, so comparing them (not the number of languages)
    /// tells whether a media screen still shows the version that's open.
    private func needsReseed(_ current: [String], _ seeds: [(locale: String, id: String)]) -> Bool {
        Set(current) != Set(seeds.map(\.id))
    }

    private func prepareScreenshotsIfNeeded(editorVM: LocalizationEditorViewModel) {
        guard let profile = profileVM.selectedProfile,
              let creds = profileVM.credentialsFor(profile) else { return }
        let seeds = editorVM.localizations.map { (locale: $0.locale, id: $0.id) }

        // The app's platform is only known once the version load lands. Building the VM before that
        // would pin it to the iOS default, and a macOS app would then scan for iPhone files and match
        // nothing — so wait for localizations, and rebuild if the resolved platform disagrees.
        guard let vm = screenshotsVM, vm.platform == editorVM.platform else {
            guard !editorVM.localizations.isEmpty else { return }
            let vm = ScreenshotsViewModel(credentials: creds, platform: editorVM.platform)
            screenshotsVM = vm
            vm.seed(versionLocalizations: seeds)
            Task { await vm.loadExistingScreenshots() }
            return
        }

        if needsReseed(vm.rows.map(\.versionLocalizationID), seeds) {
            vm.seed(versionLocalizations: seeds)
            Task { await vm.loadExistingScreenshots() }
        }
    }

    /// Same lifecycle as `prepareScreenshotsIfNeeded`: wait for the platform to resolve, rebuild on mismatch.
    private func preparePreviewsIfNeeded(editorVM: LocalizationEditorViewModel) {
        guard let profile = profileVM.selectedProfile,
              let creds = profileVM.credentialsFor(profile) else { return }
        let seeds = editorVM.localizations.map { (locale: $0.locale, id: $0.id) }

        guard let vm = previewsVM, vm.platform == editorVM.platform else {
            guard !editorVM.localizations.isEmpty else { return }
            let vm = AppPreviewsViewModel(credentials: creds, platform: editorVM.platform)
            previewsVM = vm
            vm.seed(versionLocalizations: seeds)
            Task { await vm.loadExistingPreviews() }
            return
        }

        if needsReseed(vm.rows.map(\.versionLocalizationID), seeds) {
            vm.seed(versionLocalizations: seeds)
            Task { await vm.loadExistingPreviews() }
        }
    }

    /// Headers attach to version localizations, so seed rows once the version's locales are known
    /// and re-seed when they change (version switch, languages added).
    private func prepareHeaderIfNeeded(editorVM: LocalizationEditorViewModel) {
        guard let app = selectedApp,
              let profile = profileVM.selectedProfile,
              let creds = profileVM.credentialsFor(profile),
              !editorVM.localizations.isEmpty else { return }
        let seeds = editorVM.localizations.map { (locale: $0.locale, id: $0.id) }
        let header = headerVM ?? ProductPageHeaderViewModel(credentials: creds, appID: app.id, placement: .header)
        let search = searchAssetVM ?? ProductPageHeaderViewModel(credentials: creds, appID: app.id, placement: .searchResults)
        headerVM = header
        searchAssetVM = search
        for vm in [header, search] where needsReseed(vm.rows.map(\.versionLocalizationID), seeds) {
            vm.seed(versionLocalizations: seeds)
        }
        // Load the visible placement now; the other loads when its tab is first shown.
        let visible = creativePlacement == .header ? header : search
        if !visible.hasLoadedExisting {
            Task { await visible.loadExisting() }
        }
    }

    // MARK: - Create Profile Content

    private var createProfileContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if profileVM.profiles.isEmpty {
                    Text("Get Started")
                        .font(.title.bold())
                        .foregroundStyle(AppColors.textPrimary)
                    Text("Add your App Store Connect API credentials to begin")
                        .font(.subheadline)
                        .foregroundStyle(AppColors.textSecondary)
                } else {
                    Text("Add New Connection")
                        .font(.title.bold())
                        .foregroundStyle(AppColors.textPrimary)
                    Text("Configure your App Store Connect API credentials")
                        .font(.subheadline)
                        .foregroundStyle(AppColors.textSecondary)
                }

                if profileVM.profiles.isEmpty {
                    Button {
                        guideTopic = .gettingStarted
                        showGuide = true
                    } label: {
                        Label("New here? Read how to create an API key", systemImage: "questionmark.circle")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(AppColors.selectedBlue)
                    }
                    .buttonStyle(.plain)
                }

                CreateProfileView(
                    onCreate: { name, credentials in
                        profileVM.addProfile(name: name, credentials: credentials)
                        showCreateProfile = false
                        if let newProfile = profileVM.profiles.last {
                            requestSwitch(.profile(newProfile))
                        }
                    },
                    onCancel: {
                        showCreateProfile = false
                    }
                )

                if let error = profileVM.errorMessage {
                    Text(error)
                        .foregroundStyle(AppColors.warningRed)
                        .font(.caption)
                }
            }
            .padding(32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.windowBg)
    }

    // MARK: - Helper Views

    private func emptyStateView(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 48))
                .foregroundStyle(AppColors.textTertiary)
            Text(title)
                .font(.title2.bold())
                .foregroundStyle(AppColors.textPrimary)
            Text(subtitle)
                .foregroundStyle(AppColors.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.windowBg)
    }

    private func loadingView(_ message: String) -> some View {
        VStack(spacing: 12) {
            ProgressView(message)
                .foregroundStyle(AppColors.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.windowBg)
    }

    // MARK: - Actions

    private func switchProfile(_ profile: Profile) {
        profileVM.selectedProfile = profile
        selectedApp = nil
        editorVM = nil
        screenshotsVM = nil
        previewsVM = nil
        reviewsVM = nil
        asoVM = nil
        asoOptimizerVM = nil
        assetsVM = nil
        releaseVM = nil
        headerVM = nil
        searchAssetVM = nil
        editorTab = .text
        showCreateProfile = false
        loadFavorites()
        if let creds = profileVM.credentialsFor(profile) {
            let vm = AppSelectionViewModel(credentials: creds)
            appVM = vm
            Task {
                await vm.fetchApps()
                await vm.fetchIcons()
            }
        } else {
            appVM = nil
        }
    }

    /// Switches app, version or profile, asking first when that would throw away unsaved edits.
    private func requestSwitch(_ target: SwitchTarget) {
        if editorVM?.hasUnsavedChanges == true {
            pendingSwitch = target
        } else {
            performSwitch(target)
        }
    }

    private func performSwitch(_ target: SwitchTarget) {
        switch target {
        case .app(let app):
            selectApp(app)
        case .version(let version):
            guard let editorVM else { return }
            Task { await editorVM.switchToVersion(version) }
        case .platform(let platform):
            guard let editorVM else { return }
            Task { await editorVM.switchToPlatform(platform) }
        case .profile(let profile):
            switchProfile(profile)
        }
    }

    private func discardMessage(for target: SwitchTarget) -> String {
        let current = selectedApp?.attributes.name ?? "This app"
        let action: String
        switch target {
        case .app(let app):
            action = app.id == selectedApp?.id ? "Reloading it" : "Opening \(app.attributes.name)"
        case .version(let version):
            let shown = editorVM?.selectedVersion ?? editorVM?.editableVersion
            let name = "version \(version.attributes.versionString)"
            action = version.id == shown?.id ? "Reloading \(name)" : "Switching to \(name)"
        case .platform(let platform):
            action = "Switching to \(platform.label)"
        case .profile(let profile):
            action = profile.id == profileVM.selectedProfile?.id
                ? "Reloading this profile"
                : "Switching to the \(profile.name) profile"
        }
        return "\(current) has edits that aren't saved to App Store Connect. \(action) will lose them."
    }

    private func selectApp(_ app: AppResource) {
        selectedApp = app
        screenshotsVM = nil
        previewsVM = nil
        reviewsVM = nil
        headerVM = nil
        searchAssetVM = nil
        // Keep the current section: switching apps from Reviews should land on the new app's Reviews.
        if let profile = profileVM.selectedProfile,
           let creds = profileVM.credentialsFor(profile) {
            let vm = LocalizationEditorViewModel(
                credentials: creds,
                appID: app.id,
                appName: app.attributes.name,
                profileName: profile.name
            )
            editorVM = vm
            reviewsVM = ReviewsViewModel(credentials: creds, appID: app.id, bundleID: app.attributes.bundleId)
            assetsVM = AssetLibraryViewModel(credentials: creds, appID: app.id)
            releaseVM = ReleaseViewModel(credentials: creds, appID: app.id)
            let aso = ASOViewModel(
                credentials: creds,
                appID: app.id,
                bundleID: app.attributes.bundleId,
                appName: app.attributes.name
            )
            asoVM = aso
            let optimizer = ASOOptimizerViewModel(tracker: aso, credentials: creds, appID: app.id)
            optimizer.onKeywordsSaved = { [weak vm] id, keywords in vm?.keywordsWereSaved(localizationID: id, keywords: keywords) }
            aso.preferredPlatform = { [weak vm] in vm?.hasLoaded == true ? vm?.platform : nil }
            asoOptimizerVM = optimizer
            Task { await vm.loadVersionAndLocalizations() }
        }
    }

    // MARK: - Favorites

    private func loadFavorites() {
        guard let profile = profileVM.selectedProfile else {
            favoriteAppIDs = []
            return
        }
        favoriteAppIDs = UserDefaults.standard.stringArray(
            forKey: "favoriteApps_\(profile.id.uuidString)"
        ) ?? []
    }

    private func saveFavorites() {
        guard let profile = profileVM.selectedProfile else { return }
        UserDefaults.standard.set(
            favoriteAppIDs,
            forKey: "favoriteApps_\(profile.id.uuidString)"
        )
    }

    private func toggleFavorite(_ appID: String) {
        if let index = favoriteAppIDs.firstIndex(of: appID) {
            favoriteAppIDs.remove(at: index)
        } else {
            favoriteAppIDs.append(appID)
        }
    }
}

// MARK: - Drag Reorder Delegate

struct FavoriteReorderDelegate: DropDelegate {
    let targetAppID: String
    @Binding var favoriteIDs: [String]
    @Binding var draggingAppID: String?

    func performDrop(info: DropInfo) -> Bool {
        draggingAppID = nil
        return true
    }

    func dropEntered(info: DropInfo) {
        guard let dragging = draggingAppID,
              dragging != targetAppID,
              let fromIndex = favoriteIDs.firstIndex(of: dragging),
              let toIndex = favoriteIDs.firstIndex(of: targetAppID)
        else { return }
        withAnimation(.default) {
            favoriteIDs.move(
                fromOffsets: IndexSet(integer: fromIndex),
                toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex
            )
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func validateDrop(info: DropInfo) -> Bool {
        draggingAppID != nil
    }
}
