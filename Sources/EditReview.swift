import Foundation

struct FileVersion: Equatable, Sendable {
    let bytes: Data
    let identity: UInt64
    let device: UInt64
    let modified: Date
    let permissions: Int
}

struct WorkspaceEdit: Sendable {
    let path: String
    let before: FileVersion?
    let after: FileVersion
}

struct EditReview: Sendable {
    let workspace: Workspace
    private(set) var paths: [String] = []
    private var edits: [String: WorkspaceEdit] = [:]
    private var interruptedPaths: Set<String> = []
    private var restored: Set<String> = []
    private var errors: [String: String] = [:]
    private(set) var checks: [[String: String]] = []

    init(workspace: Workspace) { self.workspace = workspace }

    var isEmpty: Bool { paths.isEmpty && checks.isEmpty }
    var canUndo: Bool { paths.contains { !restored.contains($0) && !interruptedPaths.contains($0) } }

    mutating func add(_ edit: WorkspaceEdit) {
        if let previous = edits[edit.path] {
            if previous.after != edit.before { interruptedPaths.insert(edit.path) }
            edits[edit.path] = WorkspaceEdit(path: edit.path, before: previous.before, after: edit.after)
        } else {
            paths.append(edit.path)
            edits[edit.path] = edit
        }
    }

    mutating func addCheck(path: String, output: String, status: String) {
        checks.append(["path": path, "output": output, "status": status])
    }

    func status(_ path: String) -> String {
        guard let edit = edits[path] else { return "" }
        if restored.contains(path) { return "Undone" }
        if interruptedPaths.contains(path) || !workspace.matches(edit) { return "Changed outside this turn" }
        return errors[path] ?? (edit.before == nil ? "Created" : "Edited")
    }

    mutating func undo() -> [String] {
        var undone: [String] = []
        for path in paths.reversed() {
            guard let edit = edits[path], !restored.contains(path), !interruptedPaths.contains(path) else { continue }
            do {
                guard try workspace.undo(edit) else { continue }
                restored.insert(path)
                errors.removeValue(forKey: path)
                undone.append(path)
            } catch {
                errors[path] = "Undo failed: \(error.localizedDescription)"
            }
        }
        return undone
    }

    func differences(_ path: String) -> [String] {
        guard let edit = edits[path] else { return [] }
        let old = String(data: edit.before?.bytes ?? Data(), encoding: .utf8)
        let new = String(decoding: edit.after.bytes, as: UTF8.self)
        guard let old else { return ["Previous contents were binary. Undo restores the original bytes."] }
        if old == new { return ["No text changes."] }
        let before = old.isEmpty ? [] : old.components(separatedBy: "\n")
        let after = new.isEmpty ? [] : new.components(separatedBy: "\n")
        if before.count + after.count > 2_000 || old.utf8.count + new.utf8.count > 96_000 {
            return ["Large change. Showing the first 80 lines of each version."]
                + before.prefix(80).map { "- " + String($0.prefix(500)) }
                + after.prefix(80).map { "+ " + String($0.prefix(500)) }
        }
        let diff = after.difference(from: before)
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var lines: [String] = []
        var oldLine = 0
        var newLine = 0
        var context = 0
        while oldLine < before.count || newLine < after.count {
            if removed.contains(oldLine) || inserted.contains(newLine) {
                if context > 0 { lines.append("@@ Before line \(oldLine + 1), after line \(newLine + 1) @@") }
                context = 0
                while removed.contains(oldLine) {
                    lines.append("- " + before[oldLine])
                    oldLine += 1
                }
                while inserted.contains(newLine) {
                    lines.append("+ " + after[newLine])
                    newLine += 1
                }
            } else {
                context += 1
                oldLine += 1
                newLine += 1
            }
        }
        return lines
    }
}
