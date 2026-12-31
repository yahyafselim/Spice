import AppKit

@main enum OfflineChecks {
    @MainActor static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let vault = Prescience(root: root)
        func write(_ name: String, _ text: String) throws {
            try text.write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        for name in ["Preferences","Selected","A","B","C","D"] {
            try write(name + ".md", "- quasar \(name)\n- quasar duplicate")
        }
        let matches = vault.recalledNotes("quasar", limit: 4, skipping: ["Preferences","Selected"])
        precondition(matches.count == 4 && Set(matches.map(\.text)).count == 4)
        precondition(matches.allSatisfy { !["Selected","Preferences"].contains($0.name) })
        try write("Tools.md", "- Atlas uses Whisper.")
        try write("Runtime.md", "- Whisper depends on Python.")
        let graph = vault.recall("What does Atlas use?")
        precondition(graph.contains("Related via Tools") && graph.contains("Python"),graph)
        _ = try vault.memory(["action":"replace","path":"Tools","old":"Whisper","text":"Kokoro"])
        let history = try vault.memory(["action":"history","path":"Tools"])
        precondition(history.contains("Whisper") && history.contains("Kokoro"))
        let stamp = history.components(separatedBy: " · ").last!.prefix(16)
        let old = try vault.memory(["action":"history","path":"Tools","asOf":String(stamp)])
        precondition(old.contains("Whisper") && !old.contains("Kokoro"))
        precondition(!vault.recall("Atlas").contains("Python"))
        try fm.removeItem(at: root.appendingPathComponent(".search"))
        precondition(vault.recall("Atlas").contains("Kokoro"))
        let rebuilt = try vault.memory(["action":"history","path":"Tools"])
        precondition(rebuilt == history)
        try write("Tools.md","- Atlas uses Meteor.")
        precondition(vault.recall("Atlas").contains("Meteor"))
        try fm.removeItem(at: root.appendingPathComponent("Tools.md"))
        precondition(!vault.recall("Atlas").contains("Meteor"))
        let lesson = try vault.saveLesson("In workspace Sample, nebula launch failed. Passed after changing config.")
        try vault.rateLesson(lesson, helpful: true)
        precondition(vault.ratings()[lesson] == [1,0])
        precondition(vault.recalledNotes("nebula", workspaceName:"Other").isEmpty)
        precondition(vault.recalledNotes("nebula", workspaceName:"Sample").first?.name == lesson)
        let design = Prescience.designNote(for: Workspace(root))
        _ = try vault.memory(["action":"design","text":"Use cobalt navigation"], designNote: design)
        precondition(vault.recalledNotes("dashboard", designNote: design).contains { $0.text.contains("cobalt") })
        precondition(vault.recalledNotes("cobalt", designNote: "Workspace Design Other").isEmpty)
        try write("Same.md", "- Plume uses Aurora.\n- Aurora depends on Nebula.")
        precondition(vault.recall("Plume").contains("Nebula"))
        let library = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Skills")
        let skills = NativeSkill.all(in: library)
        precondition(Set(skills.map(\.id)).isSuperset(of: ["ui-design","ui-audit","design-engineering","design-references","accessibility","motion-design"]))
        print("Offline memory and skills passed")
        if CommandLine.arguments.contains("--memory-only") { return }
        _ = NSApplication.shared
        let workspace = Workspace(root)
        try write("index.html", """
        <link rel="stylesheet" href="style.css"><button>Save</button>
        <script>document.body.innerHTML='broken'</script>
        """)
        try write("style.css","button{width:600px;color:#eee;background:white}")
        let report = try await LayoutAudit.inspect("index.html", in: workspace)
        print(report)
        precondition(report.contains("390px · Horizontal overflow") && report.contains("low contrast") && !report.contains("1280px · Horizontal overflow"))
        try write("style.css","button{max-width:100%;height:44px;color:black;background:white}")
        let fixed = try await LayoutAudit.inspect("index.html", in: workspace)
        precondition(fixed.hasPrefix("No flagged"),fixed)
        print("Offline layout checks passed")
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--inspect" {
            let entry = URL(fileURLWithPath: CommandLine.arguments[2])
            let result = try await LayoutAudit.inspect(entry.lastPathComponent, in: Workspace(entry.deletingLastPathComponent()))
            print(result)
        }
    }
}
