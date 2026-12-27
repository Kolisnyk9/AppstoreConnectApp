import SwiftUI
import AppKit

struct ScreenshotMergeSheet: View {
    @State var merge: PendingMerge
    let onConfirm: (PendingMerge) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(ScreenshotDisplayType.allCases, id: \.self) { device in
                        let slotsForDevice = merge.slots.filter { $0.device == device }
                        if !slotsForDevice.isEmpty {
                            deviceSection(device: device, slots: slotsForDevice)
                        }
                    }
                }
                .padding(20)
            }

            footer
        }
        .frame(minWidth: 720, idealWidth: 820, minHeight: 520, idealHeight: 640)
        .background(AppColors.windowBg)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(LocaleHelper.flagEmoji(for: merge.locale))
                .font(.title2)
            VStack(alignment: .leading, spacing: 1) {
                Text("Merge screenshots for \(LocaleHelper.displayName(for: merge.locale))")
                    .font(.headline)
                    .foregroundStyle(AppColors.textPrimary)
                Text(merge.locale)
                    .font(.caption2)
                    .foregroundStyle(AppColors.textTertiary)
            }
            Spacer()
            Button("Replace all") { setAll(useNew: true) }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(AppColors.selectedBlue)
            Button("Keep all") { setAll(useNew: false) }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(AppColors.textSecondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(AppColors.sidebarBg)
    }

    private func deviceSection(device: ScreenshotDisplayType, slots: [MergeSlotOption]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: device.iconName)
                    .foregroundStyle(AppColors.selectedBlue)
                Text(device.label)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(AppColors.textPrimary)
            }
            AppColors.divider.frame(height: 1)

            VStack(spacing: 8) {
                ForEach(slots) { slot in
                    mergeRow(slot: slot)
                }
            }
        }
        .padding(14)
        .background(AppColors.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func mergeRow(slot: MergeSlotOption) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("Slot \(slot.slot)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppColors.textSecondary)
                .frame(width: 60, alignment: .leading)

            mergeChoiceBox(
                title: "Current on App Store",
                isSelected: !selectedUseNew(slotID: slot.id),
                disabled: slot.existing == nil,
                onTap: { setUseNew(slotID: slot.id, false) }
            ) {
                if let existing = slot.existing {
                    RemoteThumbnail(screenshot: existing)
                } else {
                    emptySlotView
                }
            }

            mergeChoiceBox(
                title: "From folder",
                isSelected: selectedUseNew(slotID: slot.id),
                disabled: slot.incoming == nil,
                onTap: { setUseNew(slotID: slot.id, true) }
            ) {
                if let file = slot.incoming {
                    LocalThumbnail(file: file)
                } else {
                    emptySlotView
                }
            }

            Spacer()
        }
    }

    private var emptySlotView: some View {
        VStack(spacing: 2) {
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(AppColors.divider, style: StrokeStyle(lineWidth: 1, dash: [4]))
                .frame(width: 60, height: 108)
                .overlay {
                    Text("—")
                        .foregroundStyle(AppColors.textTertiary)
                }
            Text("none").font(.system(size: 8)).foregroundStyle(AppColors.textTertiary)
        }
    }

    private func mergeChoiceBox<Content: View>(
        title: String,
        isSelected: Bool,
        disabled: Bool,
        onTap: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) -> some View {
        Button {
            if !disabled { onTap() }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                        .font(.caption)
                        .foregroundStyle(isSelected ? AppColors.selectedBlue : AppColors.textTertiary)
                    Text(title)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(disabled ? AppColors.textTertiary : AppColors.textSecondary)
                }
                content()
            }
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? AppColors.selectedBlue.opacity(0.1) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isSelected ? AppColors.selectedBlue : AppColors.divider, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .opacity(disabled ? 0.5 : 1)
    }

    private var footer: some View {
        HStack {
            Text(summaryText)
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
                onConfirm(merge)
            } label: {
                Text("Apply & Upload")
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

    // MARK: - State helpers

    private var summaryText: String {
        let replacing = merge.slots.filter { $0.useNew && $0.existing != nil }.count
        let addingNew = merge.slots.filter { $0.useNew && $0.existing == nil && $0.incoming != nil }.count
        let keeping = merge.slots.filter { !$0.useNew && $0.existing != nil }.count
        return "Replacing \(replacing) • Adding \(addingNew) • Keeping \(keeping)"
    }

    private func selectedUseNew(slotID: String) -> Bool {
        merge.slots.first(where: { $0.id == slotID })?.useNew ?? false
    }

    private func setUseNew(slotID: String, _ value: Bool) {
        if let idx = merge.slots.firstIndex(where: { $0.id == slotID }) {
            merge.slots[idx].useNew = value
        }
    }

    private func setAll(useNew: Bool) {
        for i in merge.slots.indices {
            // only flip if that direction has content, else leave
            if useNew, merge.slots[i].incoming != nil {
                merge.slots[i].useNew = true
            } else if !useNew, merge.slots[i].existing != nil {
                merge.slots[i].useNew = false
            }
        }
    }
}
