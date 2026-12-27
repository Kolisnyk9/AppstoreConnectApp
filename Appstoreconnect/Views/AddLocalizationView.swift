import SwiftUI

struct AddLocalizationView: View {
    @Bindable var viewModel: LocalizationEditorViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var selectedLocales: Set<String> = []

    private var filteredLocales: [String] {
        let available = viewModel.availableLocales
        if searchText.isEmpty { return available }
        let query = searchText.lowercased()
        return available.filter { locale in
            locale.lowercased().contains(query)
                || LocaleHelper.displayName(for: locale).lowercased().contains(query)
        }
    }

    private var allFilteredSelected: Bool {
        !filteredLocales.isEmpty && filteredLocales.allSatisfy(selectedLocales.contains)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Add Languages")
                    .font(.title2.bold())
                    .foregroundStyle(AppColors.textPrimary)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(AppColors.textTertiary)
                }
                .buttonStyle(.plain)
            }
            .padding(20)

            // Search field
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(AppColors.textTertiary)
                TextField("Search languages...", text: $searchText)
                    .textFieldStyle(.plain)
                    .foregroundStyle(AppColors.textPrimary)
            }
            .padding(10)
            .background(AppColors.inputBg)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 20)
            .padding(.bottom, 8)

            if !filteredLocales.isEmpty {
                HStack {
                    Text("\(filteredLocales.count) available")
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                    Spacer()
                    Button(allFilteredSelected ? "Deselect All" : "Select All") {
                        if allFilteredSelected {
                            selectedLocales.subtract(filteredLocales)
                        } else {
                            selectedLocales.formUnion(filteredLocales)
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppColors.selectedBlue)
                    .disabled(viewModel.isAddingLocalization)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }

            AppColors.divider.frame(height: 1)

            // Locale list
            if filteredLocales.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "globe")
                        .font(.system(size: 32))
                        .foregroundStyle(AppColors.textTertiary)
                    Text("No languages available")
                        .font(.callout)
                        .foregroundStyle(AppColors.textSecondary)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(filteredLocales, id: \.self) { locale in
                            localeRow(locale)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                }
            }

            AppColors.divider.frame(height: 1)

            if let error = viewModel.errorMessage {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(AppColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
            }

            // Footer
            HStack {
                if selectedLocales.isEmpty {
                    Text("Select languages")
                        .font(.callout)
                        .foregroundStyle(AppColors.textTertiary)
                } else {
                    Text("\(selectedLocales.count) selected")
                        .font(.callout)
                        .foregroundStyle(AppColors.textSecondary)
                }

                Spacer()

                Button {
                    Task {
                        await viewModel.addLocalizations(locales: selectedLocales)
                        selectedLocales.formIntersection(viewModel.availableLocales)
                        if viewModel.errorMessage == nil {
                            dismiss()
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        if viewModel.isAddingLocalization {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text("Add \(selectedLocales.count) Language\(selectedLocales.count == 1 ? "" : "s")")
                    }
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(!selectedLocales.isEmpty ? AppColors.selectedBlue : AppColors.selectedBlue.opacity(0.4))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(selectedLocales.isEmpty || viewModel.isAddingLocalization)
            }
            .padding(20)
        }
        .frame(width: 420, height: 500)
        .onAppear { viewModel.errorMessage = nil }
        .background(AppColors.cardBg)
    }

    private func localeRow(_ locale: String) -> some View {
        let isSelected = selectedLocales.contains(locale)

        return Button {
            if isSelected {
                selectedLocales.remove(locale)
            } else {
                selectedLocales.insert(locale)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? AppColors.selectedBlue : AppColors.textTertiary)
                    .font(.body)
                Text(LocaleHelper.flagEmoji(for: locale))
                    .font(.title3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(LocaleHelper.displayName(for: locale))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(AppColors.textPrimary)
                    Text(locale)
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(isSelected ? AppColors.selectedBlue.opacity(0.15) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
