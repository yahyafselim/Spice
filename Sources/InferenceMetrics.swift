import Foundation

enum MuseEffort: String {
    case direct, low, medium, high, xhigh

    static func resolve(_ options: [String: Any], research: Bool) -> Self {
        Self(rawValue: options["effort"] as? String ?? "") ?? (research ? .medium : .high)
    }
}

struct InferenceMetrics {
    private let start = ContinuousClock.now
    private var firstReasoning: Double?
    private var firstAnswer: Double?
    private var firstOutput: Double?
    private var peakRSS: UInt64 = 0
    private var lastSample = -1.0
    private var usage: [String: Any] = [:]
    private var timings: [String: Any] = [:]

    private var elapsed: Double {
        let duration = start.duration(to: .now).components
        return Double(duration.seconds) + Double(duration.attoseconds) / 1e18
    }

    mutating func observe(_ item: [String: Any], pid: pid_t?) {
        if let values = item["usage"] as? [String: Any] { usage.merge(values) { _, new in new } }
        if let values = item["timings"] as? [String: Any] { timings.merge(values) { _, new in new } }
        let now = elapsed
        if let pid, now - lastSample >= 0.5 {
            lastSample = now
            var info = proc_taskinfo()
            let size = Int32(MemoryLayout<proc_taskinfo>.size)
            if proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size {
                peakRSS = max(peakRSS, info.pti_resident_size)
            }
        }
        guard let choices = item["choices"] as? [[String: Any]],
              let delta = choices.first?["delta"] as? [String: Any] else { return }
        if firstReasoning == nil, let text = delta["reasoning_content"] as? String, !text.isEmpty { firstReasoning = now }
        if firstAnswer == nil, let text = delta["content"] as? String, !text.isEmpty { firstAnswer = now }
        if firstOutput == nil, firstReasoning != nil || firstAnswer != nil || delta["tool_calls"] != nil { firstOutput = now }
    }

    func report(effort: MuseEffort?, truncated: Bool) -> String {
        let total = elapsed
        var fields = [effort.map { "GGUF " + $0.rawValue } ?? "Everyday"]
        if let ms = timings["prompt_ms"] as? Double { fields.append(String(format: "prompt %.2f s", ms / 1000)) }
        if let firstOutput { fields.append(String(format: "%.2f s to first output", firstOutput)) }
        if let firstReasoning { fields.append(String(format: "reasoning at %.2f s", firstReasoning)) }
        if let firstAnswer { fields.append(String(format: "answer at %.2f s", firstAnswer)) }
        fields.append(String(format: "%.2f s total", total))
        if let prompt = usage["prompt_tokens"] as? Int {
            let details = usage["prompt_tokens_details"] as? [String: Any]
            if let cached = details?["cached_tokens"] as? Int {
                fields.append("\(cached) of \(prompt) prompt tokens cached")
            } else { fields.append("\(prompt) prompt tokens") }
        }
        if let count = usage["completion_tokens"] as? Int ?? timings["predicted_n"] as? Int {
            fields.append("\(count) generated tokens")
            if effort == nil, let details = usage["completion_tokens_details"] as? [String: Any],
               let reasoning = details["reasoning_tokens"] as? Int, (0...count).contains(reasoning) {
                fields.append("\(reasoning) reasoning, \(count - reasoning) other")
            }
            if let rate = timings["predicted_per_second"] as? Double, rate > 0 {
                fields.append(String(format: "%.1f tok/s", rate))
            } else if let firstOutput, count > 1, total > firstOutput {
                fields.append(String(format: "~%.1f tok/s", Double(count - 1) / (total - firstOutput)))
            }
        }
        if peakRSS > 0 { fields.append(String(format: "%.2f GB sampled server RSS peak", Double(peakRSS) / 1e9)) }
        if truncated { fields.append("output limit reached") }
        return fields.joined(separator: " · ")
    }
}
