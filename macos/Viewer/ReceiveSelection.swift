import Darwin
import SwiftUI

/// Keep edits local until the receiver approves a particular offer.
struct ReceivePlan {
    struct Row: Identifiable, Sendable {
        let id: String
        let original: String
        let size: Int
        var name: String
        var selected = true
    }

    var rows: [Row]
    private var anchor: Int?

    init(_ offers: [DirectFile]) {
        rows = offers.map { Row(id: $0.id, original: $0.name, size: $0.size, name: $0.name) }
    }

    mutating func select(_ value: Bool, at index: Int, extending: Bool) {
        let start = extending ? anchor ?? index : index
        for i in min(start, index)...max(start, index) { rows[i].selected = value }
        if !extending || anchor == nil { anchor = index }
    }

    mutating func selectAll(_ value: Bool) {
        for i in rows.indices { rows[i].selected = value }
        anchor = nil
    }

    func matches(_ offers: [DirectFile]) -> Bool {
        rows.count == offers.count && zip(rows, offers).allSatisfy {
            $0.id == $1.id && $0.original == $1.name && $0.size == $1.size
        }
    }

    private static func key(_ name: String) -> String {
        name.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            .precomposedStringWithCanonicalMapping
    }

    private static func numbered(_ name: String, _ number: Int) throws -> String {
        let ext = (name as NSString).pathExtension
        let suffix = " (\(number))" + (ext.isEmpty ? "" : "." + ext)
        var base = (name as NSString).deletingPathExtension
        while !base.isEmpty && base.utf8.count + suffix.utf8.count > 240 { base.removeLast() }
        guard !base.isEmpty, DirectFile.safe(base + suffix) else { throw DirectCode.Issue.write }
        return base + suffix
    }

    // This is a preflight only. DirectSink publishes with RENAME_EXCL if the
    // destination is still free when the last byte has been verified.
    static func destinations(_ items: [Row], in folder: URL) throws -> [String: URL] {
        guard (1...50).contains(items.count), Set(items.map(\.id)).count == items.count,
              items.allSatisfy({ $0.selected && DirectFile.safe($0.name) }) else { throw DirectCode.Issue.badFile }
        guard folder.isFileURL, FileManager.default.isWritableFile(atPath: folder.path) else {
            throw ReceiveFolders.Issue.unavailable
        }
        let dir = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dir >= 0 else { throw ReceiveFolders.Issue.unavailable }
        defer { close(dir) }
        if let capacity = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
           capacity < items.reduce(0, { $0 + $1.size }) { throw DirectCode.Issue.full }

        let originals = Set(items.map { key($0.name) })
        var used = Set<String>()
        var result: [String: URL] = [:]
        for item in items {
            for number in 1...1000 {
                let name = try number == 1 ? item.name : numbered(item.name, number)
                let normalized = key(name)
                if used.contains(normalized) || (number > 1 && originals.contains(normalized)) { continue }
                // A dangling symlink still occupies the name, unlike fileExists(atPath:).
                var info = stat()
                if fstatat(dir, name, &info, AT_SYMLINK_NOFOLLOW) == 0 { continue }
                guard errno == ENOENT else { throw DirectCode.Issue.write }
                used.insert(normalized)
                result[item.id] = folder.appendingPathComponent(name, isDirectory: false)
                break
            }
            guard result[item.id] != nil else { throw DirectCode.Issue.write }
        }
        return result
    }
}

@MainActor struct ReceiveSelection: View {
    @ObservedObject var files: DirectFiles
    private final class Editor: ObservableObject {
        let offerID: String?
        weak var chooser: NSSavePanel?
        @Published var plan: ReceivePlan
        @Published var failure = ""
        @Published var resolving = false

        init(_ id: String?, _ items: [DirectFile]) {
            offerID = id
            plan = ReceivePlan(items)
        }
    }
    @StateObject private var editor: Editor

    init(files: DirectFiles) {
        self.files = files
        _editor = StateObject(wrappedValue: Editor(files.incomingOfferID, files.incomingOffers))
    }

    private var current: Bool {
        editor.offerID != nil && files.reviewingOfferID == editor.offerID && editor.plan.matches(files.incomingOffers)
    }
    private var selected: [ReceivePlan.Row] { editor.plan.rows.filter(\.selected) }
    private var invalid: Bool { selected.contains { !DirectFile.safe($0.name) } }
    private var multiple: Bool { editor.plan.rows.count > 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionCaption(multiple ? "Te envían \(editor.plan.rows.count) archivos" : "Te envían un archivo")
                Spacer()
                if multiple {
                    let all = selected.count == editor.plan.rows.count
                    Button(all ? "Deseleccionar todos" : "Seleccionar todos") {
                        editor.plan.selectAll(!all)
                        editor.failure = ""
                    }
                }
            }
            if multiple {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(editor.plan.rows.indices, id: \.self) { index in row(index) }
                    }.padding(4)
                }
                .frame(height: min(232, CGFloat(editor.plan.rows.count) * 36 + 8))
                HStack {
                    Text("\(selected.count) de \(editor.plan.rows.count) · " + size(selected.reduce(0) { $0 + $1.size }))
                        .monospacedDigit()
                    Spacer()
                    Text("Mayús + clic para marcar un rango").foregroundStyle(.secondary)
                }.font(.callout)
            } else if !editor.plan.rows.isEmpty {
                row(0)
            }
            if invalid {
                Text("Cambia los nombres marcados. Evita los caracteres especiales y los espacios en los extremos.")
                    .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            } else if !editor.failure.isEmpty {
                Text(editor.failure).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Group {
                    Button(editor.resolving ? "Preparando…" : "Guardado rápido") { save(choose: false) }
                        .buttonStyle(KiwyAction())
                    Button("Guardar como…") { save(choose: true) }.controlSize(.large)
                }.disabled(invalid || selected.isEmpty)
                Spacer()
                Button(multiple ? "Rechazar todo":"Rechazar", role: .destructive) {
                    if current { files.declineOffers() }
                }
            }
            let inbox = ReceiveFolders.standard
            Label("Guardado rápido en " + (inbox.customized(nil) ? inbox.display(nil) : "Descargas"),
                  systemImage: "folder")
                .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                .help(inbox.display(nil))
            Text("Los nombres repetidos se numeran.").font(.callout).foregroundStyle(.secondary)
        }
        .disabled(editor.resolving || !current)
        .onDisappear { editor.chooser?.cancel(nil) }
    }

    private func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .decimal)
    }

    private func row(_ index: Int) -> some View {
        let item = editor.plan.rows[index]
        return HStack(spacing: 9) {
            if multiple {
                Toggle(isOn: Binding(get: { editor.plan.rows[index].selected }, set: { value in
                    editor.plan.select(value, at: index, extending: NSEvent.modifierFlags.contains(.shift))
                    editor.failure = ""
                })) { Image(systemName: "doc") }
                    .toggleStyle(.checkbox)
                    .accessibilityLabel("Recibir " + item.original)
            }
            HStack(spacing: 9) {
                TextField("Nombre del archivo", text: $editor.plan.rows[index].name)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Nombre para guardar " + item.original)
                    .help(item.original)
                    .onChange(of: item.name) { _ in editor.failure = "" }
                if item.selected && !DirectFile.safe(item.name) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red).accessibilityLabel("Nombre no válido")
                }
                Text(size(item.size)).font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            .highPriorityGesture(TapGesture().modifiers(.shift).onEnded { _ in
                guard multiple else { return }
                editor.plan.select(!item.selected, at: index, extending: true)
                editor.failure = ""
            })
        }
        .frame(minHeight: 30)
    }

    private func chooseDestination(_ items: inout [ReceivePlan.Row]) async -> URL? {
        let resume = files.pauseInput()
        defer { editor.chooser = nil; resume() }
        let panel: NSSavePanel
        if items.count == 1 {
            panel = NSSavePanel()
            panel.nameFieldStringValue = items[0].name
            panel.isExtensionHidden = false
            panel.message = "Si el nombre ya existe, Kiwy agregará un número."
        } else {
            let open = NSOpenPanel()
            open.canChooseFiles = false
            open.canChooseDirectories = true
            open.allowsMultipleSelection = false
            open.prompt = "Elegir carpeta"
            open.message = "Guardar \(items.count) archivos con los nombres que elegiste."
            panel = open
        }
        panel.canCreateDirectories = true
        panel.directoryURL = try? ReceiveFolders.standard.resolve(nil)
        editor.chooser = panel
        let response = await withCheckedContinuation { continuation in
            panel.begin { continuation.resume(returning: $0) }
        }
        guard response == .OK, current, let url = panel.url else { return nil }
        if items.count == 1 {
            items[0].name = url.lastPathComponent
            return url.deletingLastPathComponent()
        }
        return url
    }

    private func save(choose: Bool) {
        guard current, !editor.resolving, !invalid, !selected.isEmpty else { return }
        editor.failure = ""
        editor.resolving = true
        Task { [selected] in
            defer { editor.resolving = false }
            guard current else { return }
            var items = selected
            let folder = choose ? await chooseDestination(&items) : nil
            guard current, !choose || folder != nil else { return }
            do {
                let destinations = try await Task.detached(priority: .userInitiated) { [items] in
                    let directory = try folder ?? ReceiveFolders.standard.resolve(nil)
                    return try ReceivePlan.destinations(items, in: directory)
                }.value
                guard current else { return }
                files.approve(destinations)
            } catch {
                if current { editor.failure = error.localizedDescription }
            }
        }
    }
}
