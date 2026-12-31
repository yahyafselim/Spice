import Foundation

/// Tool results are indexed in the original turn. Pruning only touches a copy sent to inference.
struct RequestContext {
    typealias Message = [String: Any]
    struct Result {
        let name: String
        let path: String
        let offset: String
        let version: Int
        let ok: Bool
    }

    private var versions: [String: Int] = [:]
    private var results: [Int: Result] = [:]
    private var expired: [Int: String] = [:]
    private var latest: [String: Int] = [:]
    private var activity: [String] = []

    mutating func record(index: Int, name: String, arguments: [String: String], succeeded: Bool, edited: Bool) {
        let path = arguments["path"] ?? ""
        let offset = arguments["offset"] ?? "0"
        let label = path.isEmpty ? name : "\(name) \(path)"
        if edited {
            versions[path, default: 0] += 1
            for (i, prior) in results where expired[i] == nil {
                if prior.name == "audit_ui" && (path.hasSuffix(".css") || prior.path == path) {
                    expired[i] = "Layout changed since audit"
                } else if prior.path == path && ["read_file", "run_python"].contains(prior.name) {
                    expired[i] = "\(prior.name) \(path) · superseded by edit \(versions[path]!)"
                } else if ["list_files", "search_workspace"].contains(prior.name) {
                    expired[i] = "\(prior.name) · workspace changed"
                }
            }
        }
        if name == "read_file" || name == "run_python" || name == "list_files" || name == "search_workspace" {
            let key = [name, path, offset, arguments["query"] ?? ""].joined(separator: "\n")
            if let prior = latest[key], expired[prior] == nil {
                expired[prior] = label + " · replaced by newer result"
            }
            latest[key] = index
        }
        if name == "memory", succeeded, ["replace", "append", "design"].contains(arguments["action"] ?? "") {
            for (i, previous) in results where previous.name == "memory" {
                expired[i] = "Memory lookup · vault changed"
            }
        }
        results[index] = Result(name: name, path: path, offset: offset, version: versions[path, default: 0], ok: succeeded)
        if edited || name == "run_python" {
            activity.append(label + (succeeded ? " succeeded" : " failed"))
        }
    }

    var handoff: String {
        guard !activity.isEmpty else { return "" }
        return "\n[Recorded tool outcomes: " + activity.suffix(12).joined(separator: ", ") + "]"
    }

    // Remove matching call/result pairs together, including individual calls in a parallel batch.
    func compact(_ input: [Message], dropping: Set<Int>) -> [Message] {
        guard !dropping.isEmpty else { return input }
        var removed = dropping
        var copy = input
        for index in input.indices {
            guard let calls = input[index]["tool_calls"] as? [Message] else { continue }
            let kept = calls.enumerated().compactMap { offset, call in
                dropping.contains(index + 1 + offset) ? nil : call
            }
            if kept.isEmpty { removed.insert(index) }
            else { copy[index]["tool_calls"] = kept }
        }
        return copy.indices.compactMap { removed.contains($0) ? nil : copy[$0] }
    }

    struct Plan {
        var removed: [Int: String]
        var immediate: Set<Int>
        var pressure: [Int]
        var retained: [Int: String]
    }

    func plan(history: [Message], workspace: Workspace, exact: Bool) -> Plan {
        var removed = expired
        var immediate = Set(results.keys.filter { expired[$0] != nil && results[$0]?.name == "memory" })
        let latestIndex = history.count - 1
        var pressure: [Int] = []
        var retained: [Int: String] = [:]
        if exact {
            for i in results.keys where results[i]?.name == "run_python" { removed[i] = nil }
        }
        for i in results.keys.sorted() where removed[i] == nil {
            guard let result = results[i] else { continue }
            if result.name == "read_file", result.ok {
                let args = ["path": result.path, "offset": result.offset]
                let current = try? workspace.call("read_file", args).output
                if current != history[i]["content"] as? String {
                    immediate.insert(i)
                    removed[i] = result.path + " · file changed outside this read"
                    continue
                }
            }
            if i < latestIndex && result.ok && ["list_files", "search_workspace", "read_file", "memory"].contains(result.name) {
                pressure.append(i)
            }
            retained[i] = "\(result.name) \(result.path)" + (result.name == "read_file" ? " · revision \(result.version)" : "")
        }
        return Plan(removed: removed, immediate: immediate, pressure: pressure, retained: retained)
    }
}
