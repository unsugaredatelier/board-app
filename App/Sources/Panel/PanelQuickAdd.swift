import SwiftUI
import BoardCore
import BoardData

/// What the quick field will create, kept per tab so switching never loses a half-typed line.
struct PanelDraft {
    var text = ""
    /// Task: due date. Event: start.
    var date: Date?
    /// Task: `date` carries a time. Event: not all day.
    var timed = false

    var title: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func empty(_ role: BoardRole) -> PanelDraft {
        role == .event ? PanelDraft(date: EventTiming.suggestedStart(), timed: true) : PanelDraft()
    }
}

/// "+ 태스크 추가": one filled field. While it is in use a second line sets the date, so a task
/// or an event is complete without opening its details.
struct PanelQuickAdd: View {
    let role: BoardRole
    @Binding var draft: PanelDraft
    var focused: FocusState<Bool>.Binding
    let disabled: Bool
    let submit: () -> Void

    @Environment(\.metrics) private var metrics
    @State private var picking = false

    private var expanded: Bool {
        focused.wrappedValue || picking || !draft.title.isEmpty || (role == .task && draft.date != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: metrics.spacing.s) {
                Image(systemName: "plus")
                    .font(.system(size: DeviceClass.current == .mac ? 12 : 15, weight: .semibold))
                    .foregroundStyle(focused.wrappedValue ? Palette.accent : Palette.ink2)
                    .frame(width: metrics.checkbox)
                    .accessibilityHidden(true)
                TextField(role == .task ? "태스크 추가" : "일정 추가", text: $draft.text)
                    .textFieldStyle(.plain)
                    .typed(.row)
                    .foregroundStyle(Palette.ink)
                    .disabled(disabled)
                    .focused(focused)
                    .onSubmit(submit)
                    .submitLabel(.done)
            }
            .frame(minHeight: metrics.listRowHeight)
            .contentShape(Rectangle())
            .onTapGesture { focused.wrappedValue = true }
            if expanded {
                HStack(spacing: metrics.spacing.s) {
                    dateChip
                    Spacer(minLength: 0)
                    if !disabled && !draft.title.isEmpty {
                        Button("추가", action: submit).buttonStyle(.text(Palette.accent))
                    }
                }
                .padding(.bottom, metrics.spacing.s)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, metrics.spacing.s + 2)
        .background(Palette.fill, in: RoundedRectangle(cornerRadius: metrics.rowRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: metrics.rowRadius, style: .continuous)
                .strokeBorder(focused.wrappedValue ? Palette.hairlineStrong : .clear, lineWidth: 1)
        }
        .animation(Motion.quick, value: expanded)
    }

    private var dateChip: some View {
        Button { picking = true } label: {
            HStack(spacing: metrics.spacing.xs) {
                Image(systemName: "calendar").imageScale(.small)
                Text(chipText).lineLimit(1)
            }
            .typed(.meta)
            .foregroundStyle(draft.date == nil ? Palette.ink2 : Palette.ink)
            .padding(.horizontal, metrics.spacing.s)
            .frame(minHeight: DeviceClass.current == .mac ? 24 : 34)
            .background(Palette.fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(role == .task ? "마감일" : "날짜와 시간")
        .accessibilityValue(chipText)
        .popover(isPresented: $picking, arrowEdge: .bottom) {
            PanelDatePicker(role: role, date: $draft.date, timed: $draft.timed) { picking = false }
                .presentationCompactAdaptation(.popover)
        }
    }

    private var chipText: String {
        guard let date = draft.date else { return "날짜" }
        let day = ScheduleFormat.relativeDay(date)
        if draft.timed { return day + " " + date.formatted(date: .omitted, time: .shortened) }
        return role == .event ? day + " 종일" : day
    }
}

/// Shortcuts first, then a month, then an optional time.
private struct PanelDatePicker: View {
    let role: BoardRole
    @Binding var date: Date?
    @Binding var timed: Bool
    let close: () -> Void

    @Environment(\.metrics) private var metrics

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.m) {
            HStack(spacing: metrics.spacing.s) {
                shortcut("오늘", 0)
                shortcut("내일", 1)
                shortcut("다음 주", 7)
                if role == .task {
                    Button("없음") { date = nil; timed = false; close() }.buttonStyle(PanelChipStyle())
                }
            }
            DatePicker("날짜", selection: Binding(get: { date ?? .now }, set: { move(to: $0) }), displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .tint(Palette.accent)
            HStack {
                Toggle("시간", isOn: Binding(get: { timed }, set: setTimed))
                    .toggleStyle(.switch)
                    .fixedSize()
                Spacer(minLength: metrics.spacing.m)
                if timed {
                    DatePicker("시각", selection: Binding(get: { date ?? .now }, set: { date = $0 }), displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .fixedSize()
                }
            }
            .typed(.row)
            .tint(Palette.accent)
            .frame(minHeight: 34)
        }
        .padding(metrics.spacing.l)
        .frame(width: DeviceClass.current == .mac ? 250 : 320)
    }

    private func shortcut(_ title: String, _ offset: Int) -> some View {
        Button(title) {
            move(to: Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now)
            close()
        }
        .buttonStyle(PanelChipStyle())
    }

    private func move(to day: Date) {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        guard timed, let date else { self.date = start; return }
        let time = calendar.dateComponents([.hour, .minute], from: date)
        self.date = calendar.date(bySettingHour: time.hour ?? 9, minute: time.minute ?? 0, second: 0, of: start) ?? start
    }

    private func setTimed(_ on: Bool) {
        timed = on
        let day = date ?? .now
        date = on ? EventTiming.suggestedStart(on: day) : Calendar.current.startOfDay(for: day)
    }
}

/// Small filled button for shortcuts.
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
