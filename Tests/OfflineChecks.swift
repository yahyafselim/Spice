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
        try fm.createDirectory(at: root.appendingPathComponent("UI Design"), withIntermediateDirectories: true)
        let names = (1...7).map { "UI Design/Topic \($0)" }
        for name in names { try write(name + ".md", "Layout spacing " + String(repeating: "é", count: 220)) }
        try write("UI.md", "<!-- spice-section-index -->\n- [[UI Design/Topic 1|first]]")
        let selected = try vault.selectedContext(["UI"] + names)
        precondition(selected.sources.count == 8)
        let noteGraph = vault.graph()
        let bytes = noteGraph["bytes"] as! [String:Int]
        precondition((["UI"] + names).reduce(0) { $0 + bytes[$1]! } == selected.text.utf8.count)
        precondition(Prescience.designRequest("Update the UI", skills: []))
        let branch = vault.branchNotes("UI spacing", designing: true, skipping: ["UI"])
        precondition(branch.count == 7)
        let packed = Prescience.pack(branch, query: "spacing", bytes: 2800)
        precondition(packed.count > 4 && packed.reduce(0) { $0 + $1.name.utf8.count + $1.text.utf8.count + 4 } <= 2800)
        precondition(vault.branchNotes("Python script", designing: false, skipping: []).isEmpty)
        let longText = String(repeating: "x", count: 20_000)
        try write("Long.md", longText)
        precondition((try? vault.selectedContext(["Long"], window: .efficient)) == nil)
        let fullNote = try vault.selectedContext(["Long"], window: .balanced)
        precondition(fullNote.text.contains(longText))
        var scoped = Workspace(root)
        scoped.pageCharacters = ContextWindow.extended.pageCharacters
        let page = try scoped.call("read_file", ["path":"Long.md"])
        precondition(page.output.contains("offset 12000"))
        let file = LocalDocument(name: "long", text: longText, clipped: false)
        let small = LocalDocument.excerpts([file], question: "", window: .efficient)
        let large = LocalDocument.excerpts([file], question: "", window: .balanced)
        precondition(small[0]["text"]!.count <= 8000 && large[0]["text"]!.count > 8000)
        let library = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Skills")
        let skills = NativeSkill.all(in: library)
        precondition(Set(skills.map(\.id)).isSuperset(of: ["ui-design","ui-audit","design-engineering","design-references","accessibility","motion-design"]))
        let portfolio = NativeSkill.select(for: "Build me another portfolio", root: library)
        precondition(portfolio.contains { $0.id == "ui-design" })
        let glass = NativeSkill.select(for: "Implement a portfolio website with liquid-glass and motion design animations", root: library)
        let instructions = NativeSkill.instructions(for: glass)
        precondition(instructions.contains("-webkit-backdrop-filter") && instructions.contains("feDisplacementMap"))
        let mixed = NativeSkill.select(for: "Build an accessible portfolio dashboard with liquid glass, drag and drop, animations and a UI audit", root: library)
        precondition(mixed.count >= 7)
        let full = NativeSkill.instructions(for: mixed).utf8.count
        precondition(NativeSkill.pack(mixed, bytes: full).count == mixed.count)
        precondition(NativeSkill.pack(mixed, bytes: full - 1).count < mixed.count)
        precondition(NativeSkill.pack(mixed, bytes: 0).isEmpty)
        let tinySkill = NativeSkill(id: "small", name: "Test", triggers: [], instructions: "🎨")
        let exact = NativeSkill.instructions(for: [tinySkill]).utf8.count
        precondition(NativeSkill.pack(mixed + [tinySkill], bytes: exact).map(\.id) == ["small"])
        precondition(NativeSkill.pack([tinySkill], bytes: exact - 1).isEmpty)
        let many = Array(repeating: mixed, count: 16).flatMap { $0 }
        var previous = 0
        for window in ContextWindow.allCases {
            let bytes = (window.inputLimit(toolReasoning: true) - window.headroom - 128 - 6000) * 4
            let packed = NativeSkill.pack(many, bytes: bytes)
            precondition(packed.count > previous && NativeSkill.instructions(for: packed).utf8.count <= bytes)
            previous = packed.count
        }
        let recipes = [
            ("Build a website with an accessible modal dialog", "accessibility", "showModal()"),
            ("Implement a dashboard data table", "design-references", "tabular-nums"),
            ("Build a website with drag and drop", "design-engineering", "insertBefore"),
            ("Build a portfolio website with an animated counter", "motion-design", "Intl.NumberFormat"),
            ("Review the UI for horizontal overflow", "ui-audit", "getBoundingClientRect"),
            ("Create a responsive portfolio", "ui-design", "auto-fit"),
            ("Implement a glassmorphism dashboard", "liquid-glass", "backdrop-filter")
        ]
        for (prompt, id, example) in recipes {
            let selected = NativeSkill.select(for: prompt, root: library)
            precondition(selected.contains { $0.id == id }, prompt)
            let guidance = NativeSkill.instructions(for: selected)
            precondition(guidance.contains(example) && guidance.contains("[[UI Design/"), prompt)
        }
        try write("Projects.md", "# Projects\n- Keep my notes\n")
        func record(_ folder: String, _ file: String) throws -> [String:String]? {
            try vault.recordProject(workspace: "workspace", folder: folder, files: [folder + "/" + file], checks: [:])
        }
        _ = try record("sample-app", "index.html")
        _ = try record("sample-app-beta", "index.html")
        _ = try record("sample-app", "styles.css")
        let unchanged = try record("sample-app", "styles.css")
        let projects = vault.fullText(root.appendingPathComponent("Projects.md"))
        precondition(unchanged == nil && projects.contains("Keep my notes") && projects.contains("styles.css"))
        precondition(projects.components(separatedBy: "latest edits").count == 3 && projects.contains("sample-app-beta"))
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
        try write("style.css","@media(min-width:1px){button{color:black}} button{color:#eee;background:white;height:44px}")
        let conflict = try await LayoutAudit.inspect("index.html", in: workspace)
        precondition(conflict.contains("Multiple matching color rules"), conflict)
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
