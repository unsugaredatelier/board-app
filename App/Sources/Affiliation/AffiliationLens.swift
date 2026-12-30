import SwiftUI
import SwiftData
import BoardCore
import BoardData

/// Which affiliation the whole app shows. Not stored: the app opens on everything.
@MainActor
@Observable
final class AffiliationScope {
    static let shared = AffiliationScope()

    /// `nil` = everything.
    var current: UUID?
    @ObservationIgnored private var leftAt: Date?

    /// Away longer than this, coming back counts as opening the app again.
    private static let away: TimeInterval = 10 * 60

    func appLeft() { leftAt = .now }

    func appReturned() {
        if let leftAt, Date.now.timeIntervalSince(leftAt) > Self.away { current = nil }
        leftAt = nil
    }
}

/// The affiliations, and what the current choice lets through: `@AffiliationLens private var lens`.
@MainActor
@propertyWrapper
struct AffiliationLens: DynamicProperty {
    @Query(sort: [SortDescriptor(\Affiliation.sortIndex), SortDescriptor(\Affiliation.createdAt)])
    private var records: [Affiliation]

    init() {}

    var wrappedValue: AffiliationLens { self }

    /// Named ones, in order.
    var all: [Affiliation] {
        var seen = Set<UUID>()
        return records.filter { !$0.isBlank && seen.insert($0.id).inserted }
    }

    /// The chosen one, unless it was deleted meanwhile.
    var scope: UUID? {
        AffiliationScope.shared.current.flatMap { id in all.contains { $0.id == id } ? id : nil }
    }

    var scopeName: String { all.first { $0.id == scope }?.name ?? "전체" }

    func shows(_ board: Board) -> Bool {
        guard let scope else { return true }
        return board.affiliations.contains(scope)
    }

    /// Whether a sidebar row stays: the board itself or a sub-board belongs to the choice.
    func showsBranch(_ board: Board) -> Bool {
        scope == nil || shows(board) || board.descendants.contains { $0.role == .board && shows($0) }
    }

    func isDecided(_ board: Board) -> Bool {
        let ids = board.affiliations
        return !ids.isEmpty && all.contains { ids.contains($0.id) }
    }

    /// "가게 · 서비스", or `nil` when undecided.
    func names(of board: Board) -> String? { AffiliationNames(all).full(board) }

    /// Areas' own boards that belong nowhere yet.
    func undecided(in boards: [Board]) -> [Board] {
        boards.filter {
            $0.parent == nil && $0.role == .board && $0.rootCategory != .inbox && $0.rootCategory != .archives && !isDecided($0)
        }
    }
}

extension Affiliation {
    var isBlank: Bool { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// Names a board's affiliations, in full or as short marks ("가·서").
@MainActor
struct AffiliationNames {
    private struct Entry { let id: UUID, name: String, mark: String }
    private let entries: [Entry]

    init(_ all: [Affiliation]) {
        let marks = AffiliationMark.short(all.map(\.name))
        entries = zip(all, marks).map { Entry(id: $0.id, name: $0.name, mark: $1) }
    }

    func full(_ board: Board) -> String? { joined(board, " · ", \.name) }
    func short(_ board: Board) -> String? { joined(board, "·", \.mark) }

    private func joined(_ board: Board, _ separator: String, _ part: (Entry) -> String) -> String? {
        let ids = board.affiliations
        let parts = entries.filter { ids.contains($0.id) }.map(part)
        return parts.isEmpty ? nil : parts.joined(separator: separator)
    }
}

/// The gray mark at the end of a row.
struct AffiliationTag: View {
    let board: Board
    let names: AffiliationNames

    var body: some View {
        if let short = names.short(board) {
            Text(short).typed(.index).foregroundStyle(Palette.ink3).lineLimit(1).fixedSize()
                .accessibilityLabel("소속 " + (names.full(board) ?? short))
        }
    }
}

// MARK: The switch

/// 전체 · one word per affiliation, the chosen one underlined. Becomes a menu where they don't fit.
struct AffiliationSwitch: View {
    let edit: () -> Void
    @AffiliationLens private var lens
    @Environment(\.metrics) private var metrics

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DeviceClass.current == .mac ? 10 : 16) {
                tab("전체", nil)
                ForEach(lens.all) { tab($0.name, $0.id) }
                Spacer(minLength: 0)
                Button(action: edit) {
                    Image(systemName: "ellipsis").foregroundStyle(Palette.ink3)
                        .frame(minWidth: metrics.minHitTarget * 0.8, minHeight: metrics.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("소속 편집")
                .help("소속 편집")
            }
            AffiliationMenu(edit: edit).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func tab(_ name: String, _ id: UUID?) -> some View {
        let active = lens.scope == id
        return Button { AffiliationScope.shared.current = id } label: {
            Text(name)
                .fontWeight(active ? .semibold : .regular)
                .typed(.meta)
                .foregroundStyle(active ? Palette.ink : Palette.ink2)
                .lineLimit(1)
                .fixedSize()
                .padding(.vertical, 5)
                .overlay(alignment: .bottom) { if active { Rectangle().fill(Palette.ink).frame(height: 1.5) } }
                .frame(minHeight: metrics.minHitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("scope.\(name)")
    }
}

/// The same choice as a small menu: "가게 ▾".
struct AffiliationMenu: View {
    var edit: (() -> Void)? = nil
    @AffiliationLens private var lens
    @Environment(\.metrics) private var metrics

    var body: some View {
        if !lens.all.isEmpty {
            Menu {
                AffiliationOptions(lens: lens)
                if let edit {
                    Divider()
                    Button("소속 편집…", action: edit)
                }
            } label: {
                HStack(spacing: 4) {
                    Text(lens.scopeName).typed(.button).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(lens.scope == nil ? Palette.ink2 : Palette.ink)
                .frame(minHeight: metrics.minHitTarget)
                .contentShape(Rectangle())
            }
            #if os(macOS)
            .menuStyle(.borderlessButton)
            #endif
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("소속: \(lens.scopeName)")
            .accessibilityIdentifier("scope.menu")
        }
    }
}

/// Menu lines for the choice, to go inside another menu.
struct AffiliationOptions: View {
    let lens: AffiliationLens

    var body: some View {
        Picker("소속", selection: Binding(get: { lens.scope }, set: { AffiliationScope.shared.current = $0 })) {
            Text("전체").tag(UUID?.none)
            ForEach(lens.all) { Text($0.name).tag(UUID?.some($0.id)) }
        }
        .pickerStyle(.inline)
    }
}

/// "다른 소속에 기한 지난 일 2개": what the choice hides but shouldn't be forgotten.
struct HiddenOverdueNote: View {
    let boards: [Board]
    @AffiliationLens private var lens
    @Environment(\.metrics) private var metrics

    var body: some View {
        let count = lens.scope == nil ? 0 : boards.filter {
            $0.category?.isHiddenByDefault != true && TaskQuery.isOverdue($0) && !lens.shows($0)
        }.count
        if count > 0 {
            Button("다른 소속에 기한 지난 일 \(count)개") { AffiliationScope.shared.current = nil }
                .buttonStyle(.text(Palette.ink2))
                .frame(minHeight: metrics.minHitTarget)
                .help("전체 보기")
        }
    }
}
