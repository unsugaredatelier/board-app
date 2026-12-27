import Foundation
import BoardCore

/// Sends the text to OpenAI and returns the checked items.
enum CaptureClient {
    /// UI tests: a fixed answer instead of the network, read by the same code as a real one.
    static var isScripted: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "uitestCapture")
        #else
        false
        #endif
    }

    static func sort(_ text: String, context: CaptureContext, model: String) async throws -> [CaptureDraft] {
        #if DEBUG
        if isScripted {
            try await Task.sleep(for: .seconds(1))
            return try CaptureReply.drafts(from: scriptedReply(context), context: context)
        }
        #endif
        guard let key = CaptureKey.read() else { throw CaptureError.badKey }
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
        request.httpMethod = "POST"
        // The answer comes in one piece once the model is done.
        request.timeoutInterval = 90
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try CaptureRequest.body(text: text, context: context, model: model)
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw CaptureError.busy
            default: throw CaptureError.offline
            }
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw CaptureReply.error(status: status, data: data) }
        return try CaptureReply.drafts(from: data, context: context)
    }

    /// Nothing sent or received is written to disk.
    private static let session = URLSession(configuration: .ephemeral)

    #if DEBUG
    private static func scriptedReply(_ context: CaptureContext) throws -> Data {
        let tomorrow = context.calendar.date(byAdding: .day, value: 1, to: context.now) ?? context.now
        let c = context.calendar.dateComponents([.year, .month, .day], from: tomorrow)
        let date = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        func item(_ title: String, _ kind: String, _ place: String, _ more: [String: Any] = [:]) -> [String: Any] {
            ["title": title, "note": "", "kind": kind, "place": place, "affiliations": [String](), "date": NSNull(), "time": NSNull(),
             "end_date": NSNull(), "end_time": NSNull(), "repeat": "none", "alarm_minutes_before": NSNull(),
             "question": NSNull(), "options": [[String: Any]]()].merging(more) { $1 }
        }
        let items = [
            item("구정 준비", "board", "projects", ["affiliations": ["가게"], "note": "작년보다 일주일 일찍 시작"]),
            item("포장재 주문", "task", "item:0"),
            item("위생점검", "event", "chores", ["affiliations": ["가게"], "date": date, "time": "15:00", "alarm_minutes_before": 30]),
            item("월말정산", "task", "areas", ["affiliations": ["가게"], "question": "매달 반복할까요?", "options": [
                ["label": "이번만", "changes": [[String: String]]()],
                ["label": "매달 마지막 평일", "changes": [["field": "repeat", "value": "monthly:last_workday"]]],
            ] as [[String: Any]]]),
            item("새 메뉴 가격을 올릴까", "board", "worries"),
        ]
        let answer = String(decoding: try JSONSerialization.data(withJSONObject: ["items": items]), as: UTF8.self)
        return try JSONSerialization.data(withJSONObject: ["status": "completed", "output": [
            ["type": "message", "content": [["type": "output_text", "text": answer]]],
        ]] as [String: Any])
    }
    #endif
}

extension CaptureError {
    var message: String {
        switch self {
        case .offline: "인터넷에 연결되지 않아 분류하지 못했어요. 적은 내용은 그대로 있어요."
        case .badKey: "API 키가 맞지 않아요. 설정에서 키를 다시 넣어 주세요."
        case .noAccess: "이 키로는 고른 모델을 쓸 수 없어요. OpenAI에서 키의 권한과 모델 사용 범위를 확인해 주세요."
        case .outOfCredit: "OpenAI 크레딧이 떨어졌거나 정해 둔 월 한도에 닿았어요."
        case .busy: "OpenAI가 지금 답하지 못하고 있어요. 잠시 뒤 다시 눌러 주세요."
        case .refused: "GPT가 이 내용은 분류하지 않겠다고 했어요. 수집함에 그대로 넣을 수 있어요."
        case .cutOff: "내용이 길어 답이 중간에 끊겼어요. 나눠서 등록해 주세요."
        case .unreadable: "분류 결과를 읽지 못했어요. 다시 눌러 주세요."
        case .other(let detail): "분류하지 못했어요. (\(detail))"
        }
    }

    /// Whether the settings page is where to fix it.
    var needsSettings: Bool { self == .badKey || self == .noAccess }
}
