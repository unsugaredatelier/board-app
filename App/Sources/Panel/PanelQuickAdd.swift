import SwiftUI
import BoardCore
import BoardData

/// "+ 태스크 추가": one filled field. The dates, repeat and alarms open below it as the same card
/// the finished item shows (`ScheduleFields`).
struct PanelQuickAdd: View {
    let role: BoardRole
    @Binding var text: String
    /// Whether the card with the fields is open.
    let expanded: Bool
    var focused: FocusState<Bool>.Binding
    let disabled: Bool
    let toggleFields: () -> Void
    let submit: () -> Void

    @Environment(\.metrics) private var metrics

    var body: some View {
        HStack(spacing: metrics.spacing.s) {
            Image(systemName: "plus")
                .font(.system(size: DeviceClass.current == .mac ? 12 : 15, weight: .semibold))
                .foregroundStyle(focused.wrappedValue ? Palette.accent : Palette.ink2)
                .frame(width: metrics.checkbox)
                .accessibilityHidden(true)
            TextField(role == .task ? "태스크 추가" : "일정 추가", text: $text)
                .textFieldStyle(.plain)
                .typed(.row)
                .foregroundStyle(Palette.ink)
                .disabled(disabled)
                .focused(focused)
                .onSubmit(submit)
                .submitLabel(.done)
            if !disabled && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("추가", action: submit)
                    .buttonStyle(.text(Palette.accent))
                    .fixedSize()
                    .accessibilityIdentifier("panel.add.submit")
            }
            Button(action: toggleFields) {
                Image(systemName: expanded ? "chevron.up" : "calendar")
                    .font(.system(size: DeviceClass.current == .mac ? 12 : 15, weight: .medium))
                    .foregroundStyle(Palette.ink2)
                    .frame(width: metrics.minHitTarget * 0.8, height: metrics.minHitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expanded ? "날짜·반복·알림 접기" : "날짜·반복·알림 정하기")
            .accessibilityIdentifier("panel.add.fields")
        }
        .frame(minHeight: metrics.listRowHeight)
        .contentShape(Rectangle())
        .onTapGesture { focused.wrappedValue = true }
        .padding(.leading, metrics.spacing.s + 2)
        .padding(.trailing, metrics.spacing.xs)
        .background(Palette.fill, in: RoundedRectangle(cornerRadius: metrics.rowRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: metrics.rowRadius, style: .continuous)
                .strokeBorder(focused.wrappedValue ? Palette.hairlineStrong : .clear, lineWidth: 1)
        }
    }
}

/// Small filled button.
struct PanelChipStyle: ButtonStyle {
    @Environment(\.metrics) private var metrics

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .typed(.meta)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: DeviceClass.current == .mac ? 26 : 36)
            .background(configuration.isPressed ? Palette.fillStrong : Palette.fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
    }
}
