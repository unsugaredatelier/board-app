import SwiftUI
import BoardData

/// "어디서나 클로드": turns the copy on, chooses what goes into it and lets Claude sign in.
struct AnywhereView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.metrics) private var metrics
    @AffiliationLens private var lens
    private let sync = AnywhereSync.shared
    @State private var copied: String?
    @State private var turningOff = false
    @State private var disconnecting = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: metrics.spacing.xl) {
                    main
                    if sync.isOn {
                        if !lens.all.isEmpty { section("올릴 소속") { affiliations } }
                        section("클로드에 연결하기") { connect }
                        section("연결 상태") { status }
                    }
                    note("보드와 카드의 글, 날짜, 링크, 파일 이름이 서버에 저장돼요. 사진, 파일, 손글씨 그림은 올리지 않아요. 클로드가 읽은 내용은 답을 만들기 위해 Anthropic으로 전송돼요. 클로드는 여기서 읽기만 할 수 있어요.")
                }
                .padding(metrics.margin)
                .frame(maxWidth: metrics.column, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Palette.surface)
            .navigationTitle("어디서나 클로드")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }.accessibilityIdentifier("anywhere.done")
                }
            }
        }
        .tint(Palette.accent)
        #if os(macOS)
        .frame(width: 520, height: 620)
        #endif
        .presentationDetents([.large])
        .task { await sync.refresh() }
        .onDisappear { sync.forgetCode() }
        .confirmationDialog("어디서나 클로드를 끌까요?", isPresented: $turningOff, titleVisibility: .visible) {
            Button("끄고 사본 지우기", role: .destructive) { Task { await sync.turnOff() } }
            Button("취소", role: .cancel) {}
        } message: {
            Text("서버에 있는 사본이 지워지고 클로드 연결도 끊겨요. 보드는 그대로 있어요.")
        }
        .confirmationDialog("클로드 연결을 모두 끊을까요?", isPresented: $disconnecting, titleVisibility: .visible) {
            Button("모두 끊기", role: .destructive) { Task { await sync.disconnect() } }
            Button("취소", role: .cancel) {}
        } message: {
            Text("다시 쓰려면 클로드에서 새 코드로 연결해야 해요.")
        }
    }

    private var main: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.s) {
            Toggle(isOn: Binding(get: { sync.isOn }, set: { on in
                if on { Task { await sync.turnOn() } } else { turningOff = true }
            })) {
                Text("폰과 웹의 클로드가 보드를 읽게 하기").typed(.row).foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .disabled(sync.isWorking || sync.state == nil)
            .frame(minHeight: metrics.minHitTarget)
            .accessibilityIdentifier("anywhere.on")
            if let problem = sync.problem {
                note(problem, color: Palette.accent)
                Button("다시 시도") { Task { await sync.refresh(); await sync.upload() } }.buttonStyle(.text(Palette.ink))
            }
        }
    }

    private var affiliations: some View {
        let excluded = sync.state?.excludedIDs ?? []
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(lens.all) { item in
                Toggle(isOn: Binding(get: { !excluded.contains(item.id) }, set: { on in
                    Task { await sync.exclude(on ? excluded.subtracting([item.id]) : excluded.union([item.id])) }
                })) {
                    Text(item.name).typed(.row).foregroundStyle(Palette.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .disabled(sync.isWorking)
                .frame(minHeight: metrics.listRowHeight)
                .overlay(alignment: .bottom) { Hairline() }
                .accessibilityIdentifier("anywhere.scope.\(item.name)")
            }
            note("끄면 그 소속에만 있는 보드는 서버에서 지워져요. 여러 소속에 있는 보드는 하나라도 켜져 있으면 올라가요.")
                .padding(.top, metrics.spacing.s)
        }
    }

    @ViewBuilder private var connect: some View {
        note("클로드의 설정 › 커넥터에서 ‘커스텀 커넥터 추가’를 누르고 이 주소를 붙여 넣으세요. 한 번만 하면 폰과 웹에서 모두 쓸 수 있어요.")
        if let address = sync.state?.mcpURL {
            HStack(spacing: metrics.spacing.m) {
                Text(address).typed(.row).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer(minLength: 0)
                copyButton(address).accessibilityIdentifier("anywhere.copy")
            }
            .frame(minHeight: metrics.listRowHeight)
            .overlay(alignment: .bottom) { Hairline() }
        }
        note("연결할 때 뜨는 화면에 아래 코드를 넣으세요. 코드는 10분 동안, 한 번만 쓸 수 있어요.")
        // Goes away by itself when it no longer works.
        TimelineView(.periodic(from: .now, by: 1)) { time in
            HStack(spacing: metrics.spacing.m) {
                if let pairing = sync.pairing, pairing.expiry > time.date {
                    Text(pairing.code.prefix(4) + " " + pairing.code.suffix(4))
                        .typed(.title).monospacedDigit().foregroundStyle(Palette.ink).textSelection(.enabled)
                        .accessibilityIdentifier("anywhere.code")
                    Spacer(minLength: 0)
                    copyButton(pairing.code)
                } else {
                    Button("연결 코드 만들기") { Task { await sync.makeCode() } }
                        .buttonStyle(.text(Palette.accent))
                        .disabled(sync.isWorking)
                        .accessibilityIdentifier("anywhere.makeCode")
                    Spacer(minLength: 0)
                }
            }
            .frame(minHeight: metrics.listRowHeight)
        }
    }

    @ViewBuilder private var status: some View {
        let connections = sync.state?.connections ?? 0
        row("사본", sync.isUploading ? "올리는 중…" : ago(sync.state?.asOf) ?? "아직 올리지 않았어요")
        row("클로드가 마지막으로 읽은 때", ago(sync.state?.lastRead) ?? "없음")
        row("연결된 클로드", connections == 0 ? "없음" : "\(connections)개")
        if connections > 0 {
            Button("모두 끊기") { disconnecting = true }
                .buttonStyle(.text(Palette.accent))
                .disabled(sync.isWorking)
                .frame(minHeight: metrics.listRowHeight)
        }
    }

    private func ago(_ milliseconds: Double?) -> String? {
        milliseconds.map { Date(timeIntervalSince1970: $0 / 1000).formatted(date: .abbreviated, time: .shortened) }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(spacing: metrics.spacing.m) {
            Text(title).foregroundStyle(Palette.ink2)
            Spacer(minLength: 0)
            Text(value).foregroundStyle(Palette.ink)
        }
        .typed(.meta)
        .frame(minHeight: metrics.listRowHeight)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .combine)
    }

    private func copyButton(_ text: String) -> some View {
        Button(copied == text ? "복사했어요" : "복사") {
            #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            #else
            UIPasteboard.general.string = text
            #endif
            copied = text
        }
        .buttonStyle(.text(Palette.accent))
        .fixedSize()
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: metrics.spacing.s) {
            Text(title).typed(.label).tracking(0.3).foregroundStyle(Palette.ink2).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func note(_ text: String, color: Color = Palette.ink2) -> some View {
        Text(text).typed(.meta).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }
}
