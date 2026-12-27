import SwiftUI

// Shared building blocks so every section reads the same: one page header, one search field,
// one chip style, one status badge, one empty state.

// MARK: - Page Header

/// Title row used at the top of every section: app breadcrumb, title, optional subtitle,
/// and trailing actions.
struct PageHeader<Actions: View>: View {
    let appName: String
    let title: String
    var subtitle: String?
    @ViewBuilder var actions: () -> Actions

    init(appName: String, title: String, subtitle: String? = nil, @ViewBuilder actions: @escaping () -> Actions = { EmptyView() }) {
        self.appName = appName
        self.title = title
        self.subtitle = subtitle
        self.actions = actions
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(appName)
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                    Text(title)
                }
                .font(.caption)
                .foregroundStyle(AppColors.textTertiary)

                Text(title)
                    .font(.title2.bold())
                    .foregroundStyle(AppColors.textPrimary)

                if let subtitle {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(AppColors.textSecondary)
                }
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) { actions() }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(AppColors.sidebarBg)
        .overlay(alignment: .bottom) { AppColors.divider.frame(height: 1) }
    }
}

// MARK: - Buttons

/// Square icon button used for header actions (reload, layout toggles, info).
struct IconButton: View {
    let systemImage: String
    var help: String
    var isActive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.callout)
                .foregroundStyle(isActive ? AppColors.selectedBlue : AppColors.textSecondary)
                .frame(width: 32, height: 32)
                .background(isActive ? AppColors.selectedBlue.opacity(0.15) : AppColors.cardBg)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// MARK: - Search Field

struct SearchField: View {
    @Binding var text: String
    var prompt: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(AppColors.textTertiary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.callout)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(AppColors.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(AppColors.inputBg)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Filter Chip

/// Capsule toggle with an optional count, used in filter bars.
struct FilterChip: View {
    let label: String
    var icon: String?
    var count: Int?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon).font(.caption2)
                }
                Text(label)
                    .font(.caption.weight(.semibold))
                if let count {
                    Text("\(count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(isSelected ? AppColors.selectedBlue : AppColors.textTertiary)
                }
            }
            .foregroundStyle(isSelected ? AppColors.selectedBlue : AppColors.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(isSelected ? AppColors.selectedBlue.opacity(0.15) : AppColors.inputBg)
            .overlay(Capsule().stroke(isSelected ? AppColors.selectedBlue : Color.clear, lineWidth: 1))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Status Badge

struct StatusBadge: View {
    let label: String
    let color: Color
    var icon: String?

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon).font(.system(size: 9, weight: .bold))
            } else {
                Circle().frame(width: 6, height: 6)
            }
            Text(label)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(color.opacity(0.14))
        .clipShape(Capsule())
        .fixedSize()
    }
}

/// Small "New" pill, mirroring App Store Connect's sidebar marker.
struct NewBadge: View {
    var body: some View {
        Text("New")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(AppColors.selectedBlue)
            .clipShape(Capsule())
    }
}

// MARK: - Empty State

struct EmptyStateView<Action: View>: View {
    let icon: String
    let title: String
    var message: String?
    var tint: Color = AppColors.textTertiary
    @ViewBuilder var action: () -> Action

    init(icon: String, title: String, message: String? = nil, tint: Color = AppColors.textTertiary, @ViewBuilder action: @escaping () -> Action = { EmptyView() }) {
        self.icon = icon
        self.title = title
        self.message = message
        self.tint = tint
        self.action = action
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 44))
                .foregroundStyle(tint)
            Text(title)
                .font(.title3.bold())
                .foregroundStyle(AppColors.textPrimary)
            if let message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(AppColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }
            action()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Card

extension View {
    /// Standard rounded card surface.
    func cardStyle(padding: CGFloat = 16) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColors.cardBg)
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
