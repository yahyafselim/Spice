import Foundation

struct NativeSkill {
    let id: String
    let name: String
    let triggers: [String]
    let instructions: String

    private static let maximumBytes = 2_400
    var noteName: String { "Skills/" + id }

    static var library: URL? {
        let local = spiceRoot.appendingPathComponent("Skills", isDirectory: true)
        if FileManager.default.fileExists(atPath: local.path) { return local }
        return Bundle.main.resourceURL?.appendingPathComponent("Skills", isDirectory: true)
    }

    static func all(in root: URL) -> [NativeSkill] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []
        return folders.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap(read)
    }

    static func select(for prompt: String, research: Bool = false) -> [NativeSkill] {
        guard let root = library else { return [] }
        return select(for: prompt, research: research, root: root)
    }

    static func select(for prompt: String, research: Bool = false, root: URL) -> [NativeSkill] {
        if research {
            return read(root.appendingPathComponent("research", isDirectory: true)).map { [$0] } ?? []
        }
        let text = normalized(prompt)
        guard !text.isEmpty else { return [] }
        let matches = all(in: root).compactMap { skill -> (NativeSkill, Int)? in
                let phrases = skill.triggers.filter { text.contains(" " + $0 + " ") }
                guard !phrases.isEmpty else { return nil }
                // Specific implementation requests should survive generic matches
                // like "implement" and "build a website" when space is tight.
                let priority: Int
                switch skill.id {
                case "liquid-glass", "accessibility", "design-engineering", "motion-design", "ui-audit":
                    priority = 2
                case "ui-design", "design-references":
                    priority = 1
                default:
                    priority = 0
                }
                let specificity = phrases.map { $0.split(separator: " ").count }.max() ?? 0
                let weight = priority * 10 + min(9, specificity + phrases.count)
                return (skill, weight)
            }
        return matches.sorted {
            $0.1 == $1.1 ? $0.0.id < $1.0.id : $0.1 > $1.1
        }.map { $0.0 }
    }

    private static let introduction = "\n\nApply these local workflow guides where relevant. Follow the user's request and the app's existing safeguards. Tool access remains governed by the app.\n"
    private var section: String { "\n## \(name)\n\(instructions)" }

    // Never truncate a recipe. A shorter, lower-ranked guide can still fit.
    static func pack(_ ranked: [NativeSkill], bytes: Int) -> [NativeSkill] {
        guard bytes > introduction.utf8.count else { return [] }
        var remaining = bytes - introduction.utf8.count + 1 // No separator before the first section.
        return ranked.filter { skill in
            let cost = skill.section.utf8.count + 1
            guard cost <= remaining else { return false }
            remaining -= cost
            return true
        }
    }

    static func instructions(for skills: [NativeSkill]) -> String {
        guard !skills.isEmpty else { return "" }
        return introduction + skills.map(\.section).joined(separator: "\n")
    }

    private static func read(_ directory: URL) -> NativeSkill? {
        let file = directory.appendingPathComponent("SKILL.md")
        guard let folder = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              folder.isDirectory == true, folder.isSymbolicLink == false,
              let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink == false,
              let size = values.fileSize, size > 0, size <= maximumBytes,
              let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maximumBytes + 1), data.count <= maximumBytes,
              let text = String(data: data, encoding: .utf8) else { return nil }

        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return nil }
        let header = lines[1..<end]
        guard let nameLine = header.first(where: { $0.hasPrefix("name:") }),
              let triggerLine = header.first(where: { $0.hasPrefix("triggers:") }) else { return nil }
        let name = nameLine.dropFirst("name:".count).trimmingCharacters(in: .whitespaces)
        let triggers = triggerLine.dropFirst("triggers:".count).split(separator: ",")
            .map { normalized(String($0)).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let body = lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 60, !triggers.isEmpty, !body.isEmpty else { return nil }
        return NativeSkill(id: directory.lastPathComponent, name: name, triggers: triggers, instructions: body)
    }

    private static func normalized(_ text: String) -> String {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }
        return words.isEmpty ? "" : " " + words.joined(separator: " ") + " "
    }
}
