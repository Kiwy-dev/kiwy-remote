// Pure rules. No AppKit, no WebRTC, no capture.
import Foundation

@main enum DirectVideoPolicyChecks {
    static func version(_ raw:String)->Int? {
        if raw=="-" {return nil}
        precondition(["0","1","2"].contains(raw),"Versión no válida: "+raw)
        return Int(raw)
    }
    static func flag(_ raw:String)->Bool {
        precondition(raw=="0" || raw=="1","Valor no válido: "+raw)
        return raw=="1"
    }
    static func watching(_ saved:String,host:Int=120,viewer:Int=120)->DirectVideoNegotiation {
        var video=DirectVideoNegotiation()
        video.active=PairVideo(saved)!
        video.hostLimit=host
        video.beginWatching(viewerLimit:viewer)
        return video
    }
    static func accept(_ video:inout DirectVideoNegotiation,_ request:DirectVideoNegotiation.Request)->DirectVideoNegotiation.Outcome {
        video.commit(request)
        return video.resolve(n:request.n,profile:request.sent.wire,applied:true)
    }
    static func main()throws {
        try matrix()
        preferences()
        retries()
    }
    static func matrix()throws {
        let text=try String(contentsOfFile:"../tests/direct/video-capabilities.txt",encoding:.utf8)
        var rows=text.components(separatedBy:"\n")
        if rows.last=="" {rows.removeLast()}
        var seen=Set<String>(),requests=0,applies=0,extensions=0
        for row in rows {
            let f=row.components(separatedBy:" ")
            precondition(f.count==7,"Fila no válida: "+row)
            precondition(seen.insert(f[0...3].joined(separator:" ")).inserted,"Fila repetida: "+row)
            let policy=DirectVideoPolicy(videoV:version(f[0]),fpsV:version(f[1]),verified:flag(f[2]),host:flag(f[3]))
            precondition(policy.canRequest==flag(f[4]),row)
            precondition(policy.canApply==flag(f[5]),row)
            precondition(policy.extended==flag(f[6]),row)
            precondition(policy.ceiling(120)==(policy.extended ? 120:60),row)
            if policy.canRequest {requests+=1}
            if policy.canApply {applies+=1}
            if policy.extended {extensions+=1}
        }
        precondition(requests>0 && applies>0 && extensions>0 && requests+applies<rows.count)
        print("PASS · matriz común de versiones, verificación y roles (\(rows.count) casos)")
    }
    static func preferences() {
        // Restoring 1080@120 is refused after a temporary limit, leaving 1080@60.
        var video=watching("1080@120",viewer:60)
        let restore=video.adapt()!
        precondition(restore.sent.wire=="1080@60" && !restore.remember)
        precondition(accept(&video,restore) == .applied(save:nil))
        video.viewerLimit=120
        let retry=video.adapt()!
        precondition(retry.sent.wire=="1080@120")
        video.commit(retry)
        precondition(video.resolve(n:retry.n,profile:"1080@60",applied:false) == .refused)
        precondition(video.active.wire=="1080@60" && video.preferred.wire=="1080@120")
        let size=video.resize(720)!
        precondition(size.sent.wire=="720@60")
        precondition(accept(&video,size) == .applied(save:PairVideo("720@120")!))
        precondition(video.active.wire=="720@60" && video.preferred.wire=="720@120")
        // Choosing 60 explicitly does replace the preference.
        let explicit=video.choose(PairVideo("720@60")!)!
        precondition(accept(&video,explicit) == .applied(save:PairVideo("720@60")!))
        precondition(video.adapt()==nil)
        // A mismatched profile is shown, never saved.
        let odd=video.choose(PairVideo("1080@30")!)!
        video.commit(odd)
        precondition(video.resolve(n:odd.n,profile:"480@30",applied:true) == .refused)
        precondition(video.active.wire=="480@30" && video.preferred.wire=="720@60")
        print("PASS · perfil activo y preferencia separados, rechazo y perfil discordante")
    }
    static func retries() {
        var video=watching("480@15")
        let restore=video.adapt()!
        precondition(accept(&video,restore) == .applied(save:nil))
        let first=video.choose(PairVideo("720@120")!)!
        video.commit(first)
        precondition(video.choose(.automatic)==nil && video.resize(480)==nil)
        video.viewerLimit=60
        precondition(video.adapt()==nil && video.limitsChanged)
        let expired=video.expire()
        precondition(expired && video.limitsChanged)
        let second=video.adapt()!
        precondition(second.n==first.n+1 && second.sent.wire=="720@60" && second.remember)
        // Not sent yet: neither the identifier nor the previous request is lost.
        precondition(video.serial==first.n)
        var unsent=video
        precondition(unsent.adapt()==second)
        precondition(unsent.resolve(n:first.n,profile:"720@120",applied:true) == .applied(save:PairVideo("720@120")!))
        video.commit(second)
        precondition(video.resolve(n:first.n,profile:"720@120",applied:true) == .ignored)
        precondition(video.resolve(n:nil,profile:"720@60",applied:true) == .ignored)
        precondition(video.pending?.wire=="720@60" && video.active.wire=="480@15" && video.preferred.wire=="480@15")
        // Without another change a second timeout does not ask for a retry.
        var idle=video
        let idleExpired=idle.expire(),again=idle.expire()
        precondition(idleExpired && !again && !idle.limitsChanged)
        precondition(video.resolve(n:second.n,profile:"720@60",applied:true) == .applied(save:PairVideo("720@120")!))
        precondition(video.resolve(n:second.n,profile:"720@60",applied:true) == .ignored)
        precondition(video.adapt()==nil)
        print("PASS · reintento manual por cambio de límite, envío fallido y respuestas obsoletas")
    }
}
