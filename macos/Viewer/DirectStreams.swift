import Foundation
import CryptoKit
import Darwin

struct DirectFile {
    typealias Issue=DirectCode.Issue
    static let legacyMax=25*1024*1024
    static let maxBytes=300_000_000_000
    static let window=16
    let id:String,name:String,size:Int
    let streaming:Bool
    var sha:String?
    var chunk:Int {streaming ? 36864:12288}
    var chunks:Int {(size+chunk-1)/chunk}
    var label:String {name+"  ·  "+ByteCountFormatter.string(fromByteCount:Int64(size),countStyle:.decimal)}
    static func safe(_ leaf:String)->Bool {
        !leaf.isEmpty && leaf.utf8.count<=240 && !leaf.hasPrefix(".") && !leaf.hasSuffix(".") &&
        leaf==leaf.trimmingCharacters(in:.whitespacesAndNewlines) &&
        leaf.range(of:#"[\p{Cc}\p{Cf}/\\:*?"<>|]"#,options:.regularExpression)==nil
    }
    static func validID(_ id:String)->Bool {
        id.range(of:#"^[0-9a-f]{32}\z"#,options:.regularExpression) != nil
    }
    static func validSHA(_ hash:String?)->Bool {
        hash?.range(of:#"^[0-9a-f]{64}\z"#,options:.regularExpression) != nil
    }
    init?(_ message:DirectPacket,streaming:Bool) {
        guard let id=message.id,Self.validID(id),let name=message.name,Self.safe(name),
              let size=message.size,(1...(streaming ? Self.maxBytes:Self.legacyMax)).contains(size),
              streaming ? (message.v==2 && message.sha==nil) : (message.v==nil && Self.validSHA(message.sha))
        else{return nil}
        self.id=id;self.name=name;self.size=size;self.sha=message.sha;self.streaming=streaming
    }
    init(name:String,size:Int,streaming:Bool,sha:String?=nil)throws {
        guard Self.safe(name),size>0 else{throw Issue.badFile}
        guard size<=(streaming ? Self.maxBytes:Self.legacyMax) else{throw streaming ? Issue.badFile:Issue.legacy}
        var rng=SystemRandomNumberGenerator()
        id=(0..<16).map{_ in String(format:"%02x",UInt8.random(in:0...255,using:&rng))}.joined()
        self.name=name;self.size=size;self.streaming=streaming;self.sha=sha
    }
    var packet:DirectPacket {DirectPacket(t:"file",id:id,name:name,size:size,sha:sha,v:streaming ? 2:nil)}
}

/// The same descriptor is used for the entire transfer. Only v1 needs a
/// preliminary hashing pass. V2 does not read a single byte before acceptance.
actor DirectSource {
    private let file:FileHandle
    nonisolated let item:DirectFile
    private var hash=SHA256()
    private var bytes=0
    private let modified:timespec

    init(_ url:URL,streaming:Bool)throws {
        guard url.isFileURL,DirectFile.safe(url.lastPathComponent) else{throw DirectCode.Issue.badFile}
        let fd=Darwin.open(url.path,O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC)
        guard fd>=0 else{throw DirectCode.Issue.badFile}
        let input=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        var info=stat()
        guard fstat(fd,&info)==0,(info.st_mode&S_IFMT)==S_IFREG else{throw DirectCode.Issue.badFile}
        var metadata=try DirectFile(name:url.lastPathComponent,size:Int(info.st_size),streaming:streaming)
        if !streaming {
            var sha=SHA256()
            var remaining=metadata.size
            while remaining>0 {
                try Task.checkCancellation()
                guard let block=try input.read(upToCount:min(remaining,64*1024)),!block.isEmpty else{throw DirectCode.Issue.badFile}
                remaining-=block.count;sha.update(data:block)
            }
            metadata.sha=sha.finalize().map{String(format:"%02x",$0)}.joined()
            try input.seek(toOffset:0)
        }
        file=input;item=metadata;modified=info.st_mtimespec
    }
    private func unchanged()throws {
        var info=stat()
        guard fstat(file.fileDescriptor,&info)==0,info.st_size==item.size,
              info.st_mtimespec.tv_sec==modified.tv_sec,info.st_mtimespec.tv_nsec==modified.tv_nsec else{
            throw DirectCode.Issue.changed
        }
    }
    func batch(_ count:Int)throws->[Data] {
        try unchanged()
        var result:[Data]=[]
        for _ in 0..<min(count,DirectFile.window) where bytes<item.size {
            try Task.checkCancellation()
            let n=min(item.chunk,item.size-bytes)
            guard let data=try file.read(upToCount:n),data.count==n else{throw DirectCode.Issue.changed}
            hash.update(data:data);bytes+=n;result.append(data)
        }
        return result
    }
    func digest()throws->String {
        try unchanged()
        guard bytes==item.size else{throw DirectCode.Issue.changed}
        try file.close()
        let result=hash.finalize().map{String(format:"%02x",$0)}.joined()
        if let expected=item.sha,expected != result {throw DirectCode.Issue.changed}
        return result
    }
}

/// Private temporary file in the chosen directory. No copy or overwrite on
/// publish; interrupted writes never become visible under the requested name.
actor DirectSink {
    private let handle:FileHandle
    private let temp:URL
    private let target:URL
    private let item:DirectFile
    private var hash=SHA256()
    private var count=0
    private var published=false

    init(_ item:DirectFile,to target:URL)throws {
        guard target.isFileURL,DirectFile.safe(target.lastPathComponent),
              !FileManager.default.fileExists(atPath:target.path) else{throw DirectCode.Issue.write}
        let directory=target.deletingLastPathComponent()
        if let available=try? directory.resourceValues(forKeys:[.volumeAvailableCapacityKey]).volumeAvailableCapacity,
           available<item.size {throw DirectCode.Issue.full}
        let url=directory.appendingPathComponent(".kiwy-"+UUID().uuidString+".part")
        let fd=Darwin.open(url.path,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0o600)
        guard fd>=0 else{throw DirectCode.Issue.write}
        handle=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        self.item=item;self.target=target;temp=url
    }
    func append(_ data:Data)throws {
        try Task.checkCancellation()
        guard !published,count<item.size,data.count==min(item.chunk,item.size-count) else{throw DirectCode.Issue.checksum}
        try handle.write(contentsOf:data)
        hash.update(data:data);count+=data.count
    }
    func finish(_ digest:String)throws {
        guard !published,count==item.size,DirectFile.validSHA(digest),
              hash.finalize().map({String(format:"%02x",$0)}).joined()==digest else{throw DirectCode.Issue.checksum}
        try handle.synchronize()
        try handle.close()
        try Task.checkCancellation()
        guard renamex_np(temp.path,target.path,UInt32(RENAME_EXCL))==0 else{throw DirectCode.Issue.write}
        published=true
    }
    deinit {
        if !published {try? handle.close();Darwin.unlink(temp.path)}
    }
}
