import Foundation
import PDFKit

struct LocalDocument {
    let id = UUID().uuidString
    let name: String
    let text: String
    let clipped: Bool

    static let limit = 500_000

    static func read(_ url: URL) throws -> LocalDocument {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let size = info.fileSize, size <= 25_000_000 else {
            throw SpiceError("Choose a regular file up to 25 MB.")
        }
        let kind = url.pathExtension.lowercased()
        var text = ""
        var clipped = false
        switch kind {
        case "pdf":
            guard let pdf = PDFDocument(url: url), !pdf.isLocked else {
                throw SpiceError("Choose an unlocked PDF.")
            }
            var count = 0
            for index in 0..<pdf.pageCount {
                try Task.checkCancellation()
                guard let page = pdf.page(at: index)?.string, !page.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                text += "\nPage \(index + 1)\n" + page
                count += page.utf8.count
                if count > limit * 4 { clipped = true; break }
            }
        case "docx", "pptx", "xlsx", "epub", "html", "htm":
            (text, clipped) = try convert(url, kind: kind)
        default:
            guard let raw = try? String(contentsOf: url, encoding: .utf8), !raw.contains("\0") else {
                throw SpiceError("Choose UTF-8 text, PDF, DOCX, PPTX, XLSX, EPUB or HTML.")
            }
            text = raw
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw SpiceError("No readable text. Scanned pages need OCR.") }
        return LocalDocument(name: url.lastPathComponent, text: String(text.prefix(limit)), clipped: clipped || text.count > limit)
    }

    private static func convert(_ url: URL, kind: String) throws -> (String, Bool) {
        guard let python = researchPython(), let worker = Bundle.main.url(forResource: "document", withExtension: "py") else {
            throw SpiceError("Install Python 3 or set SPICE_PYTHON to read this format.")
        }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        process.arguments = ["-p", "(version 1)(allow default)(deny network*)(deny file-write*)",
                             python.path, "-I", "-B", worker.path, kind]
        process.standardInput = input
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: deadline)
        defer { deadline.cancel() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SpiceError("Document reader failed or timed out.")
        }
        if let error = result["error"] as? String { throw SpiceError(error) }
        return (result["text"] as? String ?? "", result["clipped"] as? Bool ?? false)
    }

    static func excerpts(_ documents: [LocalDocument], question: String, window: ContextWindow = .balanced) -> [[String: String]] {
        let budget = window.documentCharacters / max(1, documents.count)
        return documents.map { document in
            let excerpt = Research.passageText(document.text, question: question, limit: budget)
            let partial = document.clipped || excerpt != document.text
            return ["name": document.name, "text": excerpt, "kind": partial ? "Selected excerpts" : "Full text"]
        }
    }
}
