import SwiftUI
import BoardCore

/// Draft values stay outside SwiftData until the user confirms.
struct EventComposer: View {
    let commit: (String, DateInterval, Bool) -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.metrics) private var metrics
    @FocusState private var focused: Bool
    @State private var title = ""
    @State private var allDay = false
    @State private var start: Date
    @State private var end: Date
    @State private var failed = false

    init(day: Date, commit: @escaping (String, DateInterval, Bool) -> Bool) {
        let suggested = EventTiming.suggestedStart(on: day)
        _start = State(initialValue: suggested)
        _end = State(initialValue: suggested.addingTimeInterval(3600))
        self.commit = commit
    }

    private var name: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var last: Date { EventTiming.lastDay(start: start, end: end) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: metrics.spacing.l) {
                    Text("수집함 / 새 일정").typed(.label).foregroundStyle(Palette.ink2)
                    TextField("일정 제목", text: $title)
                        .accessibilityIdentifier("composer.title")
                        .textFieldStyle(.plain).typed(.title).focused($focused)
                        .onSubmit(submit).submitLabel(.done)
                        .padding(.bottom, metrics.spacing.s)
                        .overlay(alignment: .bottom) { Hairline() }
                    Toggle("종일", isOn: $allDay)
                    DatePicker("시작", selection: Binding(get: { start }, set: { new in
                        let span = EventTiming.moving(start: start, end: end, to: new, allDay: allDay)
                        start = span.start
                        end = span.end
                    }), displayedComponents: allDay ? [.date] : [.date, .hourAndMinute])
                    if allDay {
                        DatePicker("마지막 날", selection: Binding(get: { last }, set: {
                            end = EventTiming.allDay(from: start, through: $0).end
                        }), in: Calendar.current.startOfDay(for: start)..., displayedComponents: .date)
                    } else {
                        DatePicker("종료", selection: $end, in: start...)
                    }
                    if failed { Text("일정을 만들지 못했어요. 다시 시도해 주세요.").typed(.meta) }
                }
                .padding(metrics.margin)
            }
            .background(Palette.surface)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() }.accessibilityIdentifier("composer.cancel") }
                ToolbarItem(placement: .confirmationAction) {
                    Button("추가", action: submit).disabled(name.isEmpty).accessibilityIdentifier("composer.save")
                }
            }
        }
        .tint(Palette.accent)
        .onAppear { focused = true }
        .interactiveDismissDisabled(!name.isEmpty)
        #if os(macOS)
        .frame(width: 440, height: 360)
        #endif
        .presentationDetents([.medium, .large])
    }

    private func submit() {
        guard !name.isEmpty else { return }
        let span = allDay ? EventTiming.allDay(from: start, through: last) : DateInterval(start: start, end: max(start, end))
        if commit(name, span, allDay) { dismiss() } else { failed = true }
    }
}
