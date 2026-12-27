import SwiftUI
import Charts
import UniformTypeIdentifiers

/// Keyword rank tracker. Keywords are kept per localization — the same split App Store Connect
/// uses for its keyword field — and every term is measured in a storefront: where the app ranks,
/// how popular the term is, and how contested it is.
/// The three jobs of the ASO section: measure ranks, improve the keyword field, judge past changes.
enum ASOMode: String, CaseIterable, Identifiable {
    case track, optimize, history
    var id: String { rawValue }
    var label: String {
        switch self {
        case .track: return "Track"
        case .optimize: return "Optimize"
        case .history: return "History"
        }
    }
    var icon: String {
        switch self {
        case .track: return "list.number"
        case .optimize: return "wand.and.stars"
        case .history: return "clock.arrow.circlepath"
        }
    }
}

struct ASODetailView: View {
    @Bindable var viewModel: ASOViewModel
    var optimizer: ASOOptimizerViewModel
    var app: AppResource

    @AppStorage("asoMode") private var mode: ASOMode = .track

    @State private var confirmClearAll = false
    @State private var showPasteSheet = false
    @State private var pasteText = ""
    @State private var pasteLocale = ""
    @State private var expandedKeyword: UUID?
    @State private var draggingRegion: String?
    @FocusState private var addFieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            AppColors.divider.frame(height: 1)
            marketStrip
            AppColors.divider.frame(height: 1)

            switch mode {
            case .track:
                categoryStrip
                AppColors.divider.frame(height: 1)
                addBar
                AppColors.divider.frame(height: 1)

                if let error = viewModel.errorMessage {
                    errorBanner(error)
                }

                ascKeywordPanel
                suggestionsSection

                if viewModel.keywords.isEmpty {
                    emptyState
                } else {
                    summaryStrip
                    AppColors.divider.frame(height: 1)
                    keywordList
                }
            case .optimize:
                ASOOptimizeView(optimizer: optimizer)
            case .history:
                ASOHistoryView(optimizer: optimizer)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.windowBg)
        // Read the live keyword fields, then fill in positions we've never measured in this
        // storefront. Cached terms are left alone, so re-opening the tab costs nothing.
        .task {
            // Chart standings don't depend on the keyword list, so they load alongside it.
            async let charts: Void = viewModel.checkCategoryRanks()
            await viewModel.loadStoreKeywords()
            guard !Task.isCancelled else { return }
            await viewModel.checkMissing()
            // One full re-check a day builds the rank history that verdicts and version
            // comparisons are judged on.
            if let last = viewModel.lastCheckedAt, Date().timeIntervalSince(last) > 20 * 3600 {
                await viewModel.checkAll()
            }
            await charts
        }
        .onChange(of: viewModel.region) {
            expandedKeyword = nil
            // Suggestions are language- and market-specific; they don't carry over.
            viewModel.clearSuggestions()
            Task { await viewModel.checkCategoryRanks() }
            Task {
                await viewModel.checkMissing()
                if viewModel.showSuggestions { await viewModel.loadSuggestions() }
            }
        }
        .sheet(isPresented: $showPasteSheet) { pasteSheet }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "app.fill")
                        .foregroundStyle(AppColors.selectedBlue)
                    Text(app.attributes.name)
                        .font(.callout)
                        .foregroundStyle(AppColors.textSecondary)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                    Text("ASO")
                        .font(.callout)
                        .foregroundStyle(AppColors.textSecondary)
                }
                HStack(spacing: 10) {
                    Text(mode == .track ? "Keyword Rankings" : mode == .optimize ? "Keyword Optimizer" : "Keyword History")
                        .font(.title.bold())
                        .foregroundStyle(AppColors.textPrimary)
                    if viewModel.netChange != 0 {
                        let up = viewModel.netChange > 0
                        HStack(spacing: 3) {
                            Image(systemName: up ? "arrow.up" : "arrow.down")
                                .font(.system(size: 9, weight: .bold))
                            Text("\(abs(viewModel.netChange)) places")
                                .font(.caption.bold())
                        }
                        .foregroundStyle(up ? AppColors.activeGreen : AppColors.warningRed)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background((up ? AppColors.activeGreen : AppColors.warningRed).opacity(0.12))
                        .clipShape(Capsule())
                        .help("Net movement across every keyword since the previous check")
                    }
                    if let checked = viewModel.lastCheckedAt {
                        Text("updated \(checked, format: .relative(presentation: .named))")
                            .font(.caption)
                            .foregroundStyle(AppColors.textTertiary)
                    }
                }
            }

            Spacer()

            Picker("Mode", selection: $mode) {
                ForEach(ASOMode.allCases) { item in
                    Label(item.label, systemImage: item.icon).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(.trailing, 8)

            if viewModel.isChecking {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Checking \(viewModel.checkedCount)/\(viewModel.totalToCheck)…")
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                        .monospacedDigit()
                }
            } else if viewModel.isLoadingStoreKeywords {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading App Store keywords…")
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                }
            }

            Button {
                Task {
                    optimizer.invalidate()
                    async let context: Void = optimizer.reloadInvalidated()
                    await viewModel.reload()
                    await context
                }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.callout)
                    .foregroundStyle(AppColors.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(AppColors.cardBg)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .help("Re-read App Store keywords and re-check every rank")
            .disabled(viewModel.isChecking)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .background(AppColors.sidebarBg)
    }

    /// The app's localizations, plus the one in use if it isn't among them (yet).
    private var pickerLocales: [String] {
        var locales = viewModel.availableLocales
        if !locales.contains(viewModel.selectedLocale) {
            locales.insert(viewModel.selectedLocale, at: 0)
        }
        return locales
    }

    // MARK: - Market strip

    /// Storefronts worth putting one click away in the add menu; the rest live in the submenu.
    private static let popularRegions = [
        "US", "GB", "CA", "AU", "DE", "FR", "IT", "ES", "NL", "PL",
        "UA", "TR", "BR", "MX", "JP", "KR", "CN", "IN", "SA", "AE",
    ]

    private var marketStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Text("MARKET")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(AppColors.textTertiary)
                    .padding(.trailing, 2)

                ForEach(viewModel.displayedMarkets, id: \.self) { region in
                    regionChip(region)
                }

                addRegionMenu

                if !viewModel.unreachableLocales.isEmpty {
                    Text(viewModel.unreachableLocales.joined(separator: ", "))
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(AppColors.textTertiary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(AppColors.inputBg)
                        .clipShape(Capsule())
                        .help("Apple's public storefront endpoints don't serve these localizations' markets, so their keywords can't be ranked.")
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
        }
        .background(AppColors.sidebarBg)
    }

    /// One chip per market, labelled with the localization that market actually shows —
    /// France always means fr-FR, Germany always means de-DE.
    private func regionChip(_ region: String) -> some View {
        let isSelected = region == viewModel.region
        let pinned = viewModel.isPinned(region)
        let locale = viewModel.localeServing(region)
        let ownLocale = LocaleHelper.storefront(for: locale) == region
        return Button {
            select(region: region)
        } label: {
            HStack(spacing: 6) {
                Text(TerritoryHelper.flagEmoji(forRegion: region))
                    .font(.callout)
                Text(region)
                    .font(.caption.weight(isSelected ? .bold : .medium))
                    .foregroundStyle(isSelected ? AppColors.textPrimary : AppColors.textSecondary)
                Text(locale)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(ownLocale ? AppColors.textTertiary : AppColors.warningOrange)
                Text("(\(viewModel.keywordCount(for: locale)))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(isSelected ? AppColors.selectedBlue : AppColors.textTertiary)
                if !pinned {
                    Image(systemName: "pin.slash")
                        .font(.system(size: 8))
                        .foregroundStyle(AppColors.textTertiary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isSelected ? AppColors.selectedBlue.opacity(0.18) : AppColors.cardBg)
            .overlay(
                Capsule().stroke(isSelected ? AppColors.selectedBlue : Color.clear, lineWidth: 1.5)
            )
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(marketHelp(region: region, locale: locale, ownLocale: ownLocale, pinned: pinned))
        .contextMenu {
            if pinned {
                Button {
                    viewModel.unpin(region)
                } label: {
                    Label("Unpin \(TerritoryHelper.countryName(forRegion: region))", systemImage: "pin.slash")
                }
            } else {
                Button {
                    viewModel.pin(region)
                } label: {
                    Label("Pin \(TerritoryHelper.countryName(forRegion: region))", systemImage: "pin.fill")
                }
            }
        }
        .onDrag {
            draggingRegion = region
            return NSItemProvider(object: region as NSString)
        }
        .onDrop(
            of: [UTType.text],
            delegate: FavoriteReorderDelegate(
                targetAppID: region,
                favoriteIDs: $viewModel.favoriteRegions,
                draggingAppID: $draggingRegion
            )
        )
    }

    /// Adds a storefront to the strip — picking one both pins and switches to it.
    private var addRegionMenu: some View {
        Menu {
            if let suggested = LocaleHelper.storefront(for: viewModel.selectedLocale),
               !viewModel.isPinned(suggested) {
                Section("Matches \(viewModel.selectedLocale)") {
                    regionMenuButton(suggested)
                }
            }
            Section("Popular") {
                ForEach(Self.popularRegions.filter { !viewModel.isPinned($0) }, id: \.self) { region in
                    regionMenuButton(region)
                }
            }
            Menu("All storefronts") {
                ForEach(allRegionsSorted, id: \.self) { region in
                    regionMenuButton(region)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .bold))
                Text("Market")
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(AppColors.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(AppColors.cardBg)
            .clipShape(Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Pin another storefront to this strip")
    }

    private var allRegionsSorted: [String] {
        TerritoryHelper.storefronts.sorted {
            TerritoryHelper.countryName(forRegion: $0)
                .localizedCaseInsensitiveCompare(TerritoryHelper.countryName(forRegion: $1)) == .orderedAscending
        }
    }

    private func regionMenuButton(_ region: String) -> some View {
        Button {
            viewModel.pin(region)
            select(region: region)
        } label: {
            HStack {
                Text("\(TerritoryHelper.flagEmoji(forRegion: region))  \(TerritoryHelper.countryName(forRegion: region))")
                if viewModel.isPinned(region) {
                    Image(systemName: "pin.fill")
                }
            }
        }
    }

    private func marketHelp(region: String, locale: String, ownLocale: Bool, pinned: Bool) -> String {
        var text = "\(TerritoryHelper.countryName(forRegion: region)) — shows your \(locale) keywords"
        if !ownLocale {
            text += " (this storefront has no localization of its own, so it falls back to your primary language)"
        }
        if !pinned { text += ". Not pinned — right-click to keep it here" }
        return text
    }

    /// Switching market switches language with it; both facets move as one.
    private func select(region: String) {
        guard region != viewModel.region else { return }
        viewModel.region = region
    }

    // MARK: - Category charts

    /// Where the app itself sits on this storefront's top charts — the badge an app earns by
    /// breaking into a category's top 200, alongside its standing store-wide.
    private var categoryStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "trophy.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(AppColors.warningOrange)
                Text("CATEGORY RANKING · \(TerritoryHelper.countryName(forRegion: viewModel.region).uppercased())")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(AppColors.textSecondary)
                    .help("Apple's iPhone top charts for this storefront, \(TopCharts.depth) places deep")

                if viewModel.isCheckingCategories {
                    ProgressView().controlSize(.small).scaleEffect(0.7)
                } else if let checked = viewModel.categoryRanking?.checkedAt {
                    Text("updated \(checked, format: .relative(presentation: .named))")
                        .font(.system(size: 9))
                        .foregroundStyle(AppColors.textTertiary)
                }

                Spacer()

                if !viewModel.categoriesUnavailable {
                    Button {
                        Task { await viewModel.checkCategoryRanks(force: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(AppColors.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isCheckingCategories)
                    .help("Re-read this storefront's top charts")
                }
            }

            categoryBadges
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var categoryBadges: some View {
        if viewModel.categoriesUnavailable {
            Text("Apple doesn't publish readable top charts for \(TerritoryHelper.countryName(forRegion: viewModel.region)) — pick another market to see category standings.")
                .font(.caption)
                .foregroundStyle(AppColors.textTertiary)
        } else if let ranking = viewModel.categoryRanking {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ranking.standings) { standing in
                        CategoryBadge(standing: standing, checkedAt: ranking.checkedAt)
                    }
                    ForEach(ranking.unrankedGenres) { genre in
                        unrankedChip(genre)
                    }
                }
                .padding(.vertical, 1)
            }
        } else if !viewModel.isCheckingCategories {
            Text("Charts haven't been read for this market yet.")
                .font(.caption)
                .foregroundStyle(AppColors.textTertiary)
        }
    }

    /// A category the app is listed in but doesn't chart in — worth naming, so the absence reads
    /// as a measured result rather than missing data.
    private func unrankedChip(_ genre: StoreGenre) -> some View {
        HStack(spacing: 5) {
            Text(genre.name)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AppColors.textSecondary)
            Text("OUTSIDE TOP \(TopCharts.depth)")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(AppColors.textTertiary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(AppColors.cardBg, in: Capsule())
        .help("\(app.attributes.name) isn't in the top \(TopCharts.depth) of \(genre.name) in \(TerritoryHelper.countryName(forRegion: viewModel.region)) on any chart.")
    }

    // MARK: - Add bar

    private var addBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.callout)
                    .foregroundStyle(AppColors.textTertiary)
                TextField("Add keywords for \(viewModel.selectedLocale) — separate with commas", text: $viewModel.newKeywordText)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .focused($addFieldFocused)
                    .onSubmit(submitNewKeywords)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(AppColors.inputBg)
            .clipShape(Capsule())

            Button("Add", action: submitNewKeywords)
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.newKeywordText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            Button {
                pasteLocale = viewModel.selectedLocale
                pasteText = ""
                showPasteSheet = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "doc.on.clipboard")
                    Text("Paste")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppColors.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(AppColors.cardBg)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Paste a keyword string straight from App Store Connect")

            if !importableLocales.isEmpty {
                importMenu
            }

            Spacer()

            if !viewModel.keywords.isEmpty {
                Picker("Sort", selection: $viewModel.sort) {
                    ForEach(ASOSort.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
                .labelsHidden()
                .fixedSize()

                Button {
                    confirmClearAll = true
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                }
                .buttonStyle(.plain)
                .help("Remove every keyword tracked for this localization")
                .confirmationDialog(
                    "Remove all \(viewModel.keywords.count) keywords tracked for \(viewModel.selectedLocale)?",
                    isPresented: $confirmClearAll,
                    titleVisibility: .visible
                ) {
                    Button("Remove All", role: .destructive) { viewModel.removeAll() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Other localizations keep their own keyword lists.")
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(AppColors.sidebarBg)
    }

    private var importMenu: some View {
        Menu {
            if let field = viewModel.storeKeywords[viewModel.selectedLocale], !field.isEmpty {
                Button("Import \(viewModel.selectedLocale) keywords") {
                    viewModel.addKeywords(from: field)
                }
            }
            Button("Import every localization") {
                for locale in importableLocales {
                    viewModel.addKeywords(from: viewModel.storeKeywords[locale] ?? "", to: locale)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "square.and.arrow.down")
                Text("Import from App Store")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(AppColors.selectedBlue)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(AppColors.selectedBlue.opacity(0.12))
            .clipShape(Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Track the keyword fields already set on this app's localizations")
    }

    /// Localizations whose App Store keyword field isn't empty.
    private var importableLocales: [String] {
        viewModel.storeKeywords.filter { !$0.value.isEmpty }.keys.sorted()
    }

    private func submitNewKeywords() {
        let text = viewModel.newKeywordText
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        viewModel.addKeywords(from: text)
        viewModel.newKeywordText = ""
        addFieldFocused = true
    }

    // MARK: - App Store keyword field

    /// Mirrors the live keyword field for this localization, with its 100-character budget,
    /// and offers to track whatever isn't in the list yet.
    @ViewBuilder
    private var ascKeywordPanel: some View {
        let field = viewModel.storeKeywords[viewModel.selectedLocale] ?? ""
        if !field.isEmpty {
            let untracked = viewModel.untrackedStoreTerms(for: viewModel.selectedLocale)
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text("APP STORE KEYWORD FIELD · \(viewModel.selectedLocale.uppercased())")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(AppColors.textTertiary)
                        if let version = viewModel.keywordSourceVersion {
                            Text("v\(version)")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(AppColors.textTertiary)
                        }
                        Text("\(field.count)/\(ASOViewModel.keywordFieldLimit)")
                            .font(.system(size: 9, weight: .semibold).monospacedDigit())
                            .foregroundStyle(field.count > ASOViewModel.keywordFieldLimit ? AppColors.warningOrange : AppColors.textTertiary)
                    }
                    Text(field)
                        .font(.callout)
                        .foregroundStyle(AppColors.textSecondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                if untracked.isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill")
                        Text("All tracked")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppColors.activeGreen)
                } else {
                    Button {
                        viewModel.addKeywords(from: field)
                    } label: {
                        Text("Track \(untracked.count) new")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppColors.selectedBlue)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(AppColors.selectedBlue.opacity(0.12))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(untracked.joined(separator: ", "))
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColors.selectedBlue.opacity(0.06))
        }
    }

    // MARK: - Suggested keywords

    /// Keyword ideas mined from the App Store's own search suggestions for this market.
    private var suggestionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    viewModel.showSuggestions.toggle()
                    if viewModel.showSuggestions && viewModel.suggestions.isEmpty {
                        Task { await viewModel.loadSuggestions() }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: viewModel.showSuggestions ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                        Image(systemName: "sparkles")
                            .font(.caption)
                            .foregroundStyle(AppColors.selectedBlue)
                        Text("SUGGESTED KEYWORDS")
                            .font(.system(size: 9, weight: .bold))
                        Text("· \(TerritoryHelper.countryName(forRegion: viewModel.region).uppercased())")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(AppColors.textTertiary)
                        if !visibleSuggestions.isEmpty {
                            Text("\(visibleSuggestions.count)")
                                .font(.system(size: 9, weight: .bold).monospacedDigit())
                                .foregroundStyle(AppColors.selectedBlue)
                        }
                    }
                    .foregroundStyle(AppColors.textSecondary)
                }
                .buttonStyle(.plain)

                Spacer()

                if viewModel.showSuggestions {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption2)
                            .foregroundStyle(AppColors.textTertiary)
                        TextField("Explore a term…", text: $viewModel.suggestionSeed)
                            .textFieldStyle(.plain)
                            .font(.caption)
                            .frame(width: 150)
                            .onSubmit {
                                Task { await viewModel.loadSuggestions(seed: viewModel.suggestionSeed) }
                            }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(AppColors.inputBg)
                    .clipShape(Capsule())

                    if viewModel.isLoadingSuggestions {
                        ProgressView().controlSize(.small)
                    } else {
                        let unanalyzed = viewModel.suggestionTermsNeedingAnalysis().count
                        if unanalyzed > 0 && !viewModel.suggestions.isEmpty {
                            Button {
                                Task { await viewModel.analyzeSuggestions(limit: .max) }
                            } label: {
                                Text("Check \(unanalyzed) more")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppColors.textSecondary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 5)
                                    .background(AppColors.cardBg)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(viewModel.isChecking)
                            .help("Look up your position for the remaining ideas")
                        }

                        Button {
                            Task {
                                await viewModel.loadSuggestions(
                                    seed: viewModel.suggestionSeed.isEmpty ? nil : viewModel.suggestionSeed
                                )
                            }
                        } label: {
                            Text("Get ideas")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppColors.selectedBlue)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .background(AppColors.selectedBlue.opacity(0.12))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if viewModel.showSuggestions {
                suggestionsBody
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.sidebarBg.opacity(0.6))
    }

    /// Ideas not already tracked — a chip disappears the moment you add it.
    private var visibleSuggestions: [KeywordSuggestion] {
        let tracked = Set(viewModel.keywords.map { $0.term.lowercased() })
        return viewModel.suggestions.filter { !tracked.contains($0.term.lowercased()) }
    }

    @ViewBuilder
    private var suggestionsBody: some View {
        if viewModel.isLoadingSuggestions && visibleSuggestions.isEmpty {
            Text("Asking the App Store what people search for around your keywords…")
                .font(.caption)
                .foregroundStyle(AppColors.textTertiary)
        } else if visibleSuggestions.isEmpty {
            Text("No ideas yet. Track a keyword or two first, or type a term above — suggestions are built from what the \(TerritoryHelper.countryName(forRegion: viewModel.region)) App Store completes those terms with.")
                .font(.caption)
                .foregroundStyle(AppColors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 230, maximum: 340), spacing: 8, alignment: .leading)],
                    alignment: .leading,
                    spacing: 8
                ) {
                    ForEach(visibleSuggestions) { suggestion in
                        suggestionCard(suggestion)
                    }
                }
            }
            .frame(maxHeight: 190)

            Text("POP is how high the App Store ranks the term in its own suggestions; COMP is how established the apps already winning it are; the badge on the right is where \(app.attributes.name) stands for that term today. Adding one keeps tracking it.")
                .font(.caption2)
                .foregroundStyle(AppColors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func suggestionCard(_ suggestion: KeywordSuggestion) -> some View {
        let rank = viewModel.rank(forTerm: suggestion.term)
        let popularity = rank?.popularity ?? suggestion.popularity
        return Button {
            viewModel.addKeywords(from: suggestion.term)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                    .font(.caption)
                    .foregroundStyle(AppColors.selectedBlue)

                VStack(alignment: .leading, spacing: 3) {
                    Text(suggestion.term)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppColors.textPrimary)
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        metricTag("POP", value: popularity, tint: popularityTint(popularity))
                        if let difficulty = rank?.difficulty {
                            metricTag("COMP", value: difficulty, tint: AppColors.warningOrange)
                        }
                    }
                }

                Spacer(minLength: 4)

                suggestionRankBadge(suggestion: suggestion, rank: rank)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColors.cardBg)
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .help(suggestionHelp(suggestion, rank: rank, popularity: popularity))
    }

    private func metricTag(_ label: String, value: Int, tint: Color) -> some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(AppColors.textTertiary)
            Text("\(value)")
                .font(.system(size: 10, weight: .bold).monospacedDigit())
                .foregroundStyle(tint)
        }
    }

    /// Where the app already stands for an idea it isn't tracking yet.
    @ViewBuilder
    private func suggestionRankBadge(suggestion: KeywordSuggestion, rank: KeywordRank?) -> some View {
        if let position = rank?.position {
            Text("#\(position)")
                .font(.caption.bold().monospacedDigit())
                .foregroundStyle(rankTint(position))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(rankTint(position).opacity(0.14))
                .clipShape(Capsule())
        } else if rank != nil {
            Text("new")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(AppColors.textTertiary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(AppColors.inputBg)
                .clipShape(Capsule())
        } else if viewModel.isChecking(term: suggestion.term) {
            ProgressView().controlSize(.small)
        } else {
            Image(systemName: "questionmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(AppColors.textTertiary)
                .frame(width: 18)
        }
    }

    private func suggestionHelp(_ suggestion: KeywordSuggestion, rank: KeywordRank?, popularity: Int) -> String {
        var parts = ["Popularity \(popularity)/100"]
        if let position = rank?.position {
            parts.append("you already rank #\(position) here")
        } else if let rank {
            parts.append("not in the top \(rank.resultCount) — you'd start from scratch")
        }
        if let median = rank?.topTenMedianRatings {
            parts.append("top 10 median \(median.formatted()) ratings")
        }
        parts.append("suggested from “\(suggestion.sources.joined(separator: "”, “"))”")
        return parts.joined(separator: " · ")
    }

    private func popularityTint(_ value: Int) -> Color {
        if value >= 80 { return AppColors.activeGreen }
        if value >= 50 { return AppColors.selectedBlue }
        return AppColors.textTertiary
    }

    private func rankTint(_ position: Int) -> Color {
        if position <= 10 { return AppColors.activeGreen }
        if position <= 50 { return AppColors.selectedBlue }
        return AppColors.warningOrange
    }

    // MARK: - Paste sheet

    private var pasteSheet: some View {
        let parsed = ASOViewModel.parseTerms(pasteText)
        let overLimit = pasteText.count > ASOViewModel.keywordFieldLimit
        return VStack(alignment: .leading, spacing: 14) {
            Text("Paste keywords")
                .font(.title3.bold())
                .foregroundStyle(AppColors.textPrimary)
            Text("Paste the keyword string exactly as it's written in App Store Connect. Commas, semicolons and line breaks all separate terms.")
                .font(.caption)
                .foregroundStyle(AppColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Text("Track for")
                    .font(.caption)
                    .foregroundStyle(AppColors.textTertiary)
                Picker("Localization", selection: $pasteLocale) {
                    ForEach(pickerLocales, id: \.self) { locale in
                        Text("\(LocaleHelper.flagEmoji(for: locale))  \(locale)").tag(locale)
                    }
                }
                .labelsHidden()
                .fixedSize()
                Spacer()
            }

            TextEditor(text: $pasteText)
                .font(.callout)
                .scrollContentBackground(.hidden)
                .frame(height: 90)
                .padding(8)
                .background(AppColors.inputBg)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(overLimit ? AppColors.warningOrange : AppColors.divider, lineWidth: 1)
                )

            HStack(spacing: 8) {
                Text("\(pasteText.count)/\(ASOViewModel.keywordFieldLimit) characters")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(overLimit ? AppColors.warningOrange : AppColors.textTertiary)
                Text("·")
                    .font(.caption2)
                    .foregroundStyle(AppColors.textTertiary)
                Text("\(parsed.count) \(parsed.count == 1 ? "keyword" : "keywords")")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AppColors.textTertiary)
                Spacer()
            }

            if overLimit {
                Text("App Store Connect caps the keyword field at \(ASOViewModel.keywordFieldLimit) characters — this string won't fit as written, but you can still track the terms.")
                    .font(.caption2)
                    .foregroundStyle(AppColors.warningOrange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel") { showPasteSheet = false }
                    .keyboardShortcut(.cancelAction)
                Button("Track \(parsed.count)") {
                    viewModel.addKeywords(from: pasteText, to: pasteLocale)
                    if pasteLocale != viewModel.selectedLocale {
                        viewModel.focus(locale: pasteLocale)
                    }
                    showPasteSheet = false
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(parsed.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460)
        .background(AppColors.windowBg)
    }

    // MARK: - Summary

    private var summaryStrip: some View {
        HStack(spacing: 10) {
            summaryTile(value: "\(viewModel.keywords.count)", label: "Tracked", tint: AppColors.textPrimary)
            summaryTile(value: "\(viewModel.topTenCount)", label: "Top 10", tint: AppColors.activeGreen)
            summaryTile(value: "\(viewModel.topFiftyCount)", label: "Top 50", tint: AppColors.selectedBlue)
            summaryTile(
                value: viewModel.bestPosition.map { "#\($0)" } ?? "—",
                label: "Best",
                tint: AppColors.warningOrange
            )
            summaryTile(
                value: viewModel.averagePosition.map { String(format: "#%.0f", $0) } ?? "—",
                label: "Average",
                tint: AppColors.textPrimary
            )
            summaryTile(
                value: "\(viewModel.notRankingCount)",
                label: "Not ranking",
                tint: viewModel.notRankingCount > 0 ? AppColors.warningOrange : AppColors.textTertiary
            )
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    private func summaryTile(value: String, label: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title3.bold().monospacedDigit())
                .foregroundStyle(tint)
            Text(label.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(AppColors.textTertiary)
        }
        .frame(minWidth: 74, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(AppColors.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Keyword table

    private var keywordList: some View {
        VStack(spacing: 0) {
            columnHeader
            AppColors.divider.frame(height: 1)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(viewModel.sortedKeywords) { keyword in
                        KeywordRow(
                            keyword: keyword,
                            rank: viewModel.rank(for: keyword),
                            isChecking: viewModel.isChecking(keyword),
                            didFail: viewModel.didFail(keyword),
                            isExpanded: expandedKeyword == keyword.id,
                            onToggle: {
                                expandedKeyword = expandedKeyword == keyword.id ? nil : keyword.id
                            },
                            onCheck: { await viewModel.check(keyword) },
                            onDelete: { viewModel.remove(keyword) }
                        )
                    }

                    Text("Position and competition come from Apple's public search endpoint for this storefront; popularity comes from where the App Store's own search suggestions rank the term. Both are Apple's public signals, not licensed search-volume data, so treat them as directional.")
                        .font(.caption2)
                        .foregroundStyle(AppColors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 10)
            }
        }
    }

    private var columnHeader: some View {
        HStack(spacing: ASOColumns.spacing) {
            Text("KEYWORD · \(viewModel.selectedLocale.uppercased())")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("TREND")
                .frame(width: ASOColumns.trend, alignment: .center)
            Text("RANK")
                .frame(width: ASOColumns.rank, alignment: .center)
            Text("POPULARITY")
                .frame(width: ASOColumns.metric, alignment: .leading)
                .help("How high the App Store's own search suggestions rank this term")
            Text("COMPETITION")
                .frame(width: ASOColumns.metric, alignment: .leading)
                .help("How established the apps already ranking for this term are")
            Text("TOP APPS")
                .frame(width: ASOColumns.apps, alignment: .leading)
            Spacer().frame(width: ASOColumns.actions)
        }
        .font(.system(size: 9, weight: .bold))
        .foregroundStyle(AppColors.textTertiary)
        .padding(.horizontal, 40)
        .padding(.vertical, 8)
    }

    // MARK: - States

    private var emptyState: some View {
        VStack(spacing: 16) {
            if viewModel.isLoadingStoreKeywords {
                ProgressView()
                Text("Reading keywords from App Store Connect…")
                    .font(.callout)
                    .foregroundStyle(AppColors.textSecondary)
            } else {
                Image(systemName: "magnifyingglass.circle")
                    .font(.system(size: 48))
                    .foregroundStyle(AppColors.textTertiary)
                Text("No keywords tracked for \(viewModel.selectedLocale)")
                    .font(.title2.bold())
                    .foregroundStyle(AppColors.textPrimary)
                Text("This localization's App Store keyword field is empty. Add terms above, or paste the string you use in App Store Connect — you'll see where \(app.attributes.name) ranks in \(TerritoryHelper.countryName(forRegion: viewModel.region)).")
                    .font(.callout)
                    .foregroundStyle(AppColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                if viewModel.totalKeywordCount > 0 {
                    Text("Other localizations are tracking \(viewModel.totalKeywordCount) keywords — pick one from the tabs above.")
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(AppColors.warningOrange)
            Text(message)
                .font(.caption)
                .foregroundStyle(AppColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button {
                viewModel.errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundStyle(AppColors.textTertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.warningOrange.opacity(0.1))
    }
}

// MARK: - Column widths

/// Shared so the header and the rows stay in step.
enum ASOColumns {
    static let spacing: CGFloat = 12
    static let trend: CGFloat = 76
    static let rank: CGFloat = 70
    static let metric: CGFloat = 92
    static let apps: CGFloat = 100
    static let actions: CGFloat = 52
}

// MARK: - Keyword Row

private struct KeywordRow: View {
    let keyword: ASOKeyword
    let rank: KeywordRank?
    let isChecking: Bool
    let didFail: Bool
    let isExpanded: Bool
    var onToggle: () -> Void
    var onCheck: () async -> Void
    var onDelete: () -> Void

    @State private var isHovering = false

    var body: some View {
        VStack(spacing: 0) {
            mainRow
            if isExpanded {
                AppColors.divider.frame(height: 1)
                KeywordDetail(keyword: keyword, rank: rank)
            }
        }
        .background(AppColors.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Re-check") { Task { await onCheck() } }
            Button("Copy Keyword") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(keyword.term, forType: .string)
            }
            Divider()
            Button("Remove", role: .destructive, action: onDelete)
        }
    }

    private var mainRow: some View {
        HStack(spacing: ASOColumns.spacing) {
            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(AppColors.textTertiary)
                .frame(width: 12)

            VStack(alignment: .leading, spacing: 2) {
                Text(keyword.term)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(AppColors.textPrimary)
                    .lineLimit(1)
                subtitle
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let history = rank?.history, history.count >= 2 {
                RankSparkline(points: history)
                    .frame(width: ASOColumns.trend, height: 26)
            } else {
                Text("—")
                    .font(.caption)
                    .foregroundStyle(AppColors.textTertiary)
                    .frame(width: ASOColumns.trend)
            }

            rankCell
                .frame(width: ASOColumns.rank)

            MetricBar(
                value: rank?.popularity,
                tint: AppColors.selectedBlue,
                help: rank?.popularityDetail ?? "Popularity is read from the App Store's search suggestions for this storefront."
            )
            .frame(width: ASOColumns.metric)

            MetricBar(
                value: rank?.difficulty,
                tint: AppColors.warningOrange,
                help: competitionHelp
            )
            .frame(width: ASOColumns.metric)

            topAppsCell
                .frame(width: ASOColumns.apps, alignment: .leading)

            actions
                .frame(width: ASOColumns.actions, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture(perform: onToggle)
    }

    private var competitionHelp: String {
        guard let median = rank?.topTenMedianRatings else {
            return "How established the apps already ranking for this term are."
        }
        return "The 10 apps at the top of this search have a median of \(median.formatted()) ratings, across \(rank?.resultCount ?? 0) competing apps."
    }

    // MARK: - Cells

    private var rankCell: some View {
        HStack(spacing: 5) {
            if let position = rank?.position {
                Text("\(position)")
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(tint)
            } else if rank != nil {
                Text("—")
                    .font(.title3.bold())
                    .foregroundStyle(AppColors.textTertiary)
                    .help("Not in the top \(rank?.resultCount ?? ASOViewModel.searchDepth) results")
            } else if isChecking {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: didFail ? "exclamationmark.triangle.fill" : "questionmark")
                    .font(.caption)
                    .foregroundStyle(didFail ? AppColors.warningOrange : AppColors.textTertiary)
            }

            if let change = rank?.change {
                let improved = change > 0
                HStack(spacing: 1) {
                    Image(systemName: improved ? "arrow.up" : "arrow.down")
                        .font(.system(size: 8, weight: .bold))
                    Text("\(abs(change))")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                }
                .foregroundStyle(improved ? AppColors.activeGreen : AppColors.warningRed)
                .help(improved ? "Up \(change) places since the previous check" : "Down \(abs(change)) places since the previous check")
            }
        }
    }

    @ViewBuilder
    private var topAppsCell: some View {
        if let apps = rank?.topApps, !apps.isEmpty {
            HStack(spacing: 4) {
                ForEach(apps) { competitor in
                    AppIconThumb(url: competitor.iconURL)
                        .help(competitor.name)
                }
            }
        } else {
            Text("—")
                .font(.caption)
                .foregroundStyle(AppColors.textTertiary)
        }
    }

    private var actions: some View {
        HStack(spacing: 2) {
            if isChecking {
                ProgressView().controlSize(.small).frame(width: 22)
            } else {
                Button {
                    Task { await onCheck() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                        .foregroundStyle(isHovering ? AppColors.textSecondary : AppColors.textTertiary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help("Re-check this keyword")
            }

            Button(action: onDelete) {
                Image(systemName: "xmark")
                    .font(.caption)
                    .foregroundStyle(isHovering ? AppColors.warningOrange : AppColors.textTertiary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help("Stop tracking this keyword")
        }
    }

    /// Green for the first screen of results, blue for the first few pages, orange deeper in.
    private var tint: Color {
        guard let position = rank?.position else { return AppColors.textTertiary }
        if position <= 10 { return AppColors.activeGreen }
        if position <= 50 { return AppColors.selectedBlue }
        return AppColors.warningOrange
    }

    @ViewBuilder
    private var subtitle: some View {
        if didFail {
            Text("Couldn't reach the App Store — Apple throttles rapid searches. Try again in a moment.")
                .font(.caption2)
                .foregroundStyle(AppColors.warningOrange)
                .lineLimit(1)
        } else if let rank {
            HStack(spacing: 5) {
                if rank.position == nil {
                    Text("Not in the top \(rank.resultCount)")
                } else {
                    Text("\(rank.resultCount) apps compete")
                }
                Text("·")
                Text(rank.checkedAt, format: .relative(presentation: .named))
            }
            .font(.caption2)
            .foregroundStyle(AppColors.textTertiary)
            .lineLimit(1)
        } else if isChecking {
            Text("Checking…")
                .font(.caption2)
                .foregroundStyle(AppColors.textTertiary)
        } else {
            Text("Not checked in this storefront yet")
                .font(.caption2)
                .foregroundStyle(AppColors.textTertiary)
        }
    }
}

// MARK: - Expanded detail

/// Rank over time plus the numbers behind the row's two scores.
private struct KeywordDetail: View {
    let keyword: ASOKeyword
    let rank: KeywordRank?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            historySection

            if let rank {
                HStack(alignment: .top, spacing: 24) {
                    factColumn(
                        title: "POPULARITY",
                        value: rank.popularity.map { "\($0)/100" } ?? "Unavailable",
                        detail: rank.popularityDetail
                            ?? "This storefront isn't one Apple exposes search suggestions for, so popularity can't be measured here."
                    )
                    factColumn(
                        title: "COMPETITION",
                        value: rank.difficulty.map { "\($0)/100" } ?? "Unavailable",
                        detail: rank.topTenMedianRatings.map {
                            "The top 10 results have a median of \($0.formatted()) ratings. \(rank.resultCount) apps compete for this term."
                        } ?? "Not enough results to judge."
                    )
                }

                if let apps = rank.topApps, !apps.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("TOP RANKING APPS")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(AppColors.textTertiary)
                        HStack(spacing: 14) {
                            ForEach(apps) { competitor in
                                HStack(spacing: 6) {
                                    AppIconThumb(url: competitor.iconURL, size: 22)
                                    Text(competitor.name)
                                        .font(.caption)
                                        .foregroundStyle(AppColors.textSecondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: 200, alignment: .leading)
                            }
                            Spacer()
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.inputBg.opacity(0.5))
    }

    // MARK: - History chart

    @ViewBuilder
    private var historySection: some View {
        let points = (rank?.history ?? []).filter { $0.position != nil }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("POSITION OVER TIME")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(AppColors.textTertiary)
                Spacer()
                ForEach(windowDeltas, id: \.label) { window in
                    HStack(spacing: 3) {
                        Text(window.label)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(AppColors.textTertiary)
                        Text(window.text)
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(window.tint)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(AppColors.cardBg)
                    .clipShape(Capsule())
                }
            }

            if points.count >= 2 {
                Chart(points) { point in
                    LineMark(
                        x: .value("Date", point.date),
                        y: .value("Position", point.position ?? 0)
                    )
                    .interpolationMethod(.monotone)
                    .foregroundStyle(AppColors.selectedBlue)
                    PointMark(
                        x: .value("Date", point.date),
                        y: .value("Position", point.position ?? 0)
                    )
                    .symbolSize(18)
                    .foregroundStyle(AppColors.selectedBlue)
                }
                .chartYScale(domain: .automatic(includesZero: false, reversed: true))
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine().foregroundStyle(AppColors.divider)
                        AxisValueLabel {
                            if let position = value.as(Int.self) {
                                Text("#\(position)")
                                    .font(.system(size: 9).monospacedDigit())
                                    .foregroundStyle(AppColors.textTertiary)
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks { value in
                        AxisGridLine().foregroundStyle(AppColors.divider)
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(date, format: .dateTime.day().month(.abbreviated))
                                    .font(.system(size: 9))
                                    .foregroundStyle(AppColors.textTertiary)
                            }
                        }
                    }
                }
                .frame(height: 130)
            } else {
                Text("Only \(points.count) measurement so far. Every re-check adds a point, so the trend fills in as you keep tracking this keyword.")
                    .font(.caption2)
                    .foregroundStyle(AppColors.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
            }
        }
    }

    /// Movement over the last day / week / month, computed from the stored history.
    private var windowDeltas: [(label: String, text: String, tint: Color)] {
        guard let rank, let current = rank.position else { return [] }
        let ranked = rank.history.filter { $0.position != nil }
        return [("24H", 1.0), ("7D", 7.0), ("30D", 30.0)].compactMap { label, days in
            let cutoff = Date().addingTimeInterval(-days * 24 * 3600)
            // The last measurement taken before the window opened is the baseline.
            guard let baseline = ranked.last(where: { $0.date < cutoff })?.position else { return nil }
            let delta = baseline - current
            if delta == 0 { return (label, "0", AppColors.textTertiary) }
            return (
                label,
                delta > 0 ? "+\(delta)" : "\(delta)",
                delta > 0 ? AppColors.activeGreen : AppColors.warningRed
            )
        }
    }

    private func factColumn(title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(AppColors.textTertiary)
            Text(value)
                .font(.callout.bold())
                .foregroundStyle(AppColors.textPrimary)
            Text(detail)
                .font(.caption2)
                .foregroundStyle(AppColors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Small components

/// One top-chart placement, as a badge: the position, the category it's in, and which of the
/// storefront's three charts it's on.
private struct CategoryBadge: View {
    let standing: CategoryStanding
    let checkedAt: Date

    var body: some View {
        HStack(spacing: 7) {
            Text("#\(standing.position)")
                .font(.system(size: 14, weight: .bold).monospacedDigit())
                .foregroundStyle(tint)

            VStack(alignment: .leading, spacing: 1) {
                Text(standing.genre.name)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppColors.textPrimary)
                Text(standing.chart.label.uppercased())
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(AppColors.textTertiary)
            }

            if let change = standing.change {
                let up = change > 0
                HStack(spacing: 2) {
                    Image(systemName: up ? "arrow.up" : "arrow.down")
                        .font(.system(size: 7, weight: .bold))
                    Text("\(abs(change))")
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                }
                .foregroundStyle(up ? AppColors.activeGreen : AppColors.warningRed)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(tint.opacity(0.12), in: Capsule())
        .overlay(Capsule().strokeBorder(tint.opacity(0.35), lineWidth: 1))
        .help(helpText)
    }

    /// Gold for the top of the chart page, green for the rest of its first screens, blue for
    /// everything else inside the top 200.
    private var tint: Color {
        switch standing.position {
        case ...10: return AppColors.warningOrange
        case ...50: return AppColors.activeGreen
        default: return AppColors.selectedBlue
        }
    }

    private var helpText: String {
        var text = "#\(standing.position) of \(TopCharts.depth) on \(standing.chart.label) iPhone apps"
        text += standing.genre.isOverall ? " store-wide" : " in \(standing.genre.name)"
        if let previous = standing.previousPosition {
            text += " · was #\(previous)"
        }
        return text + " · checked \(checkedAt.formatted(date: .abbreviated, time: .shortened))"
    }
}

/// A 0–100 score as a number plus a proportional bar.
private struct MetricBar: View {
    let value: Int?
    let tint: Color
    let help: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value.map(String.init) ?? "—")
                .font(.callout.weight(.semibold).monospacedDigit())
                .foregroundStyle(value == nil ? AppColors.textTertiary : AppColors.textPrimary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(AppColors.inputBg)
                    Capsule()
                        .fill(tint)
                        .frame(width: geo.size.width * CGFloat(value ?? 0) / 100)
                }
            }
            .frame(height: 4)
        }
        .help(help)
    }
}

private struct AppIconThumb: View {
    let url: String?
    var size: CGFloat = 18

    var body: some View {
        AsyncImage(url: url.flatMap(URL.init(string:))) { phase in
            if case .success(let image) = phase {
                image.resizable().aspectRatio(contentMode: .fit)
            } else {
                RoundedRectangle(cornerRadius: size * 0.22).fill(AppColors.inputBg)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
    }
}

// MARK: - Sparkline

/// Compact rank trend. Drawn upside down relative to the values because a *lower*
/// position number is a better result, so a rising line means improving.
struct RankSparkline: View {
    let points: [RankPoint]

    var body: some View {
        GeometryReader { geo in
            let plotted = points.suffix(20).map { $0.position ?? ASOViewModel.searchDepth }
            let minValue = plotted.min() ?? 0
            let maxValue = plotted.max() ?? 1
            let span = max(maxValue - minValue, 1)

            Path { path in
                for (index, value) in plotted.enumerated() {
                    let x = plotted.count == 1
                        ? geo.size.width / 2
                        : geo.size.width * CGFloat(index) / CGFloat(plotted.count - 1)
                    let normalized = CGFloat(value - minValue) / CGFloat(span)
                    let y = normalized * geo.size.height   // better rank (smaller) sits higher
                    if index == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
            }
            .stroke(
                (plotted.last ?? 0) <= (plotted.first ?? 0) ? AppColors.activeGreen : AppColors.warningOrange,
                style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
            )
            .padding(.vertical, 3)
        }
    }
}
