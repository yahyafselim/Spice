import Foundation

struct SpiceError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Workspace: Sendable {
    let root: URL
    private let limit = 32_768
    var pageCharacters = 4000

    init(_ url: URL) {
        if let resolved = realpath(url.path, nil) {
            defer { free(resolved) }
            root = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
        } else {
            root = url.standardizedFileURL
        }
    }

    private func file(_ path: String) throws -> URL {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw SpiceError("Use a relative workspace path.")
        }
        var url = root
        for part in parts {
            url.appendPathComponent(String(part))
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil {
                throw SpiceError("Symbolic links are outside Spice’s file tools.")
            }
        }
        return url
    }

    func hasRootFile(_ path: String) -> Bool {
        guard !path.contains("/"), let url = try? file(path),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey]) else { return false }
        return values.isRegularFile == true
    }

    private func read(_ url: URL) throws -> String {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, (values.fileSize ?? Int.max) <= limit else {
            throw SpiceError("Choose a regular text file under 32 KiB.")
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func search(_ query: String, in folder: URL) throws -> String {
        guard !query.isEmpty, query.count <= 200 else {
            throw SpiceError("Enter up to 200 characters to search for.")
        }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        guard let entries = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { throw SpiceError("Choose an existing workspace directory.") }
        var matches: [String] = []
        for case let entry as URL in entries.prefix(2_000) {
            try Task.checkCancellation()
            let values = try? entry.resourceValues(forKeys: keys)
            if values?.isSymbolicLink == true || ["node_modules", "build", "dist"].contains(entry.lastPathComponent) {
                entries.skipDescendants()
                continue
            }
            guard values?.isRegularFile == true else { continue }
            let path = String(entry.path.dropFirst(root.path.count + 1))
            if entry.lastPathComponent.localizedStandardContains(query) { matches.append(path) }
            if let contents = try? read(entry) {
                for (index, line) in contents.components(separatedBy: .newlines).enumerated() {
                    if line.localizedStandardContains(query) {
                        matches.append("\(path):\(index + 1): \(line.prefix(220))")
                        if matches.count >= 12 { break }
                    }
                }
            }
            if matches.count >= 12 { break }
        }
        return matches.isEmpty ? "No matches in the searched workspace files." : matches.prefix(12).joined(separator: "\n")
    }

    func call(_ name: String, _ args: [String: String]) throws -> (output: String, ok: Bool) {
        var edit: WorkspaceEdit?
        return try call(name, args, edit: &edit, track: false)
    }

    func trackedCall(_ name: String, _ args: [String: String]) throws -> (output: String, ok: Bool, edit: WorkspaceEdit?) {
        var edit: WorkspaceEdit?
        let result = try call(name, args, edit: &edit, track: true)
        return (result.output, result.ok, edit)
    }

    private func version(_ url: URL, expectedSize: Int? = nil) throws -> FileVersion? {
        let info: [FileAttributeKey: Any]
        do {
            info = try FileManager.default.attributesOfItem(atPath: url.path)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain &&
            [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {
            return nil
        }
        guard info[.type] as? FileAttributeType == .typeRegular,
              let identity = (info[.systemFileNumber] as? NSNumber)?.uint64Value,
              let device = (info[.systemNumber] as? NSNumber)?.uint64Value,
              let modified = info[.modificationDate] as? Date,
              let permissions = (info[.posixPermissions] as? NSNumber)?.intValue else {
            throw SpiceError("Choose a regular workspace file.")
        }
        if let expectedSize, (info[.size] as? NSNumber)?.intValue != expectedSize {
            throw SpiceError("The file size changed.")
        }
        return FileVersion(bytes: try Data(contentsOf: url), identity: identity, device: device,
                           modified: modified, permissions: permissions)
    }

    func matches(_ edit: WorkspaceEdit) -> Bool {
        (try? version(file(edit.path), expectedSize: edit.after.bytes.count)) == edit.after
    }

    func undo(_ edit: WorkspaceEdit) throws -> Bool {
        let target = try file(edit.path)
        guard matches(edit) else { return false }
        if let before = edit.before {
            return try replaceFile(at: target, with: before.bytes, permissions: before.permissions) {
                matches(edit)
            } != nil
        }
        try FileManager.default.removeItem(at: target)
        return true
    }

    private func replaceFile(at target: URL, with bytes: Data, permissions: Int?,
                             ifCurrent matches: () throws -> Bool) throws -> FileVersion? {
        let manager = FileManager.default
        let staging = target.deletingLastPathComponent().appendingPathComponent(".spice-save-" + UUID().uuidString)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: staging) }
        let staged = staging.appendingPathComponent("contents")
        try bytes.write(to: staged, options: .withoutOverwriting)
        if let permissions { try manager.setAttributes([.posixPermissions: permissions], ofItemAtPath: staged.path) }
        guard let written = try version(staged) else { throw SpiceError("Spice could not stage the file.") }
        guard try matches() else { return nil }
        guard rename(staged.path, target.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return written
    }

    private func save(_ contents: String, at url: URL, path: String, before: FileVersion?,
                      edit: inout WorkspaceEdit?, track: Bool) throws {
        guard track else {
            try contents.write(to: url, atomically: true, encoding: .utf8)
            return
        }
        guard let after = try replaceFile(at: url, with: Data(contents.utf8), permissions: before?.permissions, ifCurrent: {
            try version(file(path)) == before
        }) else {
            throw SpiceError("The file changed before Spice could save it. Read it again before editing.")
        }
        edit = WorkspaceEdit(path: path, before: before, after: after)
    }

    private func call(_ name: String, _ args: [String: String], edit: inout WorkspaceEdit?,
                      track: Bool) throws -> (output: String, ok: Bool) {
        if name == "search_workspace" {
            let path = args["path"] ?? ""
            return (try search(args["query"] ?? "", in: path.isEmpty || path == "." ? root : file(path)), true)
        }
        if name == "list_files" {
            let path = args["path"] ?? ""
            let folder = path.isEmpty || path == "." ? root : try file(path)
            let entries = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            return (entries.filter { !$0.hasPrefix(".") }.sorted().prefix(200).joined(separator: "\n"), true)
        }
        let path = args["path"] ?? ""
        let url = try file(path)
        let vault = Workspace(Prescience.current.root).root.path.lowercased()
        if ["write_file", "edit_file"].contains(name),
           url.path.lowercased().hasPrefix(vault + "/") {
            throw SpiceError("Use the memory tool for Prescience notes.")
        }
        switch name {
        case "read_file":
            let contents = try read(url)
            guard let offset = Int(args["offset"] ?? "0"), (0...contents.count).contains(offset) else {
                throw SpiceError("Use a valid character offset.")
            }
            let page = contents.dropFirst(offset).prefix(pageCharacters)
            let next = offset + page.count
            let continuation = next < contents.count ? "\n[More file content. Read with offset \(next).]" : ""
            return (String(page) + continuation, true)
        case "write_file":
            guard let contents = args["contents"], contents.utf8.count <= limit else {
                throw SpiceError("Provide up to 32 KiB of UTF-8 text.")
            }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try save(contents, at: url, path: path, before: track ? version(url) : nil, edit: &edit, track: track)
            return ("Saved \(path).", true)
        case "edit_file":
            let before = track ? try version(url) : nil
            let text = try read(url)
            guard let old = args["old"], !old.isEmpty, let new = args["new"],
                  let match = text.range(of: old),
                  text[match.upperBound...].range(of: old) == nil else {
                throw SpiceError("The old text must appear exactly once. Read the file and retry.")
            }
            var edited = text
            edited.replaceSubrange(match, with: new)
            guard edited.utf8.count <= limit else { throw SpiceError("Edited file exceeds 32 KiB.") }
            try save(edited, at: url, path: path, before: before, edit: &edit, track: track)
            return ("Edited \(path).", true)
        case "run_python":
            guard url.pathExtension == "py" else { throw SpiceError("Choose a Python source file.") }
            _ = try read(url)
            return try runPython(url)
        default:
            throw SpiceError("Unknown tool.")
        }
    }

    private func runPython(_ script: URL) throws -> (output: String, ok: Bool) {
        guard let interpreter = workspacePython()?.resolvingSymlinksInPath() else {
            throw SpiceError("Install Python 3 or set SPICE_PYTHON to its executable.")
        }
        func literal(_ string: String) -> String { String(reflecting: string) }
        let policy = """
        (version 1)
        (allow default)
        (deny network*)
        (deny file-write*)
        (deny file-read-data
            (require-all (require-not (subpath \(literal(root.path))))
                (require-any (subpath "/Users") (subpath "/Volumes")
                    (subpath "/private/tmp") (subpath "/private/var/folders"))))
        (deny process-fork)
        """
        let output = Pipe()
        let runner = """
        import os, resource, signal, sys
        resource.setrlimit(resource.RLIMIT_FSIZE, (32768, 32768))
        resource.setrlimit(resource.RLIMIT_CPU, (8, 8))
        signal.alarm(12)
        sys.argv = [sys.argv[1]]
        sys.path.insert(0, os.path.dirname(sys.argv[0]))
        with open(sys.argv[0], "rb") as script:
            code = compile(script.read(), sys.argv[0], "exec")
        exec(code, {"__name__": "__main__", "__file__": sys.argv[0], "__package__": None})
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        process.arguments = ["-p", policy, interpreter.path, "-I", "-B", "-u", "-c", runner, script.path]
        process.currentDirectoryURL = root
        process.environment = ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let pid = process.processIdentifier
        let timeout = DispatchWorkItem { kill(pid, SIGKILL) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 14, execute: timeout)
        let reader = output.fileHandleForReading
        defer { try? reader.close() }
        var data = Data()
        while let chunk = try reader.read(upToCount: 4096), !chunk.isEmpty {
            data.append(chunk.prefix(limit - data.count))
            if data.count == limit {
                kill(pid, SIGKILL)
                break
            }
        }
        process.waitUntilExit()
        timeout.cancel()
        let state = process.terminationReason == .exit ? "Exit \(process.terminationStatus)" : "Signal \(process.terminationStatus)"
        return (state + "\n" + String(decoding: data, as: UTF8.self),
                process.terminationReason == .exit && process.terminationStatus == 0)
    }
}

extension Workspace {
    func auditText(_ path: String) throws -> String { try read(file(path)) }
}
