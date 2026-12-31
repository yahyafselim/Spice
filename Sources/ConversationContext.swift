import Foundation

struct ConversationContext {
    var byteLimit = ContextWindow.balanced.summaryBytes
    private(set) var entries: [String] = []

    mutating func archive(_ messages: [[String: Any]]) {
        for message in messages {
            guard let role = message["role"] as? String,
                  let raw = message["content"] as? String, !raw.isEmpty else { continue }
            let text = raw.components(separatedBy: "\n\n<local_reference_data>").first ?? raw
            switch role {
            case "user":
                entries.append("User request or instruction: " + Self.excerpt(text, limit: 520))
            case "assistant" where message["tool_calls"] == nil:
                entries.append("Earlier assistant report: " + Self.excerpt(text, limit: 220))
            case "tool" where text.hasPrefix("Saved ") || text.hasPrefix("Edited "):
                entries.append("Workspace or memory result: " + Self.excerpt(text, limit: 180))
            default: break
            }
        }
        while entries.joined(separator: "\n").utf8.count > byteLimit, !entries.isEmpty {
            // Drop prior assistant prose before dropping any user instructions.
            let discard = entries.firstIndex { $0.hasPrefix("Earlier assistant report:") } ?? 0
            entries.remove(at: discard)
        }
    }

    static func excerpt(_ text: String, limit: Int) -> String {
        guard text.utf8.count > limit else { return text }
        let bytes = text.utf8
        return String(decoding: bytes.prefix(limit * 2 / 3), as: UTF8.self)
            + "\n[… omitted …]\n" + String(decoding: bytes.suffix(limit / 3), as: UTF8.self)
    }

    static func toolOutput(_ output: String, name: String, ok: Bool, full: Bool) -> String {
        guard !full else { return output }
        switch name {
        case "run_python":
            let lines = output.split(separator: "\n", omittingEmptySubsequences: false)
            let compact = packRepeats(lines)
            let clipped = excerpt(compact, limit: ok ? 1_400 : 3_200)
            return clipped == output ? output : clipped + "\n[Full captured output is in Edit Review.]"
        case "list_files":
            let lines = output.split(separator: "\n")
            guard lines.count > 55 else { return output }
            return lines.prefix(50).joined(separator: "\n")
                + "\n[Showing 50 of \(lines.count) returned entries. List a subdirectory or use search_workspace.]"
        default:
            return output
        }
    }

    private static func packRepeats(_ lines: [Substring]) -> String {
        var result: [String] = []
        var start = 0
        while start < lines.count {
            var end = start + 1
            while end < lines.count && lines[end] == lines[start] { end += 1 }
            result.append(String(lines[start]))
            if end - start > 1 { result.append("[Previous line repeated \(end - start - 1) times.]") }
            start = end
        }
        return result.joined(separator: "\n")
    }

    static func estimatedUnits(_ messages: [[String: Any]]) -> Int {
        let bytes = (try? JSONSerialization.data(withJSONObject: messages).count) ?? 0
        return (bytes + 3) / 4
    }
}
