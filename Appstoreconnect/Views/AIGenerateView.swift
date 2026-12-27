import SwiftUI

struct AIGenerateView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var viewModel: LocalizationEditorViewModel
    @State private var sourceText = ""
    @State private var customPrompt = ""
    @State private var isGenerating = false
    @State private var errorMessage: String?
    @State private var whatsNewResults: [String: String]?
    @State private var promoResults: [String: String]?
    @State private var showPromptField = false
    @State private var generatePromoText = false
    @State private var selectedLocales: Set<String> = []

    private var sourceLocale: String {
        let locales = viewModel.localizations.map(\.locale)
        if locales.contains("en-US") { return "en-US" }
        if locales.contains("en-GB") { return "en-GB" }
        if let enLocale = locales.first(where: { $0.hasPrefix("en") }) { return enLocale }
        return locales.first ?? "en-US"
    }

    private var allTargetLocales: [String] {
        viewModel.localizations
            .map(\.locale)
            .filter { $0 != sourceLocale }
            .sorted()
    }

    private var activeTargetLocales: [String] {
        allTargetLocales.filter { selectedLocales.contains($0) }
    }

    private var allSelected: Bool {
        !allTargetLocales.isEmpty && Set(allTargetLocales).isSubset(of: selectedLocales)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            AppColors.divider.frame(height: 1)

            if let whatsNewResults {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        resultsContent(whatsNewResults)
                    }
                    .padding(24)
                }
                resultsBottomBar(whatsNewResults)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        inputFormContent
                    }
                    .padding(24)
                }
                generateBottomBar
            }
        }
        .frame(width: 660, height: 620)
        .background(AppColors.cardBg)
        .onAppear {
            if let sourceLoc = viewModel.localizations.first(where: { $0.locale == sourceLocale }) {
                sourceText = sourceLoc.whatsNew
            }
            selectedLocales = Set(allTargetLocales)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            HStack(spacing: 8) {
                Image(systemName: "wand.and.stars")
                    .font(.title3)
                    .foregroundStyle(AppColors.selectedBlue)
                Text("AI Generate What's New")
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

    // MARK: - Input Form (scrollable content)

    private var inputFormContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Write your English \"What's New\" text. Gemini AI will translate it into the selected languages.")
                .font(.callout)
                .foregroundStyle(AppColors.textSecondary)

            // Source text
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Source Text (\(sourceLocale))")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppColors.textSecondary)
                    Spacer()
                    Text("\(sourceText.count)/4000")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(sourceText.count > 4000 ? AppColors.warningRed : AppColors.textTertiary)
                }
                TextEditor(text: $sourceText)
                    .font(.system(.body, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(AppColors.inputBg)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .frame(minHeight: 100)
            }

            // Generate Promotional Text toggle
            Button {
                generatePromoText.toggle()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: generatePromoText ? "checkmark.square.fill" : "square")
                        .foregroundStyle(generatePromoText ? AppColors.selectedBlue : AppColors.textTertiary)
                        .font(.callout)
                    Text("Also generate Promotional Text")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppColors.textPrimary)
                    Text("(based on What's New, max 170 chars)")
                        .font(.caption2)
                        .foregroundStyle(AppColors.textTertiary)
                }
            }
            .buttonStyle(.plain)

            // Custom prompt toggle + field
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showPromptField.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: showPromptField ? "chevron.down" : "chevron.right")
                            .font(.caption2)
                        Image(systemName: "text.bubble")
                            .font(.caption)
                        Text("Custom Instructions")
                            .font(.caption.weight(.medium))
                        if !customPrompt.isEmpty {
                            Circle()
                                .fill(AppColors.selectedBlue)
                                .frame(width: 6, height: 6)
                        }
                        Spacer()
                    }
                    .foregroundStyle(AppColors.textSecondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showPromptField {
                    TextEditor(text: $customPrompt)
                        .font(.system(.caption, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(10)
                        .background(AppColors.inputBg)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .frame(minHeight: 60)
                    Text("e.g. \"Use a casual, friendly tone\" or \"This app is a fitness tracker\" or \"Keep bullet points short\"")
                        .font(.caption2)
                        .foregroundStyle(AppColors.textTertiary)
                }
            }

            // Target languages
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Target Languages (\(activeTargetLocales.count)/\(allTargetLocales.count))")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppColors.textSecondary)
                    Spacer()
                    Button {
                        if allSelected {
                            selectedLocales = []
                        } else {
                            selectedLocales = Set(allTargetLocales)
                        }
                    } label: {
                        Text(allSelected ? "Unmark All" : "Mark All")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AppColors.selectedBlue)
                    }
                    .buttonStyle(.plain)
                }

                WrappingHStack(items: allTargetLocales) { locale in
                    Button {
                        if selectedLocales.contains(locale) {
                            selectedLocales.remove(locale)
                        } else {
                            selectedLocales.insert(locale)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(LocaleHelper.flagEmoji(for: locale))
                                .font(.caption2)
                            Text(locale)
                                .font(.caption2)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            selectedLocales.contains(locale)
                                ? AppColors.selectedBlue.opacity(0.2)
                                : AppColors.inputBg
                        )
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    selectedLocales.contains(locale)
                                        ? AppColors.selectedBlue
                                        : Color.clear,
                                    lineWidth: 1
                                )
                        )
                        .foregroundStyle(
                            selectedLocales.contains(locale)
                                ? AppColors.textPrimary
                                : AppColors.textTertiary
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            // Error
            if let errorMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(AppColors.warningOrange)
                        .font(.callout)
                    Text(errorMessage)
                        .foregroundStyle(AppColors.warningOrange)
                        .font(.caption)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppColors.warningOrange.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    // MARK: - Generate Bottom Bar (pinned)

    private var generateBottomBar: some View {
        VStack(spacing: 0) {
            AppColors.divider.frame(height: 1)
            HStack {
                Spacer()
                Button {
                    Task { await generate() }
                } label: {
                    HStack(spacing: 6) {
                        if isGenerating {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "wand.and.stars")
                        }
                        Text(isGenerating ? "Generating..." : "Generate & Translate")
                    }
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(canGenerate ? AppColors.selectedBlue : AppColors.selectedBlue.opacity(0.4))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(!canGenerate)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .background(AppColors.cardBg)
        }
    }

    // MARK: - Results Content (scrollable)

    private func resultsContent(_ translations: [String: String]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(AppColors.activeGreen)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Generated \(translations.count) translations")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(AppColors.textPrimary)
                    if promoResults != nil {
                        Text("+ Promotional Text included")
                            .font(.caption2)
                            .foregroundStyle(AppColors.selectedBlue)
                    }
                }
                Spacer()
            }

            // Per-language results
            ForEach(activeTargetLocales.filter { translations[$0] != nil }, id: \.self) { locale in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(LocaleHelper.flagEmoji(for: locale))
                            .font(.callout)
                        Text(LocaleHelper.displayName(for: locale))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AppColors.textPrimary)
                        Text(locale)
                            .font(.caption2)
                            .foregroundStyle(AppColors.textTertiary)
                        Spacer()
                        Text("\(translations[locale]?.count ?? 0)/4000")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(AppColors.textTertiary)
                    }
                    Text(translations[locale] ?? "")
                        .font(.caption)
                        .foregroundStyle(AppColors.textSecondary)
                        .lineLimit(3)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppColors.inputBg)
                        .clipShape(RoundedRectangle(cornerRadius: 6))

                    if let promo = promoResults?[locale] {
                        HStack(spacing: 4) {
                            Image(systemName: "megaphone.fill")
                                .font(.caption2)
                                .foregroundStyle(AppColors.selectedBlue)
                            Text("Promo:")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(AppColors.selectedBlue)
                            Text(promo)
                                .font(.caption2)
                                .foregroundStyle(AppColors.textSecondary)
                                .lineLimit(2)
                            Spacer()
                            Text("\(promo.count)/170")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(promo.count > 170 ? AppColors.warningRed : AppColors.textTertiary)
                        }
                        .padding(8)
                        .background(AppColors.selectedBlue.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
    }

    // MARK: - Results Bottom Bar (pinned)

    private func resultsBottomBar(_ translations: [String: String]) -> some View {
        VStack(spacing: 0) {
            AppColors.divider.frame(height: 1)
            HStack {
                Button {
                    whatsNewResults = nil
                    promoResults = nil
                    errorMessage = nil
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.counterclockwise")
                        Text("Re-generate")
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

                Button {
                    viewModel.applyTranslations(translations)
                    viewModel.applyTranslations([sourceLocale: sourceText])
                    if let promo = promoResults {
                        viewModel.applyPromotionalTexts(promo)
                    }
                    dismiss()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                        Text("Apply All")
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
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .background(AppColors.cardBg)
        }
    }

    // MARK: - Logic

    private var canGenerate: Bool {
        !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isGenerating
            && !activeTargetLocales.isEmpty
    }

    private func generate() async {
        isGenerating = true
        errorMessage = nil
        do {
            let result = try await GeminiService.generateTranslationsAndPromo(
                sourceText: sourceText,
                sourceLocale: sourceLocale,
                targetLocales: activeTargetLocales,
                includePromotionalText: generatePromoText,
                customPrompt: customPrompt
            )
            whatsNewResults = result.whatsNew
            promoResults = result.promotionalText.isEmpty ? nil : result.promotionalText
        } catch {
            errorMessage = error.localizedDescription
        }
        isGenerating = false
    }
}

// MARK: - Wrapping HStack

private struct WrappingHStack<Item: Hashable, Content: View>: View {
    let items: [Item]
    let content: (Item) -> Content

    @State private var totalHeight: CGFloat = .zero

    var body: some View {
        GeometryReader { geometry in
            generateContent(in: geometry)
        }
        .frame(height: totalHeight)
    }

    private func generateContent(in geometry: GeometryProxy) -> some View {
        var width: CGFloat = 0
        var height: CGFloat = 0

        return ZStack(alignment: .topLeading) {
            ForEach(items, id: \.self) { item in
                content(item)
                    .padding(.trailing, 4)
                    .padding(.bottom, 4)
                    .alignmentGuide(.leading) { d in
                        if abs(width - d.width) > geometry.size.width {
                            width = 0
                            height -= d.height + 4
                        }
                        let result = width
                        if item == items.last {
                            width = 0
                        } else {
                            width -= d.width
                        }
                        return result
                    }
                    .alignmentGuide(.top) { _ in
                        let result = height
                        if item == items.last {
                            height = 0
                        }
                        return result
                    }
            }
        }
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: HeightPreferenceKey.self, value: geo.size.height)
            }
        )
        .onPreferenceChange(HeightPreferenceKey.self) { totalHeight = $0 }
    }
}

private struct HeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
