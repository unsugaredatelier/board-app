import SwiftUI
import BoardCore

/// The API key, the model and what the person's own words mean.
struct CaptureSettingsView: View {
    @Environment(\.metrics) private var metrics
    @Bindable private var settings = CaptureSettings.shared
    @State private var key = ""
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: metrics.spacing.xl) {
                section("OpenAI API 키") {
                    if settings.hasKey {
                        HStack {
                            Label("키가 저장되어 있어요", systemImage: "checkmark").foregroundStyle(Palette.ink)
                            Spacer(minLength: metrics.spacing.s)
                            Button("지우기") { save("") }.buttonStyle(.text(Palette.accent))
                                .accessibilityIdentifier("capture.key.remove")
                        }
                        .typed(.row)
                        .frame(minHeight: metrics.minHitTarget)
                    } else {
                        HStack(spacing: metrics.spacing.m) {
                            SecureField("sk-…", text: $key)
                                .textFieldStyle(.plain)
                                .autocorrectionDisabled()
                                #if os(iOS)
                                .textInputAutocapitalization(.never)
                                #endif
                                .onSubmit { save(key) }
                                .accessibilityIdentifier("capture.key")
                            Button("저장") { save(key) }
                                .buttonStyle(.text(trimmedKey.isEmpty ? Palette.ink4 : Palette.accent))
                                .disabled(trimmedKey.isEmpty)
                        }
                        .typed(.row)
                        .frame(minHeight: metrics.minHitTarget)
                        .overlay(alignment: .bottom) { Hairline() }
                    }
                    if let problem { note(problem, color: Palette.accent) }
                    note("키는 이 기기의 키체인에만 저장되고, iCloud 키체인을 켜 두었다면 내 다른 기기에서도 쓸 수 있어요.")
                    if let url = URL(string: "https://platform.openai.com/api-keys") {
                        Link("OpenAI에서 키 만들기", destination: url).typed(.button).foregroundStyle(Palette.ink)
                    }
                }
                section("모델") {
                    Picker("모델", selection: $settings.model) {
                        ForEach(CaptureModelChoice.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                section("분류 힌트") {
                    TextEditor(text: $settings.hints)
                        .typed(.row)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 120)
                        .padding(metrics.spacing.s)
                        .background(Palette.fill, in: RoundedRectangle(cornerRadius: metrics.rowRadius, style: .continuous))
                        .accessibilityIdentifier("capture.hints")
                    note("내가 자주 쓰는 말의 뜻을 한 줄에 하나씩 적어 두면 분류할 때 참고해요. 예: 정산 = 매장 월말 정산")
                }
                note("분류할 때 적은 글, 보드 이름, 소속 이름, 분류 힌트, 최근에 고친 분류가 OpenAI로 전송돼요. 보드 안의 내용은 보내지 않아요. 힌트와 고친 분류는 이 기기에만 남아요.")
            }
            .padding(metrics.margin)
            .frame(maxWidth: metrics.column, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Palette.surface)
        .navigationTitle("등록 설정")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear { settings.refreshKey() }
    }

    private var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save(_ value: String) {
        do {
            try settings.setKey(value)
            key = ""
            problem = nil
        } catch {
            let code = (error as? CaptureKey.Failure).map { " (\($0.status))" } ?? ""
            problem = "키체인에 저장하지 못했어요." + code
        }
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
