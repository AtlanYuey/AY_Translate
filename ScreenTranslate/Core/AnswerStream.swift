import Foundation

/// Picks the finished items out of a JSON answer that is still being written:
/// every complete object directly inside an array, in order of arrival.
nonisolated struct FinishedItems {
    private var open: [UInt8] = []
    private var inString = false, escaped = false
    private var item: [UInt8]?
    private var itemDepth = 0

    mutating func append(_ text: String) -> [Data] {
        var finished: [Data] = []
        for byte in text.utf8 {
            item?.append(byte)
            if inString {
                if escaped { escaped = false }
                else if byte == UInt8(ascii: "\\") { escaped = true }
                else if byte == UInt8(ascii: "\"") { inString = false }
                continue
            }
            switch byte {
            // A remark before the answer may contain quotation marks.
            case UInt8(ascii: "\"") where !open.isEmpty: inString = true
            case UInt8(ascii: "{"):
                if item == nil, open.last == UInt8(ascii: "[") { item = [byte]; itemDepth = open.count }
                open.append(byte)
            case UInt8(ascii: "["): open.append(byte)
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                if !open.isEmpty { open.removeLast() }
                if let complete = item, open.count == itemDepth {
                    finished.append(Data(complete))
                    item = nil
                }
            default: break
            }
        }
        return finished
    }
}

/// Chat completions sent as server events (`data: {…}` lines).
nonisolated enum ChatStream {
    private struct Event: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable { let content: String?; let refusal: String? }
            let delta: Delta?
            let finish_reason: String?
        }
        struct Problem: Decodable { let code: Int?
            private enum CodingKeys: CodingKey { case code }
            init(from decoder: Decoder) throws { code = try? decoder.container(keyedBy: CodingKeys.self).decode(Int.self, forKey: .code) }
        }
        let choices: [Choice]?
        let usage: ChatUsage?
        let error: Problem?
    }

    private static func event(_ line: Data) -> Event? {
        line.starts(with: Data("data:".utf8)) ? try? JSONDecoder().decode(Event.self, from: Data(line.dropFirst(5))) : nil
    }

    /// The text one line adds to the answer.
    static func addition(in line: Data) -> String? { event(line)?.choices?.first?.delta?.content }

    /// A service may ignore the wish for a stream and answer in one piece.
    static func isStream(_ data: Data) -> Bool {
        let start = data.prefix(64).drop { $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }
        return start.starts(with: Data("data:".utf8)) || start.starts(with: Data("event:".utf8)) || start.starts(with: Data(":".utf8))
    }

    /// The finished answer, held to the same rules as one sent in one piece.
    static func answer(in stream: Data, meter: UsageMeter?) throws -> String {
        var text = "", finish: String?, refused = false, usage: ChatUsage?
        for line in stream.split(whereSeparator: { $0 == 0x0A || $0 == 0x0D }) {
            guard let event = event(Data(line)) else { continue }
            if let problem = event.error { throw problem.code.map { AIServiceError.http($0) } ?? AIServiceError.transport }
            // Some services repeat the running total with every event.
            usage = event.usage ?? usage
            guard let choice = event.choices?.first else { continue }
            text += choice.delta?.content ?? ""
            if choice.delta?.refusal?.isEmpty == false { refused = true }
            finish = choice.finish_reason ?? finish
        }
        if let usage { meter?.add(usage.counted) }
        if finish == "length" { throw AIServiceError.outputTruncated }
        if finish == "content_filter" || refused { throw AIServiceError.contentBlocked }
        // Without a closing reason the answer may be cut off anywhere.
        guard finish != nil else { throw AIServiceError.transport }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AIServiceError.emptyResponse }
        return text
    }
}

nonisolated struct ChatUsage: Decodable {
    let prompt_tokens: Int?
    let completion_tokens: Int?
    let total_tokens: Int?
    /// Hidden reasoning is billed as output; some providers report it
    /// only through the total.
    var counted: AIUsage {
        let input = max(0, prompt_tokens ?? 0)
        let output = max(max(0, completion_tokens ?? 0), (total_tokens ?? 0) - input)
        return AIUsage(input: input, output: output)
    }
}
