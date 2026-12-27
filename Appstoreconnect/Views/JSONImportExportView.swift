import SwiftUI
import UniformTypeIdentifiers

struct JSONImportExportView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var viewModel: LocalizationEditorViewModel
    @State private var selectedTab = 0
    @State private var importText = ""
    @State private var parseResult: ParseResult?
    @State private var parseError: String?
    @State private var exportScope: ExportScope = .metadata
    @State private var copiedToClipboard = false
    @State private var appliedCount: Int?
    @State private var copiedExample = false
    @State private var showLocaleList = false
    @State private var copiedLocaleArray = false

    private enum ExportScope: String, CaseIterable, Identifiable {
        case metadata = "App Metadata"
        case allFields = "All Fields"
        var id: String { rawValue }
    }

    private enum ParseResult {
        case success(ImportBundle)
    }

    private static let exampleJSON = """
    {
      "app": {
        "primaryCategory": "HEALTH_AND_FITNESS",
        "secondaryCategory": "SPORTS",
        "contentRightsDeclaration": "DOES_NOT_USE_THIRD_PARTY_CONTENT",
        "copyright": "2026 Your Name",
        "releaseType": "AFTER_APPROVAL",
        "ageRating": {
          "alcoholTobaccoOrDrugUseOrReferences": "NONE",
          "contests": "NONE",
          "gamblingSimulated": "NONE",
          "horrorOrFearThemes": "NONE",
          "matureOrSuggestiveThemes": "NONE",
          "medicalOrTreatmentInformation": "NONE",
          "profanityOrCrudeHumor": "NONE",
          "sexualContentGraphicAndNudity": "NONE",
          "sexualContentOrNudity": "NONE",
          "violenceCartoonOrFantasy": "NONE",
          "violenceRealistic": "NONE",
          "violenceRealisticProlongedGraphicOrSadistic": "NONE",
          "gunsOrOtherWeapons": "NONE",
          "gambling": false,
          "lootBox": false,
          "unrestrictedWebAccess": false,
          "userGeneratedContent": false,
          "messagingAndChat": false,
          "socialMedia": false,
          "advertising": false,
          "parentalControls": false,
          "ageAssurance": false,
          "healthOrWellnessTopics": true
        }
      },
      "localizations": {
        "en-US": {
          "name": "My App",
          "subtitle": "Short tagline",
          "promotionalText": "Try our new feature!",
          "description": "Full app description here",
          "keywords": "app,productivity,tool",
          "whatsNew": "Bug fixes and improvements",
          "supportUrl": "https://example.com/support",
          "marketingUrl": "https://example.com",
          "privacyPolicyUrl": "https://example.com/privacy",
          "privacyChoicesUrl": "https://example.com/privacy-choices"
        },
        "de-DE": {
          "name": "Meine App",
          "subtitle": "Kurzer Slogan",
          "description": "Vollständige App-Beschreibung",
          "keywords": "app,produktivität,tool"
        }
      }
    }
    """

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            AppColors.divider.frame(height: 1)
            tabBar
            AppColors.divider.frame(height: 1)

            if selectedTab == 0 {
                importTab
            } else {
                exportTab
            }
        }
        .frame(width: 700, height: 700)
        .background(AppColors.cardBg)
    }

    private var exportText: String {
        switch exportScope {
        case .metadata:
            return JSONImportExportService.exportMetadataJSON(
                appName: viewModel.appName,
                version: viewModel.selectedVersion?.attributes.versionString,
                platform: viewModel.platform.label,
                localizations: viewModel.localizations,
                appInfo: viewModel.appInfoLocalizations
            )
        case .allFields:
            return JSONImportExportService.exportJSON(
                localizations: viewModel.localizations,
                appInfo: viewModel.appInfoLocalizations
            )
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            HStack(spacing: 8) {
                Image(systemName: "square.and.arrow.down.on.square")
                    .font(.title3)
                    .foregroundStyle(AppColors.selectedBlue)
                Text("JSON Import / Export")
                    .font(.title2.bold())
                    .foregroundStyle(AppColors.textPrimary)
            }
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
    }

    // MARK: - Tab Bar

    private var tabBar: some View {
        HStack(spacing: 0) {
            tabButton(title: "Import", icon: "square.and.arrow.down", index: 0)
            tabButton(title: "Export", icon: "square.and.arrow.up", index: 1)
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private func tabButton(title: String, icon: String, index: Int) -> some View {
        Button {
            selectedTab = index
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption)
                Text(title)
                    .font(.callout.weight(.medium))
            }
            .foregroundStyle(selectedTab == index ? AppColors.selectedBlue : AppColors.textSecondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                selectedTab == index
                    ? AppColors.selectedBlue.opacity(0.15)
                    : Color.clear
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Import Tab

    private var importTab: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Instructions
                    instructionsSection

                    // Example JSON
                    exampleJSONSection

                    // Supported Locales
                    supportedLocalesSection

                    AppColors.divider.frame(height: 1)

                    // Text editor
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("JSON Input")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppColors.textSecondary)
                            Spacer()
                            Button {
                                loadFromFile()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "folder")
                                    Text("Load from File")
                                }
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppColors.selectedBlue)
                            }
                            .buttonStyle(.plain)
                        }

                        TextEditor(text: $importText)
                            .font(.system(.caption, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .padding(10)
                            .background(AppColors.inputBg)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .frame(minHeight: 140)
                            .onChange(of: importText) {
                                validateImport()
                            }
                    }

                    // Validation result
                    if let error = parseError {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(AppColors.warningRed)
                                .font(.callout)
                            Text(error)
                                .foregroundStyle(AppColors.warningRed)
                                .font(.caption)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppColors.warningRed.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    if case .success(let data) = parseResult {
                        importPreview(data)
                    }
                }
                .padding(24)
            }

            // Pinned bottom bar
            importBottomBar
        }
    }

    private var importBottomBar: some View {
        VStack(spacing: 0) {
            AppColors.divider.frame(height: 1)
            HStack {
                if let count = appliedCount {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(AppColors.activeGreen)
                        Text("Applied \(count) change\(count == 1 ? "" : "s"). Save Changes to push to App Store Connect.")
                            .foregroundStyle(AppColors.activeGreen)
                    }
                    .font(.caption)
                }

                Spacer()
                Button {
                    applyImport()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                        Text("Apply")
                    }
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(parseResult != nil ? AppColors.selectedBlue : AppColors.selectedBlue.opacity(0.4))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(parseResult == nil)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .background(AppColors.cardBg)
        }
    }

    // MARK: - Instructions Section

    private var instructionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(AppColors.selectedBlue)
                    .font(.callout)
                Text("How to use")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(AppColors.textPrimary)
            }

            VStack(alignment: .leading, spacing: 4) {
                instructionRow("1", "\"app\": settings for the whole app — categories, content rights, copyright, release type, age rating")
                instructionRow("2", "\"localizations\": locale codes (e.g. \"en-US\") with name, subtitle, description, keywords, URLs…")
                instructionRow("3", "Include only the fields you want to update — both sections are optional")
                instructionRow("4", "Paste or load the JSON, click Apply, then Save to push everything to App Store Connect")
            }

            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(AppColors.warningOrange)
                    .font(.caption2)
                Text("All fields are optional. If you skip a field, it will not be changed in App Store Connect. App Privacy (data collection answers) and Pricing can't be set through Apple's API — fill those in App Store Connect.")
                    .font(.caption)
                    .foregroundStyle(AppColors.warningOrange)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColors.warningOrange.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private func instructionRow(_ number: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(number)
                .font(.caption2.weight(.bold))
                .foregroundStyle(AppColors.selectedBlue)
                .frame(width: 16, height: 16)
                .background(AppColors.selectedBlue.opacity(0.15))
                .clipShape(Circle())
            Text(text)
                .font(.caption)
                .foregroundStyle(AppColors.textSecondary)
        }
    }

    // MARK: - Example JSON Section

    private var exampleJSONSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Example JSON")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppColors.textSecondary)
                Spacer()
                HStack(spacing: 12) {
                    if copiedExample {
                        HStack(spacing: 3) {
                            Image(systemName: "checkmark")
                            Text("Copied!")
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(AppColors.activeGreen)
                        .transition(.opacity)
                    }
                    Button {
                        copyExample()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.on.doc")
                            Text("Copy Example")
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppColors.selectedBlue)
                    }
                    .buttonStyle(.plain)

                    Button {
                        importText = Self.exampleJSON
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.down.doc")
                            Text("Use as Template")
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppColors.selectedBlue)
                    }
                    .buttonStyle(.plain)
                }
            }

            Text(Self.exampleJSON)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(AppColors.textSecondary)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppColors.inputBg)
                .clipShape(RoundedRectangle(cornerRadius: 8))

            // Field limits reference
            VStack(alignment: .leading, spacing: 3) {
                Text("Field limits:")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(AppColors.textTertiary)
                HStack(spacing: 12) {
                    fieldLimitLabel("name", 30)
                    fieldLimitLabel("subtitle", 30)
                    fieldLimitLabel("keywords", 100)
                    fieldLimitLabel("promotionalText", 170)
                }
                HStack(spacing: 12) {
                    fieldLimitLabel("whatsNew", 4000)
                    fieldLimitLabel("description", 4000)
                    Text("supportUrl, marketingUrl, privacyPolicyUrl, privacyChoicesUrl — no limit")
                        .font(.caption2)
                        .foregroundStyle(AppColors.textTertiary)
                }
                Text("app values — categories: \(AppSettingsImport.categories.sorted().joined(separator: ", ")) (or GAMES_… subcategory, \"\" clears secondary) · contentRightsDeclaration: USES_THIRD_PARTY_CONTENT / DOES_NOT_USE_THIRD_PARTY_CONTENT · releaseType: MANUAL / AFTER_APPROVAL / SCHEDULED (+ earliestReleaseDate) · ageRating: only the answers you change — the rest are kept from App Store Connect (NONE / INFREQUENT_OR_MILD / FREQUENT_OR_INTENSE, true/false)")
                    .font(.caption2)
                    .foregroundStyle(AppColors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func fieldLimitLabel(_ field: String, _ limit: Int) -> some View {
        HStack(spacing: 2) {
            Text(field)
                .font(.caption2.weight(.medium))
                .foregroundStyle(AppColors.textSecondary)
            Text("(\(limit))")
                .font(.caption2)
                .foregroundStyle(AppColors.textTertiary)
        }
    }

    // MARK: - Supported Locales Section

    private var supportedLocalesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showLocaleList.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: showLocaleList ? "chevron.down" : "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(AppColors.textTertiary)
                        .frame(width: 10)
                    Text("Supported locale codes (\(LocaleHelper.appStoreLocales.count))")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppColors.textSecondary)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showLocaleList {
                VStack(alignment: .leading, spacing: 8) {
                    localeGrid

                    AppColors.divider.frame(height: 1)

                    HStack {
                        if copiedLocaleArray {
                            HStack(spacing: 3) {
                                Image(systemName: "checkmark")
                                Text("Copied!")
                            }
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(AppColors.activeGreen)
                            .transition(.opacity)
                        }
                        Spacer()
                        Button {
                            copyLocaleArray()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "doc.on.doc")
                                Text("Copy All Locale Codes")
                            }
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(AppColors.selectedBlue)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(10)
                .background(AppColors.inputBg)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var localeGrid: some View {
        let columns = [
            GridItem(.flexible(), alignment: .leading),
            GridItem(.flexible(), alignment: .leading),
            GridItem(.flexible(), alignment: .leading),
        ]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
            ForEach(LocaleHelper.appStoreLocales, id: \.self) { locale in
                HStack(spacing: 4) {
                    Text(LocaleHelper.flagEmoji(for: locale))
                        .font(.caption2)
                    Text(locale)
                        .font(.system(.caption2, design: .monospaced).weight(.medium))
                        .foregroundStyle(AppColors.textPrimary)
                    Text(LocaleHelper.displayName(for: locale))
                        .font(.caption2)
                        .foregroundStyle(AppColors.textTertiary)
                        .lineLimit(1)
                }
            }
        }
    }

    // MARK: - Import Preview

    private func importPreview(_ bundle: ImportBundle) -> some View {
        let data = bundle.localizations
        let knownLocales = Set(viewModel.localizations.map(\.locale))
            .union(viewModel.appInfoLocalizations.map(\.locale))
        let matchingLocales = data.keys.filter { knownLocales.contains($0) }.sorted()
        let skippedLocales = data.keys.filter { !knownLocales.contains($0) }.sorted()

        let allFields = matchingLocales.flatMap { data[$0]?.presentFieldNames ?? [] }
        let uniqueFields = Array(Set(allFields)).sorted()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(AppColors.activeGreen)
                Text("Valid JSON")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(AppColors.textPrimary)
                Spacer()
                Text("\(matchingLocales.count) locale\(matchingLocales.count == 1 ? "" : "s")")
                    .font(.caption2)
                    .foregroundStyle(AppColors.selectedBlue)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(AppColors.selectedBlue.opacity(0.15))
                    .clipShape(Capsule())
            }

            if !uniqueFields.isEmpty {
                HStack(spacing: 4) {
                    Text("Fields:")
                        .font(.caption2)
                        .foregroundStyle(AppColors.textTertiary)
                    ForEach(uniqueFields, id: \.self) { field in
                        Text(field)
                            .font(.caption2)
                            .foregroundStyle(AppColors.textSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(AppColors.inputBg)
                            .clipShape(Capsule())
                    }
                }
            }

            if let app = bundle.app, app.hasAnyField {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "app.badge")
                        .font(.caption)
                        .foregroundStyle(AppColors.selectedBlue)
                    Text("app")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppColors.textPrimary)
                    Text(app.presentFieldNames.joined(separator: " · "))
                        .font(.caption2)
                        .foregroundStyle(AppColors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
            }

            // Per-locale breakdown
            ForEach(matchingLocales, id: \.self) { locale in
                if let loc = data[locale] {
                    HStack(spacing: 8) {
                        Text(LocaleHelper.flagEmoji(for: locale))
                            .font(.caption)
                        Text(locale)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AppColors.textPrimary)
                        ForEach(loc.presentFieldNames, id: \.self) { field in
                            Image(systemName: "checkmark")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(AppColors.activeGreen)
                            Text(field)
                                .font(.caption2)
                                .foregroundStyle(AppColors.textTertiary)
                        }
                        Spacer()
                    }
                }
            }

            if !skippedLocales.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.right.circle")
                        .font(.caption2)
                        .foregroundStyle(AppColors.warningOrange)
                    Text("Skipped (not in app): \(skippedLocales.joined(separator: ", "))")
                        .font(.caption2)
                        .foregroundStyle(AppColors.warningOrange)
                }
            }
        }
        .padding(12)
        .background(AppColors.activeGreen.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Export Tab

    private var exportTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("", selection: $exportScope) {
                    ForEach(ExportScope.allCases) { scope in
                        Text(scope.rawValue).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 260)

                Text(exportScope == .metadata
                     ? "App name, subtitle, description and keywords for every locale. Can be re-imported as-is."
                     : "Current localizations as JSON. Copy or save to use as a template for importing.")
                    .font(.caption)
                    .foregroundStyle(AppColors.textSecondary)

                TextEditor(text: .constant(exportText))
                    .font(.system(.caption, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(AppColors.inputBg)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .frame(minHeight: 300)

                HStack {
                    Button {
                        saveToFile()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "folder")
                            Text("Save to File")
                        }
                        .font(.callout.weight(.medium))
                        .foregroundStyle(AppColors.textSecondary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(AppColors.inputBg)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    if copiedToClipboard {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark")
                            Text("Copied!")
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppColors.activeGreen)
                        .transition(.opacity)
                    }

                    Button {
                        copyToClipboard()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.on.doc")
                            Text("Copy to Clipboard")
                        }
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(AppColors.selectedBlue)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(24)
        }
    }

    // MARK: - Actions

    private func validateImport() {
        let trimmed = importText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            parseResult = nil
            parseError = nil
            return
        }

        do {
            let data = try JSONImportExportService.parseJSON(trimmed)
            parseResult = .success(data)
            parseError = nil
        } catch {
            parseResult = nil
            parseError = error.localizedDescription
        }
    }

    private func applyImport() {
        guard case .success(let data) = parseResult else { return }
        var count = viewModel.applyImportedLocalizations(data.localizations)
        if let app = data.app, app.hasAnyField {
            viewModel.pendingAppSettings = viewModel.pendingAppSettings?.merging(app) ?? app
            count += app.presentFieldNames.count
        }
        appliedCount = count
    }

    private func loadFromFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Select a JSON file with localization data"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            importText = try String(contentsOf: url, encoding: .utf8)
            validateImport()
        } catch {
            parseError = "Could not read file: \(error.localizedDescription)"
        }
    }

    private func saveToFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.json]
        panel.nameFieldStringValue = exportScope == .metadata
            ? "\(viewModel.appName)-metadata.json"
            : "localizations.json"
        panel.message = "Save localizations JSON"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try exportText.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            viewModel.errorMessage = "Could not save file: \(error.localizedDescription)"
        }
    }

    private func copyLocaleArray() {
        let array = LocaleHelper.appStoreLocales.map { "\"\($0)\"" }.joined(separator: ", ")
        let text = "[\(array)]"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation {
            copiedLocaleArray = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            withAnimation {
                copiedLocaleArray = false
            }
        }
    }

    private func copyExample() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.exampleJSON, forType: .string)
        withAnimation {
            copiedExample = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            withAnimation {
                copiedExample = false
            }
        }
    }

    private func copyToClipboard() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(exportText, forType: .string)
        withAnimation {
            copiedToClipboard = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            withAnimation {
                copiedToClipboard = false
            }
        }
    }
}
