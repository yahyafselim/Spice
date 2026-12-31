import Foundation
import SQLite3
import CryptoKit
import NaturalLanguage

extension Prescience {
    static func designNote(for workspace: Workspace) -> String {
        let key = SHA256.hash(data: Data(workspace.root.path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let label = workspace.root.lastPathComponent.prefix(48).map { $0.isLetter || $0.isNumber ? $0 : "-" }
        return "Workspace Design " + String(label) + " " + key
    }

    func privateDirectory(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try fm.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
        let info = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        guard info.isSymbolicLink == false, info.isDirectory == true else { throw SpiceError("Unsafe vault directory.") }
        return url
    }

    private func revisions(_ name: String) throws -> URL {
        let key = SHA256.hash(data: Data(name.utf8)).map { String(format: "%02x", $0) }.joined()
        _ = try privateDirectory(".history")
        return try privateDirectory(".history/" + key)
    }

    // Save observed versions independently of the disposable search database.
    func snapshot(_ name: String, _ body: String) throws {
        let folder = try revisions(name)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        if let last = files.max(), let data = try? revision(folder, last), data == body { return }
        let stamp = String(Int64(Date().timeIntervalSince1970 * 1_000_000))
        try Data(body.utf8).write(to: folder.appendingPathComponent(stamp), options: .withoutOverwriting)
    }

    private func revision(_ folder: URL, _ file: String) throws -> String {
        let url = folder.appendingPathComponent(file)
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard Int64(file) != nil, info.isRegularFile == true, info.isSymbolicLink == false else {
            throw SpiceError("Invalid revision.")
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    func history(_ name: String, asOf: String?, offset: Int) throws -> String {
        guard let file = notes[name], !["SOUL", "Safeguards", "Skills"].contains(name),
              !name.hasPrefix("Skills/"), offset >= 0 else { throw SpiceError("Choose an existing memory note.") }
        try snapshot(name, String(contentsOf: file, encoding: .utf8))
        let folder = try revisions(name)
        let dates = try FileManager.default.contentsOfDirectory(atPath: folder.path).compactMap(Int64.init).sorted(by: >)
        let format = ISO8601DateFormatter()
        var cutoff = Int64.max
        if let asOf {
            if let stamp = Int64(asOf), asOf.count == 16 { cutoff = stamp }
            else if let date = format.date(from: asOf.count == 10 ? asOf + "T23:59:59Z" : asOf) {
                cutoff = Int64(date.timeIntervalSince1970) * 1_000_000 + (asOf.count == 10 ? 999999 : 0)
            } else { throw SpiceError("Use YYYY-MM-DD, ISO 8601 or a revision ID.") }
        }
        let stamps = dates.filter { $0 <= cutoff }
        let count = asOf == nil ? 5 : 1
        var lines: [String] = []
        for stamp in stamps.prefix(count) {
            let body = try revision(folder, String(stamp))
            let date = format.string(from: Date(timeIntervalSince1970: Double(stamp) / 1e6))
            let size = asOf == nil ? 480 : 3600
            let page = body.dropFirst(offset).prefix(size)
            let more = offset + page.count < body.count ? " [more at offset \(offset + page.count)]" : ""
            lines.append("\(date) · \(stamp)\(more)\n\(page)")
        }
        return lines.isEmpty ? "No version observed by that date." : lines.joined(separator: "\n")
    }

    func rateLesson(_ name: String, helpful: Bool) throws {
        guard name.hasPrefix("Lessons/"), notes[name] != nil else { throw SpiceError("Unknown lesson.") }
        let folder = try privateDirectory(".feedback")
        let entry = ["name": name, "vote": helpful ? "yes" : "no"]
        try JSONEncoder().encode(entry).write(to: folder.appendingPathComponent(UUID().uuidString), options: .withoutOverwriting)
    }

    func ratings() -> [String: [Int]] {
        guard let folder = try? privateDirectory(".feedback"),
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [:] }
        var totals: [String: [Int]] = [:]
        for file in files where UUID(uuidString: file.lastPathComponent) != nil {
            guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  info.isRegularFile == true, info.isSymbolicLink == false, (info.fileSize ?? 9999) < 2048,
                  let data = try? Data(contentsOf: file), let entry = try? JSONDecoder().decode([String:String].self, from: data),
                  let name = entry["name"] else { continue }
            totals[name, default: [0,0]][entry["vote"] == "yes" ? 0 : 1] += 1
        }
        return totals
    }
}

final class MemoryIndex {
    private var db: OpaquePointer?
    deinit { sqlite3_close(db) }

    init(_ vault: Prescience) throws {
        let path = try vault.privateDirectory(".search").appendingPathComponent("vault.sqlite").path
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK
        else { throw SpiceError("Cannot open memory index.") }
        sqlite3_busy_timeout(db, 400)
        try run("PRAGMA temp_store=MEMORY")
        try run("CREATE TABLE IF NOT EXISTS files(name TEXT PRIMARY KEY, stamp TEXT)")
        try run("CREATE VIRTUAL TABLE IF NOT EXISTS passages USING fts5(name,body)")
        try run("CREATE TABLE IF NOT EXISTS edges(name TEXT, subject TEXT COLLATE NOCASE, verb TEXT, object TEXT COLLATE NOCASE, evidence TEXT)")
        try run("CREATE INDEX IF NOT EXISTS sources ON edges(name)")
        try run("CREATE INDEX IF NOT EXISTS subjects ON edges(subject)")
        try run("CREATE INDEX IF NOT EXISTS objects ON edges(object)")
    }

    @discardableResult private func run(_ sql: String, _ args: [String] = []) throws -> [[String]] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let error = SpiceError("Memory index unavailable.")
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw error }
        for (i, value) in args.enumerated() {
            guard sqlite3_bind_text(statement, Int32(i+1), value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK else { throw error }
        }
        var rows: [[String]] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_DONE: return rows
            case SQLITE_ROW: rows.append((0..<sqlite3_column_count(statement)).map { String(cString: sqlite3_column_text(statement, $0)) })
            default: throw error
            }
        }
    }

    private static let relation = try! NSRegularExpression(pattern: #"(?i)^(.{1,80}?)\s+(depends on|uses|works on|created by|caused by|resolved by|prevented by|prefers|dislikes|supports|requires|built with|requested by|relies on|fixed by)\s+(.{1,100}?)\.?$"#)

    func search(_ vault: Prescience, files: [String:URL], terms: Set<String>, query: String, excluding: Set<String>) throws -> [String:String] {
        try run("BEGIN IMMEDIATE")
        var existing = Dictionary(uniqueKeysWithValues: try run("SELECT name,stamp FROM files").map { ($0[0], $0[1]) })
        func remove(_ name: String) throws {
            for table in ["files","passages","edges"] { try run("DELETE FROM \(table) WHERE name=?", [name]) }
        }
        for (name,url) in files {
            let info = try url.resourceValues(forKeys: [.contentModificationDateKey,.fileSizeKey,.fileResourceIdentifierKey])
            let stamp = "\(info.contentModificationDate?.timeIntervalSince1970 ?? 0):\(info.fileSize ?? 0):\(String(describing: info.fileResourceIdentifier))"
            let old = existing.removeValue(forKey: name)
            if old == stamp { continue }
            if old != nil { try remove(name) }
            let body = try String(contentsOf: url, encoding: .utf8)
            try vault.snapshot(name, body)
            try run("INSERT INTO files VALUES(?,?)", [name,stamp])
            try run("INSERT INTO passages VALUES(?,?)", [name,body])
            for raw in body.components(separatedBy: .newlines) {
                let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: "- *\t"))
                guard line.count <= 220, let match = Self.relation.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { continue }
                let parts = (1...3).map { (line as NSString).substring(with: match.range(at: $0)) }
                let verb = parts[1].lowercased()
                let canonical = ["requires":"depends on","relies on":"depends on","built with":"uses","fixed by":"resolved by"][verb] ?? verb
                try run("INSERT INTO edges VALUES(?,?,?,?,?)", [name,parts[0],canonical,parts[2],line])
            }
        }
        for name in existing.keys { try remove(name) }
        try run("COMMIT")
        let expression = terms.sorted().map { "\"" + $0 + "\"" }.joined(separator: " OR ")
        var documents: [String:String] = [:]
        for row in try run("SELECT name,body FROM passages WHERE passages MATCH ?", [expression]) {
            if !excluding.contains(row[0]) { documents[row[0]] = row[1] }
        }
        // Follow one additional edge in either direction. Keep both sources and never assert transitivity.
        var seen = Set<String>()
        let normalized = " " + query.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
        for name in documents.keys.sorted().prefix(32) where !name.hasPrefix("Lessons") {
            for row in try run("SELECT subject,verb,object,evidence FROM edges WHERE name=? LIMIT 48", [name]) {
                for i in [0,2] where normalized.contains(" " + row[i].lowercased() + " ") {
                    let pivot = row[2-i]
                    guard seen.count < 12, seen.insert(pivot.lowercased()).inserted else { continue }
                    for edge in try run("SELECT name,evidence FROM edges WHERE (subject=? OR object=?) AND evidence<>? LIMIT 6", [pivot,pivot,row[3]]) where !excluding.contains(edge[0]) && !edge[0].hasPrefix("Lessons") {
                        let path = "[Related via \(name): \(row.prefix(3).joined(separator: " "))] \(edge[1])"
                        documents[edge[0], default:""] += "\n" + path
                    }
                }
            }
        }
        return documents
    }

    // This API returns nil when the OS has no installed English vectors.
    private static let embedding = NLEmbedding.wordEmbedding(for: .english)
    static func similar(_ keys: Set<String>) -> Set<String> {
        guard let embedding else { return [] }
        var result = Set<String>()
        for key in keys.sorted().filter({ $0.count >= 4 }).prefix(6) where embedding.contains(key) {
            for (word, distance) in embedding.neighbors(for: key, maximumCount: 4) where distance < 0.42 && word.allSatisfy({ $0.isLetter }) {
                result.insert(word)
            }
        }
        return result
    }
}
