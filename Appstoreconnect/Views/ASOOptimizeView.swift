import SwiftUI

// MARK: - Verdict UI (shared by Optimize and History)

extension KeywordVerdict {
    var color: Color {
        switch self {
        case .great: return AppColors.activeGreen
        case .good: return AppColors.selectedBlue
        case .weak: return AppColors.warningOrange
        case .bad: return AppColors.warningRed
        case .tooNew, .unchecked: return AppColors.textTertiary
        }
    }
}

/// Verdict badge that doubles as a menu to set or clear the user's own verdict.
struct VerdictMenu: View {
    let term: String
    let assessment: KeywordAssessment
    let onSet: (KeywordVerdict?) -> Void

    var body: some View {
        Menu {
            ForEach(KeywordVerdict.assignable) { verdict in
                Button {
                    onSet(verdict)
                } label: {
                    Label(verdict.label, systemImage: assessment.isManual && assessment.verdict == verdict ? "checkmark" : verdict.icon)
                }
            }
            if assessment.isManual {
                Divider()
                Button("Use Suggestion") { onSet(nil) }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: assessment.verdict.icon).font(.system(size: 9, weight: .bold))
                Text(assessment.verdict.label).font(.caption2.weight(.semibold))
                if assessment.isManual {
                    Image(systemName: "person.fill").font(.system(size: 7))
                }
            }
            .foregroundStyle(assessment.verdict.color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(assessment.verdict.color.opacity(0.14))
            .clipShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(assessment.reason)
    }
}

// MARK: - Optimize

/// Opportunities on the left, the proposed keyword field on the right.
struct ASOOptimizeView: View {
    @Bindable var optimizer: ASOOptimizerViewModel
    @State private var confirmApply = false
    @State private var showSkipped = false

    private var tracker: ASOViewModel { optimizer.tracker }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let error = optimizer.errorMessage {
                    banner(error, icon: "exclamationmark.triangle.fill", color: AppColors.warningRed)
                } else if let message = optimizer.message {
                    banner(message, icon: "checkmark.circle.fill", color: AppColors.activeGreen)
                }

                currentFieldCard

                HStack(alignment: .top, spacing: 16) {
                    opportunitiesCard
                        .frame(maxWidth: .infinity)
                    proposalCard
                        .frame(width: 400)
                }
            }
            .padding(24)
        }
        .task { await optimizer.loadContextIfNeeded() }
        .task { await optimizer.loadHistoryIfNeeded() }
        .confirmationDialog("Save this keyword field to App Store Connect?", isPresented: $confirmApply, titleVisibility: .visible) {
            Button("Save to Version \(optimizer.editableVersion?.attributes.versionString ?? "")") {
                Task { await optimizer.apply(field: optimizer.plan.field) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Replaces the \(optimizer.locale) keyword field of the version in Prepare for Submission. It goes live when that version is approved; the current live field stays until then.")
        }
    }

    // MARK: Current field

    private var currentFieldCard: some View {
        let words = ASOViewModel.parseTerms(optimizer.currentField)
        let counts = optimizer.fieldVerdictCounts
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("CURRENT KEYWORD FIELD · \(optimizer.locale.uppercased())")
                    .font(.caption.bold())
                    .foregroundStyle(AppColors.textTertiary)
                Text("\(optimizer.currentField.count)/\(ASOViewModel.keywordFieldLimit)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppColors.textTertiary)
                Spacer()
                ForEach([KeywordVerdict.great, .good, .weak, .bad, .tooNew], id: \.self) { verdict in
                    if let n = counts[verdict], n > 0 {
                        StatusBadge(label: "\(n) \(verdict.label.lowercased())", color: verdict.color, icon: verdict.icon)
                    }
                }
            }

            if words.isEmpty {
                Text("Empty. Use the proposal on the right to fill it.")
                    .font(.callout)
                    .foregroundStyle(AppColors.textTertiary)
            } else {
                FlowLayout(spacing: 6) {
                    ForEach(words, id: \.self) { word in
                        HStack(spacing: 6) {
                            Text(word)
                                .font(.callout)
                                .foregroundStyle(AppColors.textPrimary)
                            if let position = tracker.rank(forTerm: word)?.position {
                                Text("#\(position)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(AppColors.textTertiary)
                            }
                            VerdictMenu(term: word, assessment: optimizer.assessment(for: word)) {
                                optimizer.setVerdict($0, for: word)
                            }
                        }
                        .padding(.leading, 10)
                        .padding(.trailing, 4)
                        .padding(.vertical, 4)
                        .background(AppColors.inputBg)
                        .clipShape(Capsule())
                    }
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "text.badge.checkmark")
                    .font(.caption)
                    .foregroundStyle(AppColors.textTertiary)
                Text("Also indexed by Apple: title “\(optimizer.title.isEmpty ? "—" : optimizer.title)” · subtitle “\(optimizer.subtitle.isEmpty ? "—" : optimizer.subtitle)”")
                    .font(.caption)
                    .foregroundStyle(AppColors.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .cardStyle()
    }

    // MARK: Opportunities

    private var opportunitiesCard: some View {
        let rows = optimizer.opportunities
        let unmeasured = rows.filter { $0.rank == nil }.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("OPPORTUNITIES")
                    .font(.caption.bold())
                    .foregroundStyle(AppColors.textTertiary)
                Text("\(rows.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppColors.textTertiary)
                Spacer()
                if tracker.isLoadingSuggestions || tracker.isChecking {
                    ProgressView().controlSize(.small)
                }
                if unmeasured > 0 {
                    Button("Measure \(unmeasured)") {
                        Task {
                            await tracker.checkMissing()
                            await tracker.analyzeSuggestions(limit: 40)
                        }
                    }
                    .disabled(tracker.isChecking)
                    .help("Look up rank, popularity and competition for terms that have no data yet")
                }
                Button {
                    Task { await tracker.loadSuggestions() }
                } label: {
                    Label("Find Ideas", systemImage: "sparkles")
                }
                .disabled(tracker.isLoadingSuggestions)
                .help("Pull related searches from App Store autocomplete in this market")
            }

            Text("Checked terms go into the proposed field. Score = popularity × beatable competition × room to climb.")
                .font(.caption)
                .foregroundStyle(AppColors.textTertiary)

            if rows.isEmpty {
                Text("No keywords yet. Track some in the Track tab, or press Find Ideas.")
                    .font(.callout)
                    .foregroundStyle(AppColors.textTertiary)
                    .padding(.vertical, 20)
            } else {
                VStack(spacing: 0) {
                    ForEach(rows) { row in
                        opportunityRow(row)
                        AppColors.divider.frame(height: 1)
                    }
                }
            }
        }
        .cardStyle()
    }

    private func opportunityRow(_ row: OpportunityRow) -> some View {
        let included = optimizer.isInPlan(row)
        let assessment = optimizer.assessment(for: row.term)
        return HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { included }, set: { optimizer.setInPlan($0, term: row.term) }))
                .toggleStyle(.checkbox)
                .labelsHidden()

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.term)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(included ? AppColors.textPrimary : AppColors.textSecondary)
                    if !row.isTracked {
                        Text("idea")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(AppColors.selectedBlue)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(AppColors.selectedBlue.opacity(0.12))
                            .clipShape(Capsule())
                    }
                }
                Text(row.reason)
                    .font(.caption2)
                    .foregroundStyle(AppColors.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            metric("Rank", row.rank.map { $0.position.map { "#\($0)" } ?? "—" } ?? "?")
            metric("Pop", row.rank?.popularity.map(String.init) ?? "?")
            metric("Diff", row.rank?.difficulty.map(String.init) ?? "?")

            scoreBar(row.opportunity)
                .frame(width: 90)

            if row.isTracked {
                VerdictMenu(term: row.term, assessment: assessment) { optimizer.setVerdict($0, for: row.term) }
                    .frame(width: 92, alignment: .leading)
            } else {
                Button("Track") { tracker.addKeywords(from: row.term) }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppColors.selectedBlue)
                    .frame(width: 92, alignment: .leading)
            }
        }
        .padding(.vertical, 7)
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(AppColors.textPrimary)
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(AppColors.textTertiary)
        }
        .frame(width: 38, alignment: .trailing)
    }

    private func scoreBar(_ score: Int?) -> some View {
        let value = score ?? 0
        let color: Color = value >= 60 ? AppColors.activeGreen : value >= 35 ? AppColors.selectedBlue : AppColors.warningOrange
        return HStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(AppColors.inputBg)
                    Capsule().fill(color).frame(width: geo.size.width * CGFloat(value) / 100)
                }
            }
            .frame(height: 6)
            Text(score.map(String.init) ?? "–")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(score == nil ? AppColors.textTertiary : color)
                .frame(width: 24, alignment: .trailing)
        }
        .help("Opportunity score, 0–100")
    }

    // MARK: Proposal

    private var proposalCard: some View {
        let plan = optimizer.plan
        let current = KeywordFieldBuilder.fieldWords(optimizer.currentField, locale: optimizer.locale)
        let proposed = Set(plan.words.map(\.word))
        let added = plan.words.map(\.word).filter { !current.contains($0) }
        let removed = current.subtracting(proposed).sorted()
        let total = plan.coveredPhrases.count + plan.uncoveredPhrases.count

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("PROPOSED KEYWORD FIELD")
                    .font(.caption.bold())
                    .foregroundStyle(AppColors.textTertiary)
                Spacer()
                Button("Reset") { optimizer.resetPlan() }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(AppColors.textTertiary)
                    .help("Forget your checkbox choices for this language")
            }

            Text(plan.field.isEmpty ? "Check some opportunities to build a field." : plan.field)
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(plan.field.isEmpty ? AppColors.textTertiary : AppColors.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppColors.inputBg)
                .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("\(plan.length)/\(ASOViewModel.keywordFieldLimit) characters")
                    Spacer()
                    if total > 0 {
                        Text("covers \(plan.coveredPhrases.count) of \(total) phrases")
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(AppColors.textSecondary)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(AppColors.inputBg)
                        Capsule().fill(AppColors.selectedBlue)
                            .frame(width: geo.size.width * CGFloat(plan.length) / CGFloat(ASOViewModel.keywordFieldLimit))
                    }
                }
                .frame(height: 6)
            }

            if !added.isEmpty || !removed.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("CHANGES VS CURRENT")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(AppColors.textTertiary)
                    FlowLayout(spacing: 4) {
                        ForEach(added, id: \.self) { diffChip("+ \($0)", AppColors.activeGreen) }
                        ForEach(removed, id: \.self) { diffChip("− \($0)", AppColors.warningRed) }
                    }
                }
            }

            if !plan.uncoveredPhrases.isEmpty || !plan.leftOut.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    if !plan.leftOut.isEmpty {
                        Text("Didn't fit: \(plan.leftOut.prefix(8).map(\.word).joined(separator: ", "))")
                    }
                    if !plan.uncoveredPhrases.isEmpty {
                        Text("Not fully covered: \(plan.uncoveredPhrases.prefix(6).joined(separator: ", "))")
                    }
                }
                .font(.caption)
                .foregroundStyle(AppColors.textTertiary)
            }

            if !plan.skipped.isEmpty {
                DisclosureGroup(isExpanded: $showSkipped) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(plan.skipped) { item in
                            Text("\(item.word) — \(item.reason)")
                                .font(.caption2)
                                .foregroundStyle(AppColors.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Text("\(plan.skipped.count) words left out on purpose")
                        .font(.caption)
                        .foregroundStyle(AppColors.textSecondary)
                }
            }

            HStack(spacing: 8) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(plan.field, forType: .string)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .disabled(plan.field.isEmpty)

                Spacer()

                if optimizer.isApplying {
                    ProgressView().controlSize(.small)
                }
                Button {
                    confirmApply = true
                } label: {
                    Label(optimizer.canApply ? "Save to v\(optimizer.editableVersion?.attributes.versionString ?? "")" : "No editable version", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!optimizer.canApply || plan.field.isEmpty || plan.field == optimizer.currentField || optimizer.isApplying)
                .help(optimizer.canApply ? "Write this field to the version in Prepare for Submission" : "Create a new version in App Store Connect to change keywords")
            }
        }
        .cardStyle()
    }

    private func diffChip(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.12))
            .clipShape(Capsule())
    }

    private func banner(_ text: String, icon: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(color)
            Text(text)
                .font(.callout)
                .foregroundStyle(AppColors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(12)
        .background(color.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - History

/// Keyword field of each version, a comparison between two of them, and a verdict board.
struct ASOHistoryView: View {
    @Bindable var optimizer: ASOOptimizerViewModel
    @State private var newerID: String?
    @State private var olderID: String?

    private var history: [VersionKeywordSnapshot] { optimizer.localeHistory }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    Text("Keyword fields of the last \(Set(optimizer.snapshots.map(\.versionID)).count) versions, read from App Store Connect. Rank averages use the history recorded in this app for \(TerritoryHelper.countryName(forRegion: optimizer.tracker.region)).")
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if optimizer.isLoadingHistory { ProgressView().controlSize(.small) }
                    Button {
                        Task { await optimizer.loadHistory() }
                    } label: {
                        Label("Reload", systemImage: "arrow.clockwise")
                    }
                    .disabled(optimizer.isLoadingHistory)
                }

                if history.isEmpty {
                    EmptyStateView(
                        icon: "clock.arrow.circlepath",
                        title: optimizer.isLoadingHistory ? "Reading versions…" : "No history for \(optimizer.locale)",
                        message: "Each version's keyword field for this language appears here."
                    )
                    .frame(height: 260)
                } else {
                    versionStrip
                    if let (older, newer) = selectedPair {
                        comparisonCard(older: older, newer: newer)
                    }
                    verdictBoard
                }
            }
            .padding(24)
        }
        .task { await optimizer.loadHistoryIfNeeded() }
    }

    /// Defaults to the newest version and the closest older one whose field differs.
    private var selectedPair: (VersionKeywordSnapshot, VersionKeywordSnapshot)? {
        guard let newest = history.first(where: { $0.id == newerID }) ?? history.first else { return nil }
        let older = history.first(where: { $0.id == olderID })
            ?? history.first { $0.versionString != newest.versionString && $0.field != newest.field }
            ?? history.dropFirst().first
        guard let older, older.id != newest.id else { return nil }
        return (older, newest)
    }

    private var versionStrip: some View {
        let pair = selectedPair
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(history) { snapshot in
                    let role = snapshot.id == pair?.1.id ? "AFTER" : snapshot.id == pair?.0.id ? "BEFORE" : nil
                    Button {
                        // Click picks "after"; ⌥-click picks "before".
                        if NSEvent.modifierFlags.contains(.option) { olderID = snapshot.id } else { newerID = snapshot.id }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text("v\(snapshot.versionString)")
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(AppColors.textPrimary)
                                if let role {
                                    Text(role)
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(role == "AFTER" ? AppColors.selectedBlue : AppColors.textTertiary)
                                        .clipShape(Capsule())
                                }
                            }
                            Text(LocaleHelper.versionStateLabel(snapshot.state))
                                .font(.caption2)
                                .foregroundStyle(AppColors.textTertiary)
                            if let date = snapshot.createdDate {
                                Text(date, format: .dateTime.day().month().year())
                                    .font(.caption2)
                                    .foregroundStyle(AppColors.textTertiary)
                            }
                            Text("\(ASOViewModel.parseTerms(snapshot.field).count) terms · \(snapshot.field.count) chars")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(AppColors.textSecondary)
                        }
                        .padding(10)
                        .frame(width: 150, alignment: .leading)
                        .background(role != nil ? AppColors.selectedBlue.opacity(0.12) : AppColors.cardBg)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(role == "AFTER" ? AppColors.selectedBlue : .clear, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .help("Click to compare as “after”. ⌥-click to use as “before”.")
                }
            }
        }
    }

    private func comparisonCard(older: VersionKeywordSnapshot, newer: VersionKeywordSnapshot) -> some View {
        let changes = optimizer.compare(older: older, newer: newer)
        let added = changes.filter { $0.kind == .added }
        let removed = changes.filter { $0.kind == .removed }
        let improved = changes.compactMap(\.delta).filter { $0 >= 3 }.count
        let worsened = changes.compactMap(\.delta).filter { $0 <= -3 }.count
        let measured = changes.contains { $0.delta != nil }

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("v\(older.versionString) → v\(newer.versionString)")
                    .font(.headline)
                    .foregroundStyle(AppColors.textPrimary)
                StatusBadge(label: "+\(added.count) added", color: AppColors.activeGreen)
                StatusBadge(label: "−\(removed.count) removed", color: AppColors.warningRed)
                if measured {
                    StatusBadge(label: "\(improved) improved", color: AppColors.activeGreen, icon: "arrow.up")
                    StatusBadge(label: "\(worsened) dropped", color: AppColors.warningRed, icon: "arrow.down")
                }
                Spacer()
            }
            if !measured {
                Text("No recorded ranks fall inside these versions' periods yet. Ranks are recorded each time ASO checks (at least daily while you open it), so this fills in over time.")
                    .font(.caption)
                    .foregroundStyle(AppColors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 0) {
                HStack {
                    Text("KEYWORD").frame(maxWidth: .infinity, alignment: .leading)
                    Text("CHANGE").frame(width: 80, alignment: .leading)
                    Text("AVG BEFORE").frame(width: 80, alignment: .trailing)
                    Text("AVG AFTER").frame(width: 80, alignment: .trailing)
                    Text("MOVE").frame(width: 60, alignment: .trailing)
                    Text("VERDICT").frame(width: 110, alignment: .leading).padding(.leading, 12)
                }
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(AppColors.textTertiary)
                .padding(.vertical, 6)
                AppColors.divider.frame(height: 1)

                ForEach(changes.sorted(by: changeOrder)) { change in
                    HStack {
                        Text(change.term)
                            .font(.callout)
                            .foregroundStyle(change.kind == .removed ? AppColors.textTertiary : AppColors.textPrimary)
                            .strikethrough(change.kind == .removed)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(change.kind.rawValue)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(change.kind == .added ? AppColors.activeGreen : change.kind == .removed ? AppColors.warningRed : AppColors.textTertiary)
                            .frame(width: 80, alignment: .leading)
                        Text(Self.positionText(change.averageBefore)).frame(width: 80, alignment: .trailing)
                        Text(Self.positionText(change.averageAfter)).frame(width: 80, alignment: .trailing)
                        Group {
                            if let delta = change.delta, abs(delta) >= 1 {
                                Text("\(delta > 0 ? "▲" : "▼")\(Int(abs(delta).rounded()))")
                                    .foregroundStyle(delta > 0 ? AppColors.activeGreen : AppColors.warningRed)
                            } else {
                                Text("–").foregroundStyle(AppColors.textTertiary)
                            }
                        }
                        .frame(width: 60, alignment: .trailing)
                        VerdictMenu(term: change.term, assessment: optimizer.assessment(for: change.term)) {
                            optimizer.setVerdict($0, for: change.term)
                        }
                        .frame(width: 110, alignment: .leading)
                        .padding(.leading, 12)
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppColors.textSecondary)
                    .padding(.vertical, 6)
                    AppColors.divider.frame(height: 1)
                }
            }
        }
        .cardStyle()
    }

    private func changeOrder(_ a: KeywordVersionChange, _ b: KeywordVersionChange) -> Bool {
        let rank: [KeywordVersionChange.Kind: Int] = [.added: 0, .kept: 1, .removed: 2]
        if a.kind != b.kind { return rank[a.kind]! < rank[b.kind]! }
        return (a.delta ?? -999) > (b.delta ?? -999)
    }

    private static func positionText(_ value: Double?) -> String {
        guard let value else { return "–" }
        return value > Double(ASOViewModel.searchDepth) ? "not ranked" : "#\(Int(value.rounded()))"
    }

    /// Every keyword in the current field or tracked, grouped by verdict.
    private var verdictBoard: some View {
        let terms = Array(Set(ASOViewModel.parseTerms(optimizer.currentField).map { $0.lowercased() }
            + optimizer.tracker.keywords.map { $0.term.lowercased() })).sorted()
        let grouped = Dictionary(grouping: terms) { optimizer.assessment(for: $0).verdict }

        return VStack(alignment: .leading, spacing: 12) {
            Text("KEYWORD VERDICTS · \(optimizer.locale.uppercased())")
                .font(.caption.bold())
                .foregroundStyle(AppColors.textTertiary)
            Text("Suggested from rank and popularity in this market. Click a badge to set your own: Great words are always kept in the proposed field, Bad words are always left out.")
                .font(.caption)
                .foregroundStyle(AppColors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach([KeywordVerdict.great, .good, .weak, .bad, .tooNew, .unchecked], id: \.self) { verdict in
                if let items = grouped[verdict], !items.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("\(verdict.label) · \(items.count)", systemImage: verdict.icon)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(verdict.color)
                        FlowLayout(spacing: 6) {
                            ForEach(items, id: \.self) { term in
                                HStack(spacing: 6) {
                                    Text(term)
                                        .font(.caption)
                                        .foregroundStyle(AppColors.textPrimary)
                                    VerdictMenu(term: term, assessment: optimizer.assessment(for: term)) {
                                        optimizer.setVerdict($0, for: term)
                                    }
                                }
                                .padding(.leading, 8)
                                .padding(.trailing, 3)
                                .padding(.vertical, 3)
                                .background(AppColors.inputBg)
                                .clipShape(Capsule())
                                .help(optimizer.assessment(for: term).reason)
                            }
                        }
                    }
                }
            }
        }
        .cardStyle()
    }
}

// MARK: - Flow layout

/// Wraps children onto new lines like text.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, maxWidth), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
