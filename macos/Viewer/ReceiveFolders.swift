import Foundation

/// All decisions are made locally. A sender can never supply a destination path
/// for a normal upload, nor select another sender's directory.
public struct ReceiveFolders {
    private struct Selection: Codable {
        let path: String
        let bookmark: Data
    }
    enum Issue: LocalizedError {
        case unavailable, invalid
        var errorDescription: String? {
            switch self {
            case .invalid: return "Elige una carpeta para documentos, fuera de las aplicaciones y de los archivos del sistema."
            case .unavailable: return "La carpeta de recepción no está disponible. En Kiwy, abre Archivos y vuelve a elegirla. Si macOS bloqueó el acceso, revisa Configuración del Sistema → Privacidad y seguridad → Archivos y carpetas → Kiwy Remote."
            }
        }
    }
    static let standard = ReceiveFolders()
    let defaults: UserDefaults
    let downloads: URL
    init(defaults: UserDefaults = .standard, downloads: URL? = nil) {
        self.defaults = defaults
        self.downloads = downloads ?? FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask)[0]
    }
    private func key(_ id:String?) -> String {
        guard let id, !id.isEmpty else { return "KiwyInbox.v1.default" }
        return "KiwyInbox.v1.peer." + Data(id.utf8).base64EncodedString()
    }
    private func selected(_ id:String?) -> Data? { defaults.data(forKey:key(id)) }
    func customized(_ id:String?) -> Bool { selected(id) != nil }
    func reset(_ id:String?) { defaults.removeObject(forKey:key(id)) }
    private func setting(_ id:String?) -> Data? { selected(id) ?? selected(nil) }
    func display(_ id:String?) -> String {
        guard let data=setting(id) else {return downloads.path}
        return (try? JSONDecoder().decode(Selection.self,from:data))?.path ?? "Elige una nueva carpeta"
    }
    private func validate(_ url:URL) throws {
        let home=FileManager.default.homeDirectoryForCurrentUser
        let path=url.path
        let excluded=["/System","/Library","/Applications","/usr","/bin","/sbin","/private/etc",
                      home.appendingPathComponent("Library").path,home.appendingPathComponent("Applications").path]
        guard url.isFileURL, !excluded.contains(where:{path==$0 || path.hasPrefix($0+"/")}),
              path != home.path, url.pathComponents.count>2,
              !url.pathComponents.contains(where:{$0.hasPrefix(".") || ["app","bundle","framework","plugin"].contains(($0 as NSString).pathExtension.lowercased())})
        else {throw Issue.invalid}
        guard let props=try? url.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey,.isPackageKey]),
              props.isDirectory==true, props.isSymbolicLink != true, props.isPackage != true,
              FileManager.default.isWritableFile(atPath:path) else {throw Issue.unavailable}
    }
    func choose(_ url:URL, for id:String?) throws {
        let canonical=url.standardizedFileURL.resolvingSymlinksInPath()
        try validate(canonical)
        let bookmark=try canonical.bookmarkData(options:.minimalBookmark,includingResourceValuesForKeys:nil,relativeTo:nil)
        let entry=Selection(path:canonical.path,bookmark:bookmark)
        defaults.set(try JSONEncoder().encode(entry),forKey:key(id))
    }
    func resolve(_ id:String?) throws -> URL {
        guard let data=setting(id) else {return downloads}
        var stale=false
        guard let entry=try? JSONDecoder().decode(Selection.self,from:data),
              let url=try? URL(resolvingBookmarkData:entry.bookmark,options:[.withoutUI,.withoutMounting],relativeTo:nil,bookmarkDataIsStale:&stale),
              !stale, url.standardizedFileURL.resolvingSymlinksInPath().path == entry.path
        else {throw Issue.unavailable}
        let canonical=url.standardizedFileURL.resolvingSymlinksInPath()
        try validate(canonical)
        return canonical
    }
    public static func uploadDirectory(for authenticatedDevice:String?, destination:String) throws -> URL? {
        guard destination=="downloads", let id=authenticatedDevice, !id.isEmpty else {return nil}
        return try standard.resolve(id)
    }
}
