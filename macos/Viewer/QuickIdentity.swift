import Foundation
import Security
import CryptoKit
import LocalAuthentication

enum QuickIdentity {
    // Only this server is eligible for foreground activation by default.
    static let defaultOrigin="https://kiwy-remote-quick.kiwystudio.workers.dev"
    static func origin(_ text:String)->String? {
        let value=text.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        guard value.utf8.count<300,value.range(of:#"^https://[a-z0-9.-]+(?::[0-9]{1,5})?/?\z"#,options:.regularExpression) != nil,
              var parts=URLComponents(string:value),let host=parts.host,!host.isEmpty,
              host.split(separator:".",omittingEmptySubsequences:false).allSatisfy({!$0.isEmpty && $0.count<=63 && !$0.hasPrefix("-") && !$0.hasSuffix("-")}),
              (1...65535).contains(parts.port ?? 443) else{return nil}
        if parts.port==443 {parts.port=nil}
        parts.path=""
        return parts.url?.absoluteString
    }
    static func tag(_ key:String)->String {DirectCode.sha(Data(("kiwy-quick-v2:"+key).utf8))}
    static func number(_ tag:String)->String? {
        guard DirectFile.validSHA(tag),let n=UInt64(tag.prefix(12),radix:16) else{return nil}
        return String(format:"%012llu",n % 1_000_000_000_000)
    }
    static func validName(_ name:String)->Bool {
        (1...48).contains(name.utf16.count) && name==name.trimmingCharacters(in:.whitespacesAndNewlines) &&
        name.range(of:#"[\p{Cc}\p{Cf}]"#,options:.regularExpression)==nil
    }
    static func generate()throws->String {
        var bytes=[UInt8](repeating:0,count:32)
        guard SecRandomCopyBytes(kSecRandomDefault,bytes.count,&bytes)==errSecSuccess else{throw CocoaError(.fileReadUnknown)}
        return bytes.map{String(format:"%02x",$0)}.joined()
    }
}

struct QuickPeer:Codable,Equatable {
    let id:String,name:String,platform:String,tag:String
    var valid:Bool {
        QuickIdentity.number(tag)==id && QuickIdentity.validName(name) && ["macos","windows","android"].contains(platform)
    }
}

/// The coordinator credential is independent of the app's signing identity.
/// No keychain lookup, migration or password fallback, even for older installs.
protocol QuickCredential {
    func loadOrCreate(origin:String)throws->String
    func rotate(origin:String,expectedTag:String)throws->String
    func forget(origin:String)throws
}

struct QuickDeviceCredential:QuickCredential {
    enum Issue:Error {case unavailable,invalid,storage}
    private struct Envelope:Codable {
        let version:Int
        let deviceKey:Data
        let ephemeralPublicKey:Data
        let sealed:Data
    }
    private let folder:URL?
    init(folder:URL?=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first?
        .appendingPathComponent("Kiwy Remote/Quick",isDirectory:true)) {self.folder=folder}

    private func context()->LAContext {
        let context=LAContext()
        context.interactionNotAllowed=true
        return context
    }
    private func derive(_ shared:SharedSecret,_ origin:String)->SymmetricKey {
        shared.hkdfDerivedSymmetricKey(using:SHA256.self,salt:Data("dev.kiwy.remote.Quick.v1".utf8),
                                        sharedInfo:Data(origin.utf8),outputByteCount:32)
    }
    private func seal(_ origin:String)throws->Data {
        guard SecureEnclave.isAvailable,
              let access=SecAccessControlCreateWithFlags(nil,kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                       .privateKeyUsage,nil) else {throw Issue.unavailable}
        let device=try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl:access,authenticationContext:context())
        let ephemeral=P256.KeyAgreement.PrivateKey()
        let shared=try ephemeral.sharedSecretFromKeyAgreement(with:device.publicKey)
        let plain=Data(try QuickIdentity.generate().utf8)
        let box=try AES.GCM.seal(plain,using:derive(shared,origin),authenticating:Data(origin.utf8))
        guard let sealed=box.combined else{throw Issue.invalid}
        // dataRepresentation is an opaque device-bound key blob, not a raw private key.
        let envelope=Envelope(version:1,deviceKey:device.dataRepresentation,
                              ephemeralPublicKey:ephemeral.publicKey.x963Representation,sealed:sealed)
        return try PropertyListEncoder().encode(envelope)
    }
    private func unseal(_ data:Data,origin:String)throws->String {
        let envelope=try PropertyListDecoder().decode(Envelope.self,from:data)
        guard envelope.version==1 else{throw Issue.invalid}
        let key=try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation:envelope.deviceKey,
                                                               authenticationContext:context())
        let peer=try P256.KeyAgreement.PublicKey(x963Representation:envelope.ephemeralPublicKey)
        let shared=try key.sharedSecretFromKeyAgreement(with:peer)
        let plain=try AES.GCM.open(AES.GCM.SealedBox(combined:envelope.sealed),using:derive(shared,origin),
                                   authenticating:Data(origin.utf8))
        guard let secret=String(data:plain,encoding:.utf8),DirectFile.validSHA(secret) else{throw Issue.invalid}
        return secret
    }

    private func withStorage<T>(_ origin:String,exclusive:Bool=false,_ action:(Int32,String)throws->T)throws->T {
        guard let folder,QuickIdentity.origin(origin)==origin else{throw Issue.invalid}
        let fm=FileManager.default
        try fm.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let dir=open(folder.path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
        guard dir>=0 else{throw Issue.storage}
        defer{close(dir)}
        var info=stat()
        // The directory stays stable across renames. Concurrent first launches can
        // still race to create the same file, but rotation and removal run alone.
        guard fstat(dir,&info)==0,info.st_uid==geteuid(),info.st_mode & 0o077 == 0,
              flock(dir,(exclusive ? LOCK_EX:LOCK_SH) | LOCK_NB)==0 else{throw Issue.storage}
        return try action(dir,DirectCode.sha(Data(origin.utf8))+".sealed")
    }
    private func read(_ dir:Int32,_ name:String)throws->Data? {
        let fd=openat(dir,name,O_RDONLY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK)
        if fd<0 && errno==ENOENT {return nil}
        guard fd>=0 else{throw Issue.storage}
        let file=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer{try? file.close()}
        var info=stat()
        guard fstat(fd,&info)==0,info.st_mode & S_IFMT == S_IFREG,info.st_uid==geteuid(),
              info.st_nlink==1,info.st_mode & 0o077 == 0,(1...8192).contains(info.st_size),
              let data=try file.read(upToCount:8193),data.count==info.st_size else{throw Issue.invalid}
        return data
    }
    private func withCandidate(_ dir:Int32,origin:String,_ commit:(String,String)throws->String)throws->String {
        let data=try seal(origin)
        let temp="."+UUID().uuidString
        let fd=openat(dir,temp,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0o600)
        guard fd>=0 else{throw Issue.storage}
        defer{unlinkat(dir,temp,0)}
        let file=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        try file.write(contentsOf:data)
        try file.synchronize()
        try file.close()
        guard let written=try read(dir,temp),written==data else{throw Issue.storage}
        return try commit(temp,unseal(written,origin:origin))
    }
    func loadOrCreate(origin:String)throws->String {
        try withStorage(origin){ dir,name in
            if let data=try read(dir,name) {return try unseal(data,origin:origin)}
            return try withCandidate(dir,origin:origin){temp,secret in
                // A concurrent launch must reuse the winning credential, never replace it.
                if renameatx_np(dir,temp,dir,name,UInt32(RENAME_EXCL))==0 {return secret}
                guard errno==EEXIST,let existing=try read(dir,name) else{throw Issue.storage}
                return try unseal(existing,origin:origin)
            }
        }
    }
    func rotate(origin:String,expectedTag:String)throws->String {
        try withStorage(origin,exclusive:true){dir,name in
            guard DirectFile.validSHA(expectedTag),let current=try read(dir,name),
                  try QuickIdentity.tag(unseal(current,origin:origin))==expectedTag else{throw Issue.invalid}
            return try withCandidate(dir,origin:origin){temp,secret in
                guard QuickIdentity.number(QuickIdentity.tag(secret)) != QuickIdentity.number(expectedTag),
                      try read(dir,name)==current else{throw Issue.invalid}
                // Commit only after verifying both files. Failure leaves the old identity intact.
                guard renameat(dir,temp,dir,name)==0 else{throw Issue.storage}
                return secret
            }
        }
    }
    func forget(origin:String)throws {
        try withStorage(origin,exclusive:true){dir,name in
            guard unlinkat(dir,name,0)==0 || errno==ENOENT else{throw Issue.storage}
        }
    }
}
