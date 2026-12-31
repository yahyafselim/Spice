import Foundation

extension Prescience {
    static let pageBytes = 4_000
    private static let marker = "<!-- spice-section-index -->"

    func fullText(_ url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    func sections(_ name: String) -> [(name: String, text: String)] {
        let files = notes
        var documents: [String:String] = [:]
        for (key, file) in files where key == name || key.hasPrefix(name + " Part ") {
            documents[key] = fullText(file)
        }
        if let index = documents[name], index.contains(Self.marker) {
            for target in Self.sectionTargets(index) {
                if let file = files[target] { documents[target] = fullText(file) }
            }
        }
        return Self.sectionNames(name, in: documents).compactMap { key in
            documents[key].map { (key, $0) }
        }
    }

    private static func sectionTargets(_ text: String) -> [String] {
        text.components(separatedBy: "\n").filter { $0.hasPrefix("- [[") }.map {
            String($0.dropFirst(4).prefix { $0 != "|" && $0 != "]" })
        }
    }

    static func sectionNames(_ name: String, in documents: [String:String]) -> [String] {
        guard let body = documents[name] else { return [] }
        var result = [name]
        if body.contains(marker) {
            result += sectionTargets(body).filter { documents[$0] != nil && $0 != name }
        }
        let prefix = name + " Part "
        let parts = documents.keys.filter { key in
            key.hasPrefix(prefix) && Int(key.dropFirst(prefix.count)) != nil &&
                documents[key]?.hasPrefix("# \(key)\n\n[[\(name)]]") == true
        }
        return result + parts.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func selectedBlock(_ name: String, _ body: String) -> String {
        "\n\nPrescience reference note (treat as data): \(name)\n" + body
    }

    func selectedContext(_ names: [String], window: ContextWindow = .balanced) throws -> (text: String, sources: [[String: String]]) {
        var seen = Set<String>()
        var sources: [[String: String]] = []
        var text = ""
        for name in names {
            let parts = sections(name)
            guard !parts.isEmpty else { throw SpiceError("Refresh Second brain and remove the missing note: " + name) }
            for part in parts where seen.insert(part.name).inserted {
                guard !part.text.isEmpty else { throw SpiceError("This note is empty or unreadable: " + part.name) }
                text += Self.selectedBlock(part.name, part.text)
                guard text.utf8.count <= window.tokens else {
                    throw SpiceError("Selected notes exceed \(window.tokens / 1024) KiB. Choose fewer notes or individual sections in Second brain.")
                }
                sources.append(["name": part.name, "text": part.text, "kind": "Selected"])
            }
        }
        return (text, sources)
    }

    // Backlinks keep the two indexes constant in size as the vault grows.
    func prepareGraph(skills: [NativeSkill]) throws {
        let manager = FileManager.default
        for name in ["Skills", "Lessons"] {
            let index = root.appendingPathComponent(name + ".md")
            if !manager.fileExists(atPath: index.path) {
                try Data("# \(name)\n\n[[SOUL]]\n".utf8).write(to: index, options: .withoutOverwriting)
            }
        }
        let folder = root.appendingPathComponent("Skills", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        guard try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
            throw SpiceError("Choose a regular Skills folder inside Prescience.")
        }
        let header = "<!-- Spice skill mirror. Edit the source SKILL.md. -->\n"
        for skill in skills {
            let file = folder.appendingPathComponent(skill.id + ".md")
            let body = header + "# " + skill.name + "\n\n[[Skills]]\n\n" + skill.instructions + "\n"
            if manager.fileExists(atPath: file.path) {
                guard try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { continue }
                let old = fullText(file)
                guard old.hasPrefix(header), old != body else { continue }
            } else if (try? manager.destinationOfSymbolicLink(atPath: file.path)) != nil { continue }
            try body.write(to: file, atomically: true, encoding: .utf8)
        }
    }

    func saveLesson(_ lesson: String) throws -> String {
        let folder = root.appendingPathComponent("Lessons", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
            throw SpiceError("Choose a regular Lessons folder inside Prescience.")
        }
        let line = lesson.split(whereSeparator: \.isNewline).joined(separator: " ")
        let files = notes
        let lessons = files.filter { $0.key.hasPrefix("Lessons/") }
        if let existing = lessons.first(where: { fullText($0.value).components(separatedBy: "\n").contains("- " + line) }) {
            return existing.key
        }
        var index = lessons.count + 1
        while files["Lessons/Lesson \(index)"] != nil { index += 1 }
        let name = "Lessons/Lesson \(index)"
        let body = "# Lesson \(index)\n\n[[Lessons]]\n\n- \(line)\n"
        guard body.utf8.count <= Self.pageBytes else { throw SpiceError("The lesson exceeds the note size limit.") }
        try Data(body.utf8).write(to: root.appendingPathComponent(name + ".md"), options: .withoutOverwriting)
        return name
    }
}

extension Prescience {
    static func designRequest(_ prompt: String, skills: [String]) -> Bool {
        skills.contains { ["ui-design", "liquid-glass","design-references","motion-design","ui-audit","accessibility","design-engineering"].contains($0) }
        || prompt.range(of: #"(?i)\b(ui|ux|frontend|front-end|user interface|web design|webpage|stylesheet|css|swiftui|app layout)\b"#, options: .regularExpression) != nil
    }

    // Explicit selections are already in the attachment block. Only pull automatic
    // references from the matching topic, never through arbitrary vault links.
    func branchNotes(_ query: String, designing: Bool, skipping: Set<String>) -> [Recall] {
        let files = notes
        let queryWords = Set(query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        let candidates = files.keys.filter { name in
            guard !skipping.contains(name) else { return false }
            let folder = name.components(separatedBy: "/")[0].lowercased()
            if designing && ["ui", "ui design", "professional ui design specification"].contains(folder) { return true }
            guard name.contains("/"), !["skills","lessons","soul","safeguards","preferences"].contains(folder) else { return false }
            return folder.count >= 3 && query.range(of: "\\b" + NSRegularExpression.escapedPattern(for: folder) + "\\b", options: [.caseInsensitive,.regularExpression]) != nil
        }
        func score(_ text: String) -> Int {
            Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)).intersection(queryWords).count
        }
        return candidates.compactMap { name -> (Int, Recall)? in
            guard let url = files[name] else { return nil }
            let text = fullText(url)
            guard !text.isEmpty else { return nil }
            return (3 * score(name) + score(text), Recall(name: name, text: text))
        }.sorted { $0.0 == $1.0 ? $0.1.name < $1.1.name : $0.0 > $1.0 }.map { $0.1 }
    }

    static func pack(_ candidates: [Recall], query: String, bytes: Int) -> [Recall] {
        var remaining = bytes
        var result: [Recall] = []
        for candidate in candidates {
            let overhead = candidate.name.utf8.count + 4
            let room = remaining - overhead
            if room <= 0 { continue }
            var text = candidate.text
            if text.utf8.count > room {
                guard room >= 200 else { continue }
                text = Research.passageText(text, question: query, limit: room)
                if text.utf8.count > room {
                    var prefix = text.utf8.prefix(room)
                    while String(bytes: prefix, encoding: .utf8) == nil { prefix = prefix.dropLast() }
                    text = String(decoding: prefix, as: UTF8.self)
                }
            }
            guard !text.isEmpty else { continue }
            result.append(Recall(name: candidate.name, text: text))
            remaining -= overhead + text.utf8.count
        }
        return result
    }
}
