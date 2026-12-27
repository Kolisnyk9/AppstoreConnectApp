import SwiftUI

struct ScreenshotBulkMergeSheet: View {
    let rows: [LocaleSyncRow]
    @State private var selected: Set<String> = []
    @State private var selectedAction: BulkAction = .keep
    let onApply: (Set<String>, BulkAction) -> Void
    let onCancel: () -> Void

    private var unselectedAction: BulkAction { selectedAction.opposite }

    private var selectedCount: Int { selected.count }
    private var unselectedCount: Int { rows.count - selectedCount }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            HStack(spacing: 16) {
                actionPicker(title: "For selected languages", action: $selectedAction)
                impliedRow
            }
            .padding(20)
            .background(AppColors.sidebarBg)

            AppColors.divider.frame(height: 1)

            toolbar

            AppColors.divider.frame(height: 1)

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(rows) { row in
                        localeRow(row)
                    }
                }
                .padding(.vertical, 8)
            }

            footer
        }
        .frame(minWidth: 560, idealWidth: 620, minHeight: 520, idealHeight: 640)
        .background(AppColors.windowBg)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "rectangle.stack.person.crop")
                .foregroundStyle(AppColors.selectedBlue)
            VStack(alignment: .leading, spacing: 1) {
                Text("Bulk merge")
                    .font(.headline)
                    .foregroundStyle(AppColors.textPrimary)
                Text("\(rows.count) merge-pending locale\(rows.count == 1 ? "" : "s"). Pick a few and apply one action; the rest get the opposite.")
                    .font(.caption)
                    .foregroundStyle(AppColors.textSecondary)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(AppColors.sidebarBg)
    }

    private func actionPicker(title: String, action: Binding<BulkAction>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.caption2.weight(.bold))
                .foregroundStyle(AppColors.textTertiary)
            HStack(spacing: 8) {
                ForEach(BulkAction.allCases) { opt in
                    Button {
                        action.wrappedValue = opt
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: action.wrappedValue == opt ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(action.wrappedValue == opt ? AppColors.selectedBlue : AppColors.textTertiary)
                            Text(opt.label)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(AppColors.textPrimary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(action.wrappedValue == opt ? AppColors.selectedBlue.opacity(0.15) : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(action.wrappedValue == opt ? AppColors.selectedBlue : AppColors.divider, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var impliedRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("FOR THE REST")
                .font(.caption2.weight(.bold))
                .foregroundStyle(AppColors.textTertiary)
            HStack(spacing: 6) {
                Image(systemName: "arrow.right")
                    .foregroundStyle(AppColors.textTertiary)
                Text(unselectedAction.label)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(AppColors.textSecondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(AppColors.cardBg)
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Button("Select all") { selected = Set(rows.map(\.locale)) }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(AppColors.selectedBlue)
            Button("Select none") { selected.removeAll() }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(AppColors.textSecondary)
            Spacer()
            Text("\(selectedCount) selected • \(unselectedCount) others")
                .font(.caption2)
                .foregroundStyle(AppColors.textTertiary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(AppColors.sidebarBg)
    }

    private func localeRow(_ row: LocaleSyncRow) -> some View {
        let isSelected = selected.contains(row.locale)
        let action: BulkAction = isSelected ? selectedAction : unselectedAction
        return Button {
            if isSelected { selected.remove(row.locale) } else { selected.insert(row.locale) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .foregroundStyle(isSelected ? AppColors.selectedBlue : AppColors.textTertiary)
                Text(LocaleHelper.flagEmoji(for: row.locale))
                VStack(alignment: .leading, spacing: 1) {
                    Text(LocaleHelper.displayName(for: row.locale))
                        .font(.callout)
                        .foregroundStyle(AppColors.textPrimary)
                    Text(row.locale)
                        .font(.caption2)
                        .foregroundStyle(AppColors.textTertiary)
                }
                Spacer()
                actionPill(action)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                Rectangle()
                    .fill(isSelected ? AppColors.selectedBlue.opacity(0.08) : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }

    private func actionPill(_ action: BulkAction) -> some View {
        let color: Color = action == .keep ? AppColors.textSecondary : AppColors.warningOrange
        return Text(action == .keep ? "KEEP" : "REPLACE")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15))
            .clipShape(Capsule())
    }

    private var footer: some View {
        HStack {
            let replaceCount = (selectedAction == .replace ? selectedCount : unselectedCount)
            let keepCount = (selectedAction == .keep ? selectedCount : unselectedCount)
            Text("Will replace \(replaceCount), keep \(keepCount).")
                .font(.caption)
                .foregroundStyle(AppColors.textSecondary)
            Spacer()
            Button("Cancel") { onCancel() }
                .buttonStyle(.plain)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(AppColors.cardBg)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .foregroundStyle(AppColors.textSecondary)
            Button {
                onApply(selected, selectedAction)
            } label: {
                Text("Apply")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(AppColors.selectedBlue)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(AppColors.sidebarBg)
    }
}
