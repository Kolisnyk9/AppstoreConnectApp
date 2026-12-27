import SwiftUI

enum LocaleFilter: String, CaseIterable, Identifiable {
    case nameEmpty
    case subtitleEmpty
    case promotionalTextEmpty
    case descriptionEmpty
    case whatsNewEmpty
    case keywordsEmpty
    case supportUrlEmpty
    case marketingUrlEmpty

    var id: String { rawValue }

    var label: String {
        switch self {
        case .nameEmpty: return "App Name is empty"
        case .subtitleEmpty: return "Subtitle is empty"
        case .promotionalTextEmpty: return "Promotional Text is empty"
        case .descriptionEmpty: return "Description is empty"
        case .whatsNewEmpty: return "What's New is empty"
        case .keywordsEmpty: return "Keywords is empty"
        case .supportUrlEmpty: return "Support URL is empty"
        case .marketingUrlEmpty: return "Marketing URL is empty"
        }
    }

    /// Whether the underlying field is optional for App Store review.
    var isOptionalForReview: Bool {
        switch self {
        case .subtitleEmpty, .promotionalTextEmpty, .marketingUrlEmpty:
            return true
        case .nameEmpty, .descriptionEmpty, .whatsNewEmpty, .keywordsEmpty, .supportUrlEmpty:
            return false
        }
    }
}

struct LocalizationsDetailView: View {
    @Bindable var viewModel: LocalizationEditorViewModel
    var app: AppResource
    @State private var showAddLocalization = false
    @State private var showJSONImportExport = false
    @State private var showAIGenerate = false
    @State private var showFilterPopover = false
    @State private var activeFilters: Set<LocaleFilter> = []
    @State private var showNewVersion = false

    private var addLanguageButton: some View {
        Button {
            showAddLocalization = true
        } label: {
            Label("Add Language", systemImage: "plus")
                .font(.callout.weight(.medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(AppColors.selectedBlue)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Add new localizations to App Store Connect")
    }

    private var isEditableVersion: Bool {
        viewModel.selectedVersion?.id == viewModel.editableVersion?.id
            || viewModel.selectedVersion == nil
    }

    private var filteredLocales: [String] {
        guard !activeFilters.isEmpty else { return viewModel.allLocales }
        return viewModel.allLocales.filter { locale in
            activeFilters.allSatisfy { matches(locale: locale, filter: $0) }
        }
    }

    private func matches(locale: String, filter: LocaleFilter) -> Bool {
        let appInfo = viewModel.appInfoLocalizations.first { $0.locale == locale }
        let version = viewModel.localizations.first { $0.locale == locale }
        switch filter {
        case .nameEmpty: return (appInfo?.name ?? "").isEmpty
        case .subtitleEmpty: return (appInfo?.subtitle ?? "").isEmpty
        case .promotionalTextEmpty: return (version?.promotionalText ?? "").isEmpty
        case .descriptionEmpty: return (version?.appDescription ?? "").isEmpty
        case .whatsNewEmpty: return (version?.whatsNew ?? "").isEmpty
        case .keywordsEmpty: return (version?.keywords ?? "").isEmpty
        case .supportUrlEmpty: return (version?.supportUrl ?? "").isEmpty
        case .marketingUrlEmpty: return (version?.marketingUrl ?? "").isEmpty
        }
    }

    private func copyFilteredLocales() {
        let codes = filteredLocales.joined(separator: ", ")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(codes, forType: .string)
    }

    private var countChipText: String {
        let total = viewModel.allLocales.count
        if activeFilters.isEmpty {
            return "\(total) languages"
        }
        return "\(filteredLocales.count) of \(total) languages"
    }

    private var filterPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Filter Localizations")
                .font(.callout.weight(.semibold))
                .foregroundStyle(AppColors.textPrimary)
            Text("Show only locales where ALL selected fields are empty.")
                .font(.caption)
                .foregroundStyle(AppColors.textSecondary)

            AppColors.divider.frame(height: 1)

            ForEach(LocaleFilter.allCases) { filter in
                Toggle(isOn: Binding(
                    get: { activeFilters.contains(filter) },
                    set: { isOn in
                        if isOn { activeFilters.insert(filter) }
                        else { activeFilters.remove(filter) }
                    }
                )) {
                    HStack(spacing: 6) {
                        Text(filter.label)
                            .font(.caption)
                            .foregroundStyle(AppColors.textPrimary)
                        if filter.isOptionalForReview {
                            Text("Optional")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(AppColors.textTertiary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(AppColors.textTertiary.opacity(0.15))
                                .clipShape(Capsule())
                        }
                    }
                }
                .toggleStyle(.checkbox)
            }

            AppColors.divider.frame(height: 1)

            HStack {
                Button("Reset") { activeFilters.removeAll() }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(activeFilters.isEmpty ? AppColors.textTertiary : AppColors.warningRed)
                    .disabled(activeFilters.isEmpty)

                Spacer()

                Button {
                    copyFilteredLocales()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc")
                        Text("Copy \(filteredLocales.count) code\(filteredLocales.count == 1 ? "" : "s")")
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(filteredLocales.isEmpty ? AppColors.textTertiary : AppColors.selectedBlue)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .disabled(filteredLocales.isEmpty)
            }
        }
        .padding(16)
        .frame(width: 280)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header row
            HStack {
                if let version = viewModel.selectedVersion ?? viewModel.editableVersion {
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
                    Task { await viewModel.saveLocalizations() }
                } label: {
                    HStack(spacing: 4) {
                        if viewModel.isSaving {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text("Save Changes")
                    }
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(AppColors.selectedBlue)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isSaving || !isEditableVersion)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 12)

            // Title
            HStack {
                Text("App Localizations")
                    .font(.title.bold())
                    .foregroundStyle(AppColors.textPrimary)
                Spacer()

                if isEditableVersion, viewModel.previousVersion != nil {
                    Toggle(isOn: $viewModel.copyFromPrevious) {
                        Text("Auto-fill from previous")
                            .font(.caption)
                            .foregroundStyle(AppColors.textSecondary)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                Text(countChipText)
                    .font(.caption2)
                    .foregroundStyle(AppColors.selectedBlue)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(AppColors.selectedBlue.opacity(0.15))
                    .clipShape(Capsule())

                Button {
                    showFilterPopover.toggle()
                } label: {
                    Image(systemName: activeFilters.isEmpty
                          ? "line.3.horizontal.decrease.circle"
                          : "line.3.horizontal.decrease.circle.fill")
                        .font(.title3)
                        .foregroundStyle(AppColors.selectedBlue)
                }
                .buttonStyle(.plain)
                .help("Filter Localizations")
                .popover(isPresented: $showFilterPopover, arrowEdge: .bottom) {
                    filterPopover
                }

                if !activeFilters.isEmpty {
                    Button {
                        copyFilteredLocales()
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.title3)
                            .foregroundStyle(AppColors.selectedBlue)
                    }
                    .buttonStyle(.plain)
                    .help("Copy \(filteredLocales.count) locale code\(filteredLocales.count == 1 ? "" : "s")")
                }

                if isEditableVersion {
                    Button {
                        showJSONImportExport = true
                    } label: {
                        Image(systemName: "square.and.arrow.down.on.square")
                            .font(.title3)
                            .foregroundStyle(AppColors.selectedBlue)
                    }
                    .buttonStyle(.plain)
                    .help("Import / Export JSON")

                    Button {
                        showAIGenerate = true
                    } label: {
                        Image(systemName: "wand.and.stars")
                            .font(.title3)
                            .foregroundStyle(AppColors.selectedBlue)
                    }
                    .buttonStyle(.plain)
                    .help("AI Generate Translations")

                    if viewModel.editableVersion != nil {
                        addLanguageButton
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)

            if !viewModel.isLoading && viewModel.editableVersion == nil {
                newVersionBanner
            }

            // Content
            if viewModel.isLoading {
                Spacer()
                HStack {
                    Spacer()
                    ProgressView("Loading localizations...")
                        .foregroundStyle(AppColors.textSecondary)
                    Spacer()
                }
                Spacer()
            } else if viewModel.localizations.isEmpty && viewModel.appInfoLocalizations.isEmpty {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: "globe")
                        .font(.system(size: 40))
                        .foregroundStyle(AppColors.textTertiary)
                    Text("No Localizations")
                        .font(.title3.bold())
                        .foregroundStyle(AppColors.textPrimary)
                    Text("No localizations found for this app.")
                        .foregroundStyle(AppColors.textSecondary)
                    if isEditableVersion, viewModel.editableVersion != nil {
                        addLanguageButton
                            .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    let filtered = filteredLocales
                    if filtered.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "line.3.horizontal.decrease.circle")
                                .font(.system(size: 32))
                                .foregroundStyle(AppColors.textTertiary)
                            Text("No locales match the current filter")
                                .foregroundStyle(AppColors.textSecondary)
                            Button("Reset Filter") { activeFilters.removeAll() }
                                .buttonStyle(.plain)
                                .foregroundStyle(AppColors.selectedBlue)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                    } else {
                        LazyVStack(spacing: 16) {
                            ForEach(filtered, id: \.self) { locale in
                                localeCard(
                                    locale: locale,
                                    appInfoIndex: viewModel.appInfoLocalizations.firstIndex(where: { $0.locale == locale }),
                                    versionLocIndex: viewModel.localizations.firstIndex(where: { $0.locale == locale })
                                )
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.bottom, 24)
                    }
                }
            }

            // Status bar
            statusBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $showNewVersion) {
            NewVersionSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $showAddLocalization) {
            AddLocalizationView(viewModel: viewModel)
        }
        .sheet(isPresented: $showJSONImportExport) {
            JSONImportExportView(viewModel: viewModel)
        }
        .sheet(isPresented: $showAIGenerate) {
            AIGenerateView(viewModel: viewModel)
        }
        .sheet(isPresented: Binding(
            get: { !viewModel.saveErrors.isEmpty },
            set: { if !$0 { viewModel.saveErrors = [] } }
        )) {
            SaveErrorsSheet(errors: viewModel.saveErrors) {
                viewModel.saveErrors = []
            }
        }
    }

    /// Shown when nothing is in Prepare for Submission: everything here is read-only until a
    /// new version exists.
    private var newVersionBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus.app.fill")
                .font(.title3)
                .foregroundStyle(AppColors.selectedBlue)
            VStack(alignment: .leading, spacing: 2) {
                Text(viewModel.blockingVersion == nil ? "Ready for your next release" : "Version \(viewModel.blockingVersion!.attributes.versionString) is \(LocaleHelper.versionStateLabel(viewModel.blockingVersion!.attributes.appVersionState).lowercased())")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(AppColors.textPrimary)
                Text(viewModel.blockingVersion == nil
                     ? "No version is in Prepare for Submission, so metadata is read-only. Create a new version to edit it."
                     : "A new version can be created once it's released or removed from review.")
                    .font(.caption)
                    .foregroundStyle(AppColors.textSecondary)
            }
            Spacer()
            Button {
                showNewVersion = true
            } label: {
                Label("Create New Version", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .disabled(viewModel.blockingVersion != nil)
        }
        .padding(14)
        .background(AppColors.selectedBlue.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
    }

    // MARK: - Locale Card

    private func localeCard(locale: String, appInfoIndex: Int?, versionLocIndex: Int?) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            // Locale header
            HStack {
                Text(LocaleHelper.flagEmoji(for: locale))
                    .font(.title3)
                Text(LocaleHelper.displayName(for: locale))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(AppColors.textPrimary)
                Spacer()
                if !viewModel.importChangedFields.filter({ $0.hasPrefix("\(locale):") }).isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.caption2)
                        Text("Imported")
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(AppColors.activeGreen)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(AppColors.activeGreen.opacity(0.15))
                    .clipShape(Capsule())
                }
            }

            // App Information section
            if let aIdx = appInfoIndex {
                let appInfoID = viewModel.appInfoLocalizations[aIdx].id
                VStack(alignment: .leading, spacing: 12) {
                    Text("APP INFORMATION")
                        .font(.caption.bold())
                        .foregroundStyle(AppColors.textTertiary)

                    fieldRow(
                        label: "App Name",
                        text: appInfoBinding(id: appInfoID, \.name),
                        charLimit: 30,
                        singleLine: true,
                        changed: viewModel.importChangedFields.contains("\(locale):name")
                    )

                    fieldRow(
                        label: "Subtitle",
                        text: appInfoBinding(id: appInfoID, \.subtitle),
                        charLimit: 30,
                        singleLine: true,
                        changed: viewModel.importChangedFields.contains("\(locale):subtitle")
                    )

                    fieldRow(
                        label: "Privacy Policy URL",
                        text: appInfoBinding(id: appInfoID, \.privacyPolicyUrl),
                        charLimit: 0,
                        singleLine: true,
                        changed: viewModel.importChangedFields.contains("\(locale):privacyPolicyUrl")
                    )

                    fieldRow(
                        label: "User Privacy Choices URL",
                        text: appInfoBinding(id: appInfoID, \.privacyChoicesUrl),
                        charLimit: 0,
                        singleLine: true,
                        changed: viewModel.importChangedFields.contains("\(locale):privacyChoicesUrl")
                    )
                }
            }

            // Version Localization section
            if let vIdx = versionLocIndex {
                let versionLocID = viewModel.localizations[vIdx].id
                if appInfoIndex != nil {
                    AppColors.divider.frame(height: 1)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("VERSION DETAILS")
                        .font(.caption.bold())
                        .foregroundStyle(AppColors.textTertiary)

                    fieldRow(
                        label: "Promotional Text",
                        text: versionBinding(id: versionLocID, \.promotionalText),
                        charLimit: 170,
                        singleLine: false,
                        changed: viewModel.importChangedFields.contains("\(locale):promotionalText")
                    )

                    fieldRow(
                        label: "Description",
                        text: versionBinding(id: versionLocID, \.appDescription),
                        charLimit: 4000,
                        singleLine: false,
                        changed: viewModel.importChangedFields.contains("\(locale):description")
                    )

                    fieldRow(
                        label: "What's New",
                        text: versionBinding(id: versionLocID, \.whatsNew),
                        charLimit: 4000,
                        singleLine: false,
                        changed: viewModel.importChangedFields.contains("\(locale):whatsNew")
                    )

                    fieldRow(
                        label: "Keywords",
                        text: versionBinding(id: versionLocID, \.keywords),
                        charLimit: 100,
                        singleLine: true,
                        changed: viewModel.importChangedFields.contains("\(locale):keywords")
                    )

                    fieldRow(
                        label: "Support URL",
                        text: versionBinding(id: versionLocID, \.supportUrl),
                        charLimit: 0,
                        singleLine: true,
                        changed: viewModel.importChangedFields.contains("\(locale):supportUrl")
                    )

                    fieldRow(
                        label: "Marketing URL (Optional)",
                        text: versionBinding(id: versionLocID, \.marketingUrl),
                        charLimit: 0,
                        singleLine: true,
                        changed: viewModel.importChangedFields.contains("\(locale):marketingUrl")
                    )
                }
            }
        }
        .padding(16)
        .background(AppColors.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Field Bindings

    /// Bindings resolve the row by id on every access instead of capturing an array index:
    /// text views flush edits during teardown (e.g. on tab switch), and if the array was
    /// reloaded in the meantime a captured index would be stale and trap out of range.
    private func versionBinding(id: String, _ keyPath: WritableKeyPath<LocalizationRow, String>) -> Binding<String> {
        Binding(
            get: { viewModel.localizations.first { $0.id == id }?[keyPath: keyPath] ?? "" },
            set: { newValue in
                guard let idx = viewModel.localizations.firstIndex(where: { $0.id == id }),
                      viewModel.localizations[idx][keyPath: keyPath] != newValue else { return }
                viewModel.localizations[idx][keyPath: keyPath] = newValue
                viewModel.dirtyVersionLocIDs.insert(id)
            }
        )
    }

    private func appInfoBinding(id: String, _ keyPath: WritableKeyPath<AppInfoRow, String>) -> Binding<String> {
        Binding(
            get: { viewModel.appInfoLocalizations.first { $0.id == id }?[keyPath: keyPath] ?? "" },
            set: { newValue in
                guard let idx = viewModel.appInfoLocalizations.firstIndex(where: { $0.id == id }),
                      viewModel.appInfoLocalizations[idx][keyPath: keyPath] != newValue else { return }
                viewModel.appInfoLocalizations[idx][keyPath: keyPath] = newValue
                viewModel.dirtyAppInfoLocIDs.insert(id)
            }
        )
    }

    // MARK: - Field Row

    private func fieldRow(label: String, text: Binding<String>, charLimit: Int, singleLine: Bool, changed: Bool = false) -> some View {
        let count = text.wrappedValue.count
        let overLimit = charLimit > 0 && count > charLimit
        let borderColor: Color = overLimit
            ? AppColors.warningRed
            : (changed ? AppColors.activeGreen : Color.clear)
        let borderWidth: CGFloat = overLimit ? 2 : 1.5

        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppColors.textSecondary)
                if overLimit {
                    Text("Too long by \(count - charLimit)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(AppColors.warningRed)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(AppColors.warningRed.opacity(0.15))
                        .clipShape(Capsule())
                } else if changed {
                    Text("Updated")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(AppColors.activeGreen)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(AppColors.activeGreen.opacity(0.15))
                        .clipShape(Capsule())
                }
                Spacer()
                if charLimit > 0 {
                    Text("\(count)/\(charLimit)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(overLimit ? AppColors.warningRed : AppColors.textTertiary)
                }
            }

            if singleLine {
                TextField(label, text: text)
                    .textFieldStyle(.plain)
                    .font(.system(.body, design: .monospaced))
                    .padding(10)
                    .background(AppColors.inputBg)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(borderColor, lineWidth: borderWidth)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                TextEditor(text: text)
                    .font(.system(.body, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(AppColors.inputBg)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(borderColor, lineWidth: borderWidth)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .frame(minHeight: charLimit > 200 ? 120 : 60)
            }
        }
    }

    // MARK: - Status Bar

    private var statusBar: some View {
        HStack {
            if let success = viewModel.successMessage {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(AppColors.activeGreen)
                    Text(success)
                        .foregroundStyle(AppColors.activeGreen)
                }
                .font(.caption)
            }

            if let error = viewModel.errorMessage {
                HStack(spacing: 4) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(AppColors.warningRed)
                    Text(error)
                        .foregroundStyle(AppColors.warningRed)
                }
                .font(.caption)
            }

            Spacer()

            HStack(spacing: 6) {
                Circle()
                    .fill(AppColors.activeGreen)
                    .frame(width: 6, height: 6)
                Text("API Connected")
                    .font(.caption2)
                    .foregroundStyle(AppColors.textTertiary)
            }

            if !isEditableVersion {
                Text("Read Only")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(AppColors.warningOrange)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(AppColors.warningOrange.opacity(0.15))
                    .clipShape(Capsule())
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .background(AppColors.sidebarBg)
    }
}

// MARK: - Save Errors Sheet

struct SaveErrorsSheet: View {
    let errors: [SaveError]
    var onDismiss: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var summaryText: String {
        errors.map { err in
            var lines: [String] = []
            lines.append("\(LocaleHelper.displayName(for: err.locale)) (\(err.locale))")
            lines.append("  Title: \(err.title)")
            lines.append("  Detail: \(err.detail)")
            if let field = err.field { lines.append("  Field: \(field)") }
            if let code = err.code { lines.append("  Code: \(code)") }
            return lines.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(AppColors.warningRed)
                    Text("Save Errors (\(errors.count))")
                        .font(.title2.bold())
                        .foregroundStyle(AppColors.textPrimary)
                }
                Spacer()
                Button {
                    onDismiss()
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(AppColors.textTertiary)
                }
                .buttonStyle(.plain)
            }
            .padding(20)

            AppColors.divider.frame(height: 1)

            // Error list
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(errors) { err in
                        errorCard(err)
                    }
                }
                .padding(20)
            }

            AppColors.divider.frame(height: 1)

            // Footer
            HStack {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(summaryText, forType: .string)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc")
                        Text("Copy Summary")
                    }
                    .font(.callout.weight(.medium))
                    .foregroundStyle(AppColors.selectedBlue)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(AppColors.selectedBlue.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    onDismiss()
                    dismiss()
                } label: {
                    Text("Dismiss")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(AppColors.selectedBlue)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
            .padding(20)
        }
        .frame(width: 520, height: 520)
        .background(AppColors.cardBg)
    }

    private func errorCard(_ err: SaveError) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(LocaleHelper.flagEmoji(for: err.locale))
                    .font(.title3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(LocaleHelper.displayName(for: err.locale))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(AppColors.textPrimary)
                    Text(err.locale)
                        .font(.caption2)
                        .foregroundStyle(AppColors.textTertiary)
                }
                Spacer()
                if let field = err.field {
                    Text(field)
                        .font(.caption2.monospaced())
                        .foregroundStyle(AppColors.warningRed)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(AppColors.warningRed.opacity(0.15))
                        .clipShape(Capsule())
                }
            }

            Text(err.title)
                .font(.callout.weight(.medium))
                .foregroundStyle(AppColors.warningRed)

            Text(err.detail)
                .font(.caption)
                .foregroundStyle(AppColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if let code = err.code {
                Text(code)
                    .font(.caption2.monospaced())
                    .foregroundStyle(AppColors.textTertiary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.warningRed.opacity(0.08))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(AppColors.warningRed.opacity(0.3), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
