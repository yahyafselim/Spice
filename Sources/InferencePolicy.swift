import Foundation

enum NgramMode: String {
    case auto, on, off

    static let key = "spiceNgramMode"
    static func current(_ defaults: UserDefaults = .standard) -> Self {
        Self(rawValue: defaults.string(forKey: key) ?? "") ?? .auto
    }

    func enabled(for effort: MuseEffort, deep: Bool) -> Bool {
        guard deep else { return false }
        switch self {
        case .auto: return effort == .high || effort == .xhigh
        case .on: return true
        case .off: return false
        }
    }
}

struct InferencePolicy {
    enum Scope { case all, memory, workspace, text }
    let scope: Scope
    let effort: MuseEffort

    init(_ prompt: String, skills: [String], requested: MuseEffort, adaptive: Bool) {
        func matches(_ words: String) -> Bool {
            prompt.range(of: "(?i)\\b(" + words + ")\\b", options: .regularExpression) != nil
        }
        let memory = matches("remember|recall|prescience|preferences?|memory|vault|notes?|forget|lessons?")
        let workspace = matches("workspace|files?|folders?|code|script|test|run|fix|edit|implement|debug|build|python|py|swift|js|html|css|project|repository|repo")
            || skills.contains { ["coding", "debugging", "ui-design", "liquid-glass", "ui-audit", "design-engineering", "accessibility", "motion-design", "design-references"].contains($0) }
        let text = matches("rewrite|summarize|translate|rephrase|summarise")
            || skills.contains("document-analysis") || skills.contains("writing")
        let project = matches("create|build|project|milestone|scaffold|implement")
        if workspace { scope = memory || project ? .all : .workspace }
        else if memory { scope = .memory }
        else if text && !matches("save|write|open|read|search|find") { scope = .text }
        else { scope = .all }

        if !adaptive || requested == .direct { effort = requested }
        else if matches("architecture|architectural|redesign|migration|multi-module") { effort = .xhigh }
        else if matches("debug|diagnose|investigate|refactor|complex|race condition") || skills.contains("debugging") { effort = .high }
        else if matches("typo|syntax|rename|format") || scope == .memory || scope == .text { effort = .low }
        else { effort = workspace || project ? .medium : .high }
    }
}

struct FileReads {
    // Keep full pages in local history. Only substitute a delta in the inference copy
    // while its original, complete source is still present.
    private var anchors: [String: Int] = [:]
    private var expected: [String: Data] = [:]
    private var changes: [Int: (base: Int, text: String)] = [:]

    mutating func edited(_ edit: WorkspaceEdit) {
        guard let before = edit.before, expected[edit.path] == before.bytes else {
            anchors[edit.path] = nil
            expected[edit.path] = nil
            return
        }
        expected[edit.path] = edit.after.bytes
    }

    mutating func read(path: String, output: String, index: Int, history: [[String: Any]], full: Bool) {
        let bytes = Data(output.utf8)
        guard !output.contains("[More file content.") else {
            anchors[path] = nil
            expected[path] = nil
            return
        }
        if !full, let base = anchors[path], expected[path] == bytes,
           let old = history[base]["content"] as? String,
           let delta = Self.delta(old, output), delta.utf8.count < bytes.count {
            changes[index] = (base, delta)
        } else {
            anchors[path] = index
        }
        expected[path] = bytes
    }

    func render(_ input: [[String: Any]], dropping: Set<Int>) -> [[String: Any]] {
        var copy = input
        for (index, change) in changes where !dropping.contains(index) && !dropping.contains(change.base) {
            copy[index]["content"] = change.text
        }
        return copy
    }

    static func delta(_ old: String, _ new: String) -> String? {
        if old.utf8.elementsEqual(new.utf8) { return "Unchanged since last full read." }
        let a = old.components(separatedBy: "\n"), b = new.components(separatedBy: "\n")
        var start = 0, tail = 0
        let limit = min(a.count, b.count)
        while start < limit && a[start].utf8.elementsEqual(b[start].utf8) { start += 1 }
        while start + tail < limit && a[a.count-1-tail].utf8.elementsEqual(b[b.count-1-tail].utf8) { tail += 1 }
        let end = b.count - tail
        guard end - start <= 40 else { return nil }
        let lines = (max(0, start-2)..<min(b.count, end+2)).map { "\($0+1) | \(b[$0])" }
        return "Since last full read at line \(start+1): removed \(a.count-tail-start) lines, inserted \(end-start). Current numbered excerpt:\n" + lines.joined(separator: "\n")
    }
}

/// One budget spans all automatic extensions, including parallel tool batches.
struct TurnBudget {
    static let block = 12
    static let rounds = block * 4
    static let calls = 96
    private var attempts = 0
    private var failures = 0
    private var recent: [Int] = []
    private(set) var pause: String?

    mutating func record(key: String, result: String, failed: Bool) {
        attempts += 1
        failures = failed ? failures + 1 : 0
        if failures >= 4 {
            pause = "four consecutive tool failures"
            return
        }
        var hash = Hasher()
        hash.combine(key)
        hash.combine(result)
        recent.append(hash.finalize())
        if recent.count > 18 { recent.removeFirst() }
        for size in 1...6 where recent.count >= size * 3 {
            let last = recent.suffix(size)
            if last.elementsEqual(recent.dropLast(size).suffix(size)),
               last.elementsEqual(recent.dropLast(size * 2).suffix(size)) {
                pause = "the same sequence of tool requests and results repeated three times"
                return
            }
        }
        if attempts >= Self.calls { pause = "the limit of \(Self.calls) tool requests" }
    }
}
