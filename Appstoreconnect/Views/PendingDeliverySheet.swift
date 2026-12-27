import SwiftUI

struct PendingDeliverySheet: View {
    let items: [(locale: String, device: ScreenshotDisplayType, slot: Int, state: String, fileName: String)]
    let onRefresh: () -> Void
    let onClose: () -> Void

    private var grouped: [(locale: String, items: [(device: ScreenshotDisplayType, slot: Int, state: String, fileName: String)])] {
        let byLocale = Dictionary(grouping: items, by: { $0.locale })
        return byLocale.keys.sorted().map { locale in
            let rows = byLocale[locale] ?? []
            return (locale, rows.map { (device: $0.device, slot: $0.slot, state: $0.state, fileName: $0.fileName) })
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(grouped, id: \.locale) { group in
                        localeSection(group.locale, group.items)
                    }
                }
                .padding(20)
            }

            footer
        }
        .frame(minWidth: 640, idealWidth: 720, minHeight: 480, idealHeight: 560)
        .background(AppColors.windowBg)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "hourglass")
                .foregroundStyle(AppColors.warningOrange)
            VStack(alignment: .leading, spacing: 1) {
                Text("Screenshots still processing")
                    .font(.headline)
                    .foregroundStyle(AppColors.textPrimary)
                Text("\(items.count) asset\(items.count == 1 ? "" : "s") across \(grouped.count) locale\(grouped.count == 1 ? "" : "s") — these are what ASC means by \"uploads in progress\" and block Add-for-Review.")
                    .font(.caption)
                    .foregroundStyle(AppColors.textSecondary)
                    .lineLimit(2)
            }
            Spacer()
            Button {
                onRefresh()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise")
                    Text("Refresh")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(AppColors.selectedBlue)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(AppColors.sidebarBg)
    }

    private func localeSection(_ locale: String, _ rows: [(device: ScreenshotDisplayType, slot: Int, state: String, fileName: String)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(LocaleHelper.flagEmoji(for: locale))
                Text(LocaleHelper.displayName(for: locale))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(AppColors.textPrimary)
                Text(locale)
                    .font(.caption2)
                    .foregroundStyle(AppColors.textTertiary)
                Spacer()
                Text("\(rows.count) pending")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(AppColors.warningOrange)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(AppColors.warningOrange.opacity(0.15))
                    .clipShape(Capsule())
            }
            ForEach(rows, id: \.fileName) { row in
                HStack(spacing: 8) {
                    Image(systemName: row.device.iconName)
                        .foregroundStyle(AppColors.textTertiary)
                        .frame(width: 16)
                    Text("\(row.device.label) slot \(row.slot)")
                        .font(.caption)
                        .foregroundStyle(AppColors.textSecondary)
                        .frame(width: 160, alignment: .leading)
                    Text(row.fileName)
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                        .lineLimit(1)
                    Spacer()
                    Text(row.state)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(AppColors.warningOrange)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(AppColors.warningOrange.opacity(0.15))
                        .clipShape(Capsule())
                }
            }
        }
        .padding(12)
        .background(AppColors.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var footer: some View {
        HStack {
            Text("Apple's pipeline usually clears these within 1–2 minutes. Hit Refresh after a short wait; anything still listed after ~5 min likely needs a re-upload via Fix Problems.")
                .font(.caption)
                .foregroundStyle(AppColors.textTertiary)
            Spacer()
            Button("Close") { onClose() }
                .buttonStyle(.plain)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(AppColors.cardBg)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .foregroundStyle(AppColors.textSecondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(AppColors.sidebarBg)
    }
}
