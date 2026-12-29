import Foundation

@main enum ReceiveFoldersChecks {
    static func main() throws {
        let fm=FileManager.default
        let suite="KiwyTest."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        let temp=fm.temporaryDirectory.appendingPathComponent(suite).resolvingSymlinksInPath()
        defer {defaults.removePersistentDomain(forName:suite);try? fm.removeItem(at:temp)}
        let common=temp.appendingPathComponent("Common")
        let separate=temp.appendingPathComponent("Other")
        for url in [common,separate]{try fm.createDirectory(at:url,withIntermediateDirectories:true)}
        let inbox=ReceiveFolders(defaults:defaults,downloads:temp)
        func location(_ id:String?) -> String? {(try? inbox.resolve(id))?.path}
        precondition(location("one")==temp.path)
        try inbox.choose(common,for:nil)
        try inbox.choose(separate,for:"one")
        precondition(location("two")==common.path && location("one")==separate.path)
        let restored=ReceiveFolders(defaults:defaults,downloads:temp)
        precondition(restored.display("one")==separate.path)
        try fm.moveItem(at:separate,to:temp.appendingPathComponent("Moved"))
        precondition(location("one")==nil,"Never silently change a sender's folder")
        inbox.reset("one")
        precondition(location("one")==common.path)
        for invalid in [URL(fileURLWithPath:"/System/Library"),fm.homeDirectoryForCurrentUser,common.appendingPathComponent(".private")]{
            do {try inbox.choose(invalid,for:"one");preconditionFailure("Reserved folder")}
            catch is ReceiveFolders.Issue {}
        }
        let unknown=try ReceiveFolders.uploadDirectory(for:nil,destination:"downloads")
        let explicit=try ReceiveFolders.uploadDirectory(for:"one",destination:"folder")
        precondition(unknown==nil && explicit==nil)
        print("PASS · predeterminada, equipo, cambio de ruta, restablecer y destinos explícitos")
    }
}
