import Foundation

@main enum ReceiveSelectionChecks {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        func file(_ name: String) throws -> DirectFile {
            try DirectFile(name: name, size: 42, streaming: true)
        }
        func rejected(_ items: [ReceivePlan.Row], _ folder: URL) {
            do {
                _ = try ReceivePlan.destinations(items, in: folder)
                preconditionFailure("Unsafe destination")
            } catch {}
        }

        let files = try (1...50).map { try file("Report \($0).pdf") }
        var plan = ReceivePlan(files)
        precondition(plan.matches(files) && !plan.matches(Array(files.reversed())))
        plan.selectAll(false)
        plan.select(true, at: 10, extending: false)
        plan.select(true, at: 17, extending: true)
        plan.select(true, at: 29, extending: false)
        plan.select(true, at: 25, extending: true)
        precondition(plan.rows.filter(\.selected).count == 13)
        plan.select(false, at: 14, extending: false)
        plan.select(false, at: 12, extending: true)
        precondition(plan.rows.filter(\.selected).count == 10)
        plan.rows[10].name = "Revisado.pdf"
        let subset = try ReceivePlan.destinations(plan.rows.filter(\.selected), in: root)
        precondition(subset.count == 10 && subset[files[10].id]?.lastPathComponent == "Revisado.pdf")
        precondition(subset[files[12].id] == nil && plan.matches(files))
        plan.selectAll(true)
        let all = try ReceivePlan.destinations(plan.rows, in: root)
        precondition(all.count == 50)
        rejected([], root)
        rejected([plan.rows[0], plan.rows[0]], root)
        rejected(plan.rows + ReceivePlan([try file("extra.pdf")]).rows, root)
        print("PASS · individual selection, forward and reverse Shift ranges, renaming and 50-file limit")

        let occupied = root.appendingPathComponent("Memo.txt")
        try Data("original".utf8).write(to: occupied)
        try fm.createSymbolicLink(at: root.appendingPathComponent("Memo (2).txt"),
                                  withDestinationURL: root.appendingPathComponent("missing"))
        try fm.createDirectory(at: root.appendingPathComponent("Memo (3).txt"), withIntermediateDirectories: false)
        let names = ["Memo.txt", "Memo.txt", "Memo (4).txt", "Kiwy", "kiwy", "café.txt", "cafe\u{301}.txt"]
        let rows = ReceivePlan(try names.map(file)).rows
        let paths = try ReceivePlan.destinations(rows, in: root)
        let assigned = rows.compactMap { paths[$0.id]?.lastPathComponent }
        precondition(assigned == ["Memo (5).txt", "Memo (6).txt", "Memo (4).txt",
                                  "Kiwy", "kiwy (2)", "café.txt", "cafe\u{301} (2).txt"])
        let original = try Data(contentsOf: occupied)
        let untouched = try fm.contentsOfDirectory(atPath: root.path)
        precondition(original == Data("original".utf8) && untouched.count == 3)
        let long = String(repeating: "🟢", count: 59) + ".pdf"
        let equal = ReceivePlan([try file(long), try file(long)]).rows
        let longPaths = try ReceivePlan.destinations(equal, in: root)
        let renamed = longPaths[equal[1].id]!.lastPathComponent
        precondition(DirectFile.safe(renamed) && renamed.hasSuffix(" (2).pdf"))
        print("PASS · in-batch collisions, existing files, dangling links, directories, Unicode and long names")

        for unsafe in ["", "../x", "/tmp/x", ".hidden", "x/y", "x:y", "x\n", " x", "x.", "x\u{202e}y"] {
            var edited = rows
            edited[0].name = unsafe
            rejected(edited, root)
        }
        rejected(rows, occupied)
        rejected(rows, root.appendingPathComponent("missing", isDirectory: true))
        let alias = root.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: root)
        rejected(rows, alias)
        print("PASS · invalid edits, missing folders and unsafe destinations fail without writes")
    }
}
