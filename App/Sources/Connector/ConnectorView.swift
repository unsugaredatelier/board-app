#if os(macOS)
import SwiftUI

/// "보드 › 클로드 연결…": turns the connection on and shows the code the Claude extension asks for.
struct ConnectorView: View {
    static let windowID = "connector"

    @Environment(\.metrics) private var metrics
    private let connector = ClaudeConnector.shared
    @State private var copied = false
    @State private var renewing = false

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.l) {
            Toggle(isOn: Binding(get: { connector.state != .off }, set: { $0 ? connector.turnOn() : connector.turnOff() })) {
                Text("클로드가 보드를 읽고 고칠 수 있게 하기").typed(.row).foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .tint(Palette.accent)
            .accessibilityIdentifier("connector.on")

            Hairline()

            if case .failed(let problem) = connector.state {
                note(problem, color: Palette.accent)
                Button("다시 시도") { connector.turnOn() }.buttonStyle(.text(Palette.ink))
            } else if connector.state != .off, let code = connector.code {
                VStack(alignment: .leading, spacing: metrics.spacing.s) {
                    Text("연결 코드").typed(.label).tracking(0.3).foregroundStyle(Palette.ink2)
                    HStack(spacing: metrics.spacing.m) {
                        Text(code.prefix(6) + "••••••••").typed(.row).foregroundStyle(Palette.ink)
                            .accessibilityLabel("연결 코드")
                        Spacer(minLength: 0)
                        Button("새로 만들기") { renewing = true }.buttonStyle(.text(Palette.ink2))
                        Button(copied ? "복사했어요" : "복사") { copy(code) }.buttonStyle(.text(Palette.accent))
                            .accessibilityIdentifier("connector.copy")
                    }
                    note("클로드 데스크톱 앱에 확장 프로그램 ‘보드’를 설치할 때 이 코드를 붙여 넣으세요.")
                    if let used = connector.lastUsed {
                        note("클로드가 마지막으로 쓴 때: \(used.formatted(date: .omitted, time: .shortened))")
                    }
                }
            }

            note("이 맥 안에서만 연결돼요. 클로드가 읽은 보드 내용은 답을 만들기 위해 Anthropic으로 전송돼요. 클로드는 보드나 카드를 지울 수 없어요.")
        }
        .padding(metrics.margin)
        .frame(width: 460, alignment: .leading)
        .background(Palette.surface)
        .confirmationDialog("연결 코드를 새로 만들까요?", isPresented: $renewing) {
            Button("새로 만들기") { connector.renewCode(); copied = false }
            Button("취소", role: .cancel) {}
        } message: {
            Text("지금 코드는 바로 못 쓰게 돼요. 클로드의 확장 프로그램 설정에도 새 코드를 넣어야 해요.")
        }
    }

    private func copy(_ code: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)
        copied = true
    }

    private func note(_ text: String, color: Color = Palette.ink2) -> some View {
        Text(text).typed(.meta).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }
}

/// In the app menu, where settings are.
struct ConnectorCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .appSettings) {
            Button("클로드 연결…") { openWindow(id: ConnectorView.windowID) }
        }
    }
}
#endif
