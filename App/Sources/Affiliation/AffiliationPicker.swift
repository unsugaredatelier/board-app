import SwiftUI
import BoardCore
import BoardData

/// A question waiting for an affiliation.
struct AffiliationRequest: Identifiable {
    let id = UUID()
    let title: String
    var message: String? = nil
    var current: Set<UUID> = []
    /// Offers "상위 보드를 따름" (answers `nil`).
    var canFollow = false
    let done: (Set<UUID>?) -> Void
}

/// Which affiliation something belongs to. One tap answers; several take "여러 소속 고르기".
struct AffiliationPicker: View {
    let request: AffiliationRequest

    @AffiliationLens private var lens
    @Environment(\.dismiss) private var dismiss
    @Environment(\.metrics) private var metrics
    @State private var several = false
    @State private var chosen: Set<UUID> = []
    @State private var answered: (() -> Void)?

    /// The usual pair: both businesses, when there are exactly two besides private life.
    private var pair: [Affiliation] {
        let businesses = lens.all.filter { $0.id != AffiliationIDs.personal }
        return businesses.count == 2 ? businesses : []
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(request.title).typed(.title).foregroundStyle(Palette.ink).lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: metrics.spacing.m)
                    Button("취소") { dismiss() }
                        .buttonStyle(.text(Palette.ink2))
                        .keyboardShortcut(.cancelAction)
                }
                if let message = request.message {
                    Text(message).typed(.meta).foregroundStyle(Palette.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, metrics.spacing.xs)
                }
                Hairline(color: Palette.hairlineStrong).padding(.top, metrics.spacing.m)
                if several { checklist } else { answers }
            }
            .padding(metrics.margin)
        }
        .background(Palette.surface)
        .onAppear { chosen = request.current }
        // Only once the sheet is gone: what follows may open a dialog or another screen.
        .onDisappear { answered?() }
        #if os(macOS)
        .frame(width: 340)
        .frame(minHeight: 280)
        #endif
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var answers: some View {
        ForEach(Array(lens.all.enumerated()), id: \.element.id) { index, item in
            answer(item.name, [item.id], key: index + 1)
        }
        if !pair.isEmpty {
            answer(pair.map(\.name).joined(separator: " · "), Set(pair.map(\.id)), key: lens.all.count + 1)
        }
        if request.canFollow {
            row("상위 보드를 따름", checked: request.current.isEmpty) { finish(nil) }
        }
        Button("여러 소속 고르기") { several = true }
            .buttonStyle(.text(Palette.ink2))
            .frame(minHeight: metrics.listRowHeight)
    }

    /// Answers at once; the number keys do too.
    @ViewBuilder
    private func answer(_ name: String, _ ids: Set<UUID>, key: Int) -> some View {
        let line = row(name, checked: request.current == ids) { finish(ids) }
            .accessibilityIdentifier("affiliation.pick.\(name)")
        if key < 10 {
            line.keyboardShortcut(KeyEquivalent(Character("\(key)")), modifiers: [])
        } else {
            line
        }
    }

    @ViewBuilder
    private var checklist: some View {
        ForEach(lens.all) { item in
            row(item.name, checked: chosen.contains(item.id)) {
                if chosen.remove(item.id) == nil { chosen.insert(item.id) }
            }
        }
        Button("완료") { finish(chosen) }
            .buttonStyle(.text(chosen.isEmpty ? Palette.ink4 : Palette.accent))
            .disabled(chosen.isEmpty)
            .frame(minHeight: metrics.listRowHeight)
    }

    private func row(_ name: String, checked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(name).typed(.row).foregroundStyle(Palette.ink).lineLimit(1)
                Spacer(minLength: metrics.spacing.s)
                if checked { Image(systemName: "checkmark").foregroundStyle(Palette.accent) }
            }
            .frame(minHeight: metrics.listRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityAddTraits(checked ? .isSelected : [])
    }

    private func finish(_ ids: Set<UUID>?) {
        answered = { request.done(ids) }
        dismiss()
    }
}
