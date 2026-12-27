import SwiftUI

struct ReviewsDetailView: View {
    @Bindable var viewModel: ReviewsViewModel
    var app: AppResource

    @State private var countrySearch = ""

    private let countriesPaneWidth: CGFloat = 260

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            if viewModel.isLoading {
                Spacer()
                HStack { Spacer(); ProgressView("Fetching ratings & reviews…"); Spacer() }
                Spacer()
            } else if let error = viewModel.errorMessage {
                errorState(error)
            } else if viewModel.countries.isEmpty {
                emptyState
            } else {
                HStack(spacing: 0) {
                    countriesPane
                        .frame(width: countriesPaneWidth)
                    AppColors.divider.frame(width: 1)
                    reviewsPane
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.windowBg)
        .task { await viewModel.loadIfNeeded() }
        .onChange(of: viewModel.selectedRegion) { _, region in
            if let region { Task { await viewModel.loadHistogram(for: region) } }
        }
    }

    // MARK: - Header

    private var header: some View {
        PageHeader(appName: app.attributes.name, title: "Ratings & Reviews") {
            IconButton(systemImage: "arrow.clockwise", help: "Reload ratings & reviews") {
                Task { await viewModel.load() }
            }
            .disabled(viewModel.isLoading)
        }
    }

    // MARK: - Countries Pane

    private var filteredCountries: [CountryRatings] {
        let query = countrySearch.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return viewModel.countries }
        return viewModel.countries.filter {
            TerritoryHelper.countryName(forRegion: $0.regionCode).localizedCaseInsensitiveContains(query)
                || $0.regionCode.localizedCaseInsensitiveContains(query)
        }
    }

    private var countriesPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("COUNTRIES")
                    .font(.caption.bold())
                    .foregroundStyle(AppColors.textTertiary)
                Spacer()
                Text("\(viewModel.countries.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppColors.textTertiary)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)

            SearchField(text: $countrySearch, prompt: "Search countries")
                .padding(.horizontal, 12)
                .padding(.bottom, 8)

            ScrollView {
                LazyVStack(spacing: 2) {
                    if countrySearch.isEmpty {
                        countryRow(
                            flag: "🌍",
                            name: "All countries",
                            ratings: viewModel.totalRatings,
                            average: viewModel.overallAverage,
                            newCount: viewModel.newFeedback?.totalDelta,
                            newStars: viewModel.newStarCountsAllCountries.map(Self.starsLabel),
                            isSelected: viewModel.selectedRegion == nil
                        ) { viewModel.selectedRegion = nil }
                    }
                    ForEach(filteredCountries) { country in
                        countryRow(
                            flag: TerritoryHelper.flagEmoji(forRegion: country.regionCode),
                            name: TerritoryHelper.countryName(forRegion: country.regionCode),
                            ratings: country.totalRatings,
                            average: country.averageRating,
                            newCount: viewModel.newRatings(for: country.regionCode),
                            newStars: newStarsText(for: country.regionCode),
                            isSelected: viewModel.selectedRegion == country.regionCode
                        ) { viewModel.selectedRegion = country.regionCode }
                    }
                    if filteredCountries.isEmpty {
                        Text("No matching countries")
                            .font(.caption)
                            .foregroundStyle(AppColors.textTertiary)
                            .padding(.vertical, 12)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
        }
        .background(AppColors.sidebarBg)
    }

    private func countryRow(
        flag: String,
        name: String,
        ratings: Int,
        average: Double,
        newCount: Int?,
        newStars: String?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(flag).font(.title3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.callout.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? AppColors.textPrimary : AppColors.textSecondary)
                        .lineLimit(1)
                    Text("\(ratings) \(ratings == 1 ? "rating" : "ratings")")
                        .font(.caption2)
                        .foregroundStyle(AppColors.textTertiary)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(format: "%.1f ★", average))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(AppColors.warningOrange)
                    if let newCount, newCount > 0 {
                        Text("+\(newCount)" + (newStars.map { " · \($0)" } ?? ""))
                            .font(.caption2.bold().monospacedDigit())
                            .foregroundStyle(AppColors.selectedBlue)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(AppColors.selectedBlue.opacity(0.15))
                            .clipShape(Capsule())
                            .help("\(newCount) new since \(sinceText)" + (newStars.map { ": \($0)" } ?? ""))
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(isSelected ? AppColors.selectedBlue.opacity(0.2) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Reviews Pane

    private var reviewsPane: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12, pinnedViews: [.sectionHeaders]) {
                if let summary = viewModel.newFeedback, viewModel.selectedRegion == nil {
                    newFeedbackBanner(summary)
                        .padding(.top, 16)
                }

                overviewCard
                    .padding(.top, viewModel.newFeedback == nil || viewModel.selectedRegion != nil ? 16 : 0)

                if !viewModel.scopedRatingEvents.isEmpty {
                    RatingActivityCard(
                        events: viewModel.scopedRatingEvents,
                        showsCountry: viewModel.selectedRegion == nil,
                        onSelectCountry: { viewModel.selectedRegion = $0 }
                    )
                }

                Section {
                    ForEach(viewModel.filteredReviews) { review in
                        ReviewRow(
                            review: review,
                            onSubmit: { text in await viewModel.submitResponse(reviewID: review.id, text: text) },
                            onDelete: { await viewModel.deleteResponse(reviewID: review.id) }
                        )
                    }

                    if viewModel.filteredReviews.isEmpty {
                        emptyListNote
                    }
                } header: {
                    filterBar
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
    }

    // MARK: - New feedback banner

    private static let sinceFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    private var sinceText: String {
        guard let since = viewModel.newFeedback?.since else { return "the last visit" }
        return Self.sinceFormatter.string(from: since)
    }

    /// Highlights how many new ratings arrived since the last visit and which countries
    /// they came from. Tapping a country selects it in the countries list.
    private func newFeedbackBanner(_ summary: NewFeedbackSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(AppColors.selectedBlue)
                Text("\(summary.totalDelta) new \(summary.totalDelta == 1 ? "rating" : "ratings")")
                    .font(.callout.bold())
                    .foregroundStyle(AppColors.textPrimary)
                Text("since \(Self.sinceFormatter.string(from: summary.since))")
                    .font(.caption)
                    .foregroundStyle(AppColors.textTertiary)
                Spacer()
            }

            if !summary.perCountry.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(summary.perCountry) { delta in
                            Button {
                                viewModel.selectedRegion = delta.regionCode
                            } label: {
                                HStack(spacing: 6) {
                                    Text(TerritoryHelper.flagEmoji(forRegion: delta.regionCode))
                                    Text(TerritoryHelper.countryName(forRegion: delta.regionCode))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(AppColors.textPrimary)
                                        .lineLimit(1)
                                    Text("+\(delta.delta)" + (newStarsText(for: delta.regionCode).map { " · \($0)" } ?? ""))
                                        .font(.caption.bold().monospacedDigit())
                                        .foregroundStyle(AppColors.selectedBlue)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(AppColors.inputBg)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.selectedBlue.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - New-rating stars

    /// "5★", "5★ 1★" or "3×5★ 1★" for new-rating counts ordered [5★…1★].
    static func starsLabel(_ counts: [Int]) -> String {
        counts.enumerated()
            .filter { $0.element > 0 }
            .map { $0.element == 1 ? "\(5 - $0.offset)★" : "\($0.element)×\(5 - $0.offset)★" }
            .joined(separator: " ")
    }

    /// Exact stars when known, otherwise the average of the new ratings ("avg 3.5★").
    private func newStarsText(for region: String) -> String? {
        if let counts = viewModel.newStarCounts(for: region) { return Self.starsLabel(counts) }
        return viewModel.newRatingsAverage(for: region).map { String(format: "avg %.1f★", $0) }
    }

    /// "+1 new today: 5★" for the overview card, nil when nothing is new in this scope.
    private func newRatingsLine(region: String?) -> String? {
        let count: Int?
        let stars: String?
        if let region {
            count = viewModel.newRatings(for: region)
            stars = newStarsText(for: region)
        } else {
            count = viewModel.newFeedback?.totalDelta
            stars = viewModel.newStarCountsAllCountries.map(Self.starsLabel)
        }
        guard let count, count > 0 else { return nil }
        return "+\(count) new" + (stars.map { ": \($0)" } ?? "")
    }

    // MARK: - Overview card

    /// Summary for the current scope (all countries or the selected one): average, totals,
    /// written vs rating-only split, unanswered count, and the storefront star breakdown.
    private var overviewCard: some View {
        let country = viewModel.selectedCountry
        let total = country?.totalRatings ?? viewModel.totalRatings
        let average = country?.averageRating ?? viewModel.overallAverage
        let written = country?.writtenReviewCount ?? viewModel.writtenReviewCount
        let silent = max(total - written, 0)
        let needsReply = viewModel.regionNeedsReplyCount

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(country.map { TerritoryHelper.flagEmoji(forRegion: $0.regionCode) } ?? "🌍")
                    .font(.title2)
                Text(country.map { TerritoryHelper.countryName(forRegion: $0.regionCode) } ?? "All countries")
                    .font(.headline)
                    .foregroundStyle(AppColors.textPrimary)
                Spacer()
            }

            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(format: "%.2f", average))
                        .font(.system(size: 36, weight: .bold).monospacedDigit())
                        .foregroundStyle(AppColors.textPrimary)
                    StarRatingView(rating: average)
                    Text("\(total) \(total == 1 ? "rating" : "ratings")")
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                    if let newLine = newRatingsLine(region: country?.regionCode) {
                        Label(newLine, systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppColors.selectedBlue)
                            .fixedSize()
                            .padding(.top, 2)
                    }
                }
                .frame(minWidth: 110, alignment: .leading)

                VStack(alignment: .leading, spacing: 8) {
                    statLine(icon: "text.bubble", label: "Written reviews", value: written)
                    statLine(icon: "star", label: "Rating only", value: silent)
                    Button {
                        viewModel.clearListFilters()
                        viewModel.needsReplyOnly = needsReply > 0
                    } label: {
                        statLine(
                            icon: "arrowshape.turn.up.left",
                            label: "Need a reply",
                            value: needsReply,
                            highlight: needsReply > 0
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(needsReply == 0)
                    .help("Show only unanswered reviews")
                }
                .frame(minWidth: 170, maxWidth: 240, alignment: .leading)

                VStack(alignment: .leading, spacing: 6) {
                    if let country {
                        if let counts = viewModel.histograms[country.regionCode] {
                            RatingHistogramView(counts: counts, newCounts: viewModel.newStarCounts(for: country.regionCode))
                        } else if viewModel.loadingHistogramRegion == country.regionCode {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Loading star breakdown…")
                                    .font(.caption)
                                    .foregroundStyle(AppColors.textTertiary)
                            }
                        } else {
                            Text("Star breakdown unavailable for this storefront.")
                                .font(.caption)
                                .foregroundStyle(AppColors.textTertiary)
                        }
                    } else {
                        Text("Select a country to see its full star breakdown.")
                            .font(.caption)
                            .foregroundStyle(AppColors.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func statLine(icon: String, label: String, value: Int, highlight: Bool = false) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(highlight ? AppColors.selectedBlue : AppColors.textTertiary)
                .frame(width: 16)
            Text(label)
                .font(.callout)
                .foregroundStyle(AppColors.textSecondary)
            Spacer(minLength: 8)
            Text("\(value)")
                .font(.callout.weight(.semibold).monospacedDigit())
                .foregroundStyle(highlight ? AppColors.selectedBlue : AppColors.textPrimary)
        }
    }

    // MARK: - Filter bar

    /// Pinned above the list: search + sort, date window + needs-reply, and star filter.
    private var filterBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SearchField(text: $viewModel.searchText, prompt: "Search reviews, nicknames, responses")
                sortMenu
            }

            HStack(spacing: 8) {
                Picker("Date range", selection: $viewModel.selectedDateFilter) {
                    ForEach(ReviewDateFilter.allCases) { filter in
                        Text(filter.label).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer(minLength: 8)
                needsReplyToggle
            }

            HStack(spacing: 6) {
                FilterChip(label: "Any", isSelected: viewModel.starFilter == nil) {
                    viewModel.starFilter = nil
                }
                ForEach(Array(zip([5, 4, 3, 2, 1], viewModel.writtenStarCounts)), id: \.0) { stars, count in
                    FilterChip(label: "\(stars)★", count: count, isSelected: viewModel.starFilter == stars) {
                        viewModel.starFilter = viewModel.starFilter == stars ? nil : stars
                    }
                }
                Spacer(minLength: 8)
                Text(resultsSummary)
                    .font(.caption)
                    .foregroundStyle(AppColors.textTertiary)
                if viewModel.hasActiveFilters {
                    Button("Clear filters") { viewModel.clearListFilters() }
                        .buttonStyle(.plain)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppColors.selectedBlue)
                }
            }
        }
        .padding(.vertical, 12)
        .background(AppColors.windowBg)
        .overlay(alignment: .bottom) {
            AppColors.divider.frame(height: 1)
        }
    }

    private var resultsSummary: String {
        let shown = viewModel.filteredReviews.count
        return "\(shown) \(shown == 1 ? "review" : "reviews")"
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort", selection: $viewModel.sortOrder) {
                ForEach(ReviewSortOrder.allCases) { order in
                    Text(order.label).tag(order)
                }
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

    /// Filters the list to reviews that still need a developer response.
    private var needsReplyToggle: some View {
        let active = viewModel.needsReplyOnly
        return Button {
            viewModel.needsReplyOnly.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: active ? "checkmark.circle.fill" : "arrowshape.turn.up.left")
                    .font(.caption2)
                Text("Needs reply (\(viewModel.needsReplyCount))")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(active ? AppColors.selectedBlue : AppColors.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(active ? AppColors.selectedBlue.opacity(0.15) : AppColors.inputBg)
            .overlay(
                Capsule().stroke(active ? AppColors.selectedBlue : Color.clear, lineWidth: 1)
            )
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Show only reviews without a developer response")
    }

    // MARK: - Empty list notes

    @ViewBuilder
    private var emptyListNote: some View {
        if (viewModel.selectedCountry?.writtenReviewCount ?? viewModel.writtenReviewCount) == 0 {
            note(
                icon: "star.bubble",
                text: "These ratings have no written review text. Apple doesn't list rating-only entries, so new ones are detected by comparing loads and appear under New Ratings above."
            )
        } else if viewModel.needsReplyOnly && viewModel.needsReplyCount == 0 {
            note(
                icon: "checkmark.seal.fill",
                iconColor: AppColors.selectedBlue,
                text: "All caught up — every written review in this view already has a developer response."
            )
        } else {
            note(
                icon: "line.3.horizontal.decrease.circle",
                text: "No written reviews match these filters\(viewModel.selectedRegion != nil ? " in this country" : "").",
                showClear: viewModel.hasActiveFilters
            )
        }
    }

    private func note(icon: String, iconColor: Color = AppColors.textTertiary, text: String, showClear: Bool = false) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(iconColor)
            Text(text)
                .font(.caption)
                .foregroundStyle(AppColors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if showClear {
                Button("Clear filters") { viewModel.clearListFilters() }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppColors.selectedBlue)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.inputBg)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - States

    private var emptyState: some View {
        EmptyStateView(icon: "star.bubble", title: "No ratings yet", message: "This app has no ratings or reviews to display.")
    }

    private func errorState(_ message: String) -> some View {
        EmptyStateView(
            icon: "exclamationmark.triangle",
            title: "Couldn't load ratings & reviews",
            message: message,
            tint: AppColors.warningOrange
        ) {
            Button("Try Again") { Task { await viewModel.load() } }
                .buttonStyle(.borderedProminent)
        }
    }
}

// MARK: - Review Row

private struct ReviewRow: View {
    let review: Review
    /// Returns nil on success, or an error message to display inline.
    var onSubmit: (String) async -> String?
    var onDelete: () async -> String?

    @State private var isEditing = false
    @State private var draft = ""
    @State private var isWorking = false
    @State private var errorText: String?
    @State private var showDeleteConfirm = false

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text(TerritoryHelper.flagEmoji(forRegion: review.regionCode))
                    .font(.title3)
                Text(review.reviewerNickname)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(AppColors.textPrimary)
                Spacer()
                if let date = review.createdDate {
                    Text(Self.dateFormatter.string(from: date))
                        .font(.caption2)
                        .foregroundStyle(AppColors.textTertiary)
                }
            }

            StarRatingView(rating: Double(review.rating))

            if !review.title.isEmpty {
                Text(review.title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(AppColors.textPrimary)
            }

            if !review.body.isEmpty {
                Text(review.body)
                    .font(.callout)
                    .foregroundStyle(AppColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if isEditing {
                responseEditor
            } else if let response = review.developerResponse {
                existingResponse(response)
            } else {
                replyButton
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Existing response (with edit / delete)

    private func existingResponse(_ response: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "arrowshape.turn.up.left.fill")
                    .font(.caption)
                    .foregroundStyle(AppColors.selectedBlue)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Developer Response")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppColors.selectedBlue)
                    Text(response)
                        .font(.callout)
                        .foregroundStyle(AppColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Spacer()
                if isWorking {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Edit") { beginEditing(with: response) }
                        .buttonStyle(.plain)
                        .foregroundStyle(AppColors.selectedBlue)
                    Button("Delete") { showDeleteConfirm = true }
                        .buttonStyle(.plain)
                        .foregroundStyle(AppColors.warningOrange)
                }
            }
            .font(.caption.weight(.semibold))
            if let errorText { errorLabel(errorText) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.inputBg)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .confirmationDialog("Delete this developer response?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Delete Response", role: .destructive) { perform { await onDelete() } }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: - Reply button (no response yet)

    private var replyButton: some View {
        Button { beginEditing(with: "") } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrowshape.turn.up.left")
                Text("Reply")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(AppColors.selectedBlue)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(AppColors.inputBg)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Editor

    private var responseEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Developer Response")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppColors.selectedBlue)

            TextEditor(text: $draft)
                .font(.callout)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 72)
                .padding(8)
                .background(AppColors.windowBg)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(AppColors.divider, lineWidth: 1)
                )
                .disabled(isWorking)

            if let errorText { errorLabel(errorText) }

            HStack(spacing: 8) {
                Text("\(draft.count)/5970")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(draft.count > 5970 ? AppColors.warningOrange : AppColors.textTertiary)
                Spacer()
                Button("Cancel") { cancelEditing() }
                    .buttonStyle(.plain)
                    .foregroundStyle(AppColors.textSecondary)
                    .disabled(isWorking)
                Button {
                    perform { await onSubmit(draft) }
                } label: {
                    if isWorking {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(review.developerResponse == nil ? "Submit" : "Update")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isWorking || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.count > 5970)
            }
            .font(.caption.weight(.semibold))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.inputBg)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func errorLabel(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption2)
                .foregroundStyle(AppColors.warningOrange)
            Text(message)
                .font(.caption2)
                .foregroundStyle(AppColors.warningOrange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Actions

    private func beginEditing(with text: String) {
        draft = text
        errorText = nil
        isEditing = true
    }

    private func cancelEditing() {
        isEditing = false
        errorText = nil
    }

    /// Runs an async response action, showing a spinner and surfacing any error inline.
    private func perform(_ action: @escaping () async -> String?) {
        isWorking = true
        errorText = nil
        Task {
            let error = await action()
            isWorking = false
            if let error {
                errorText = error
            } else {
                isEditing = false
            }
        }
    }
}

// MARK: - Rating Histogram

/// Per-star distribution bars. `counts` is ordered [5★, 4★, 3★, 2★, 1★].
struct RatingHistogramView: View {
    let counts: [Int]
    /// New ratings per star since today's baseline, shown as "+N" beside the bar.
    var newCounts: [Int]? = nil

    var body: some View {
        let maxValue = max(counts.max() ?? 0, 1)
        VStack(spacing: 5) {
            ForEach(0..<counts.count, id: \.self) { index in
                let stars = counts.count - index
                HStack(spacing: 8) {
                    HStack(spacing: 2) {
                        Text("\(stars)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(AppColors.textSecondary)
                        Image(systemName: "star.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(AppColors.warningOrange)
                    }
                    .frame(width: 26, alignment: .leading)

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(AppColors.inputBg)
                            Capsule()
                                .fill(AppColors.warningOrange)
                                .frame(width: max(geo.size.width * CGFloat(counts[index]) / CGFloat(maxValue), counts[index] > 0 ? 4 : 0))
                        }
                    }
                    .frame(height: 8)

                    let gained = newCounts.map { index < $0.count ? $0[index] : 0 } ?? 0
                    Text(gained > 0 ? "+\(gained)" : "")
                        .font(.caption2.bold().monospacedDigit())
                        .foregroundStyle(AppColors.selectedBlue)
                        .frame(width: 26, alignment: .trailing)
                    Text("\(counts[index])")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(AppColors.textSecondary)
                        .frame(width: 36, alignment: .trailing)
                }
            }
        }
    }
}

// MARK: - Star Rating

struct StarRatingView: View {
    let rating: Double
    var size: CGFloat = 13

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<5, id: \.self) { index in
                Image(systemName: symbol(for: index))
                    .font(.system(size: size))
                    .foregroundStyle(AppColors.warningOrange)
            }
        }
    }

    private func symbol(for index: Int) -> String {
        let position = Double(index) + 1
        if rating >= position { return "star.fill" }
        if rating >= position - 0.5 { return "star.leadinghalf.filled" }
        return "star"
    }
}

// MARK: - Rating activity

/// Newly detected ratings, one row per country per load: which stars, where, and when.
struct RatingActivityCard: View {
    let events: [RatingEvent]
    let showsCountry: Bool
    let onSelectCountry: (String) -> Void

    @State private var showAll = false

    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()

    private static let windowFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        let shown = showAll ? events : Array(events.prefix(5))
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(AppColors.selectedBlue)
                Text("NEW RATINGS")
                    .font(.caption.bold())
                    .foregroundStyle(AppColors.textTertiary)
                Text("\(events.reduce(0) { $0 + $1.count })")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppColors.textTertiary)
                Spacer()
                if events.count > 5 {
                    Button(showAll ? "Show less" : "Show all \(events.count)") { showAll.toggle() }
                        .buttonStyle(.plain)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppColors.selectedBlue)
                }
            }
            VStack(spacing: 0) {
                ForEach(shown) { event in
                    row(event)
                    if event.id != shown.last?.id {
                        AppColors.divider.frame(height: 1)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func row(_ event: RatingEvent) -> some View {
        HStack(spacing: 12) {
            if showsCountry {
                Button {
                    onSelectCountry(event.regionCode)
                } label: {
                    HStack(spacing: 6) {
                        Text(TerritoryHelper.flagEmoji(forRegion: event.regionCode))
                        Text(TerritoryHelper.countryName(forRegion: event.regionCode))
                            .font(.callout)
                            .foregroundStyle(AppColors.textPrimary)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .frame(width: 170, alignment: .leading)
            }

            starsView(event)

            if event.writtenCount > 0 {
                Text(event.writtenCount == event.count ? "written review" : "\(event.writtenCount) written")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppColors.textSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(AppColors.inputBg)
                    .clipShape(Capsule())
            }

            Spacer(minLength: 8)

            Text(Self.relative.localizedString(for: event.detectedAt, relativeTo: Date()))
                .font(.caption)
                .foregroundStyle(AppColors.textTertiary)
                .help("Arrived between \(Self.windowFormatter.string(from: event.previousLoadAt)) and \(Self.windowFormatter.string(from: event.detectedAt))")
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func starsView(_ event: RatingEvent) -> some View {
        if let stars = event.stars {
            HStack(spacing: 10) {
                ForEach(Array(stars.enumerated()).filter { $0.element > 0 }, id: \.offset) { index, count in
                    HStack(spacing: 4) {
                        if count > 1 {
                            Text("\(count)×")
                                .font(.caption.bold().monospacedDigit())
                                .foregroundStyle(AppColors.textSecondary)
                        }
                        StarRatingView(rating: Double(5 - index), size: 11)
                    }
                }
            }
        } else if let average = event.average {
            HStack(spacing: 6) {
                Text("+\(event.count)")
                    .font(.caption.bold().monospacedDigit())
                    .foregroundStyle(AppColors.selectedBlue)
                StarRatingView(rating: average, size: 11)
                Text(String(format: "avg %.1f", average))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppColors.textSecondary)
            }
            .help("Several ratings arrived together; only their average can be worked out.")
        } else {
            HStack(spacing: 6) {
                Text("+\(event.count)")
                    .font(.caption.bold().monospacedDigit())
                    .foregroundStyle(AppColors.selectedBlue)
                Text("stars unknown")
                    .font(.caption)
                    .foregroundStyle(AppColors.textTertiary)
            }
            .help("Detected before star tracking started, so there's no earlier average to compare with.")
        }
    }
}
