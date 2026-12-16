import Foundation
#if canImport(XCTest)
import XCTest
@testable import TailRemote
final class KiwyAccountsTests:XCTestCase {
    func testSeparationAndLifetime() throws {try checkKiwyAccountPolicy()}
}
#else
@main enum KiwyAccountsTests {
    static func main()throws{try checkKiwyAccountPolicy();print("Kiwy account policy passed")}
}
#endif

private func checkKiwyAccountPolicy()throws{
    enum TestError: Error { case failed(Int) }
    func check(_ value:Bool,_ line:Int = #line)throws{if !value{throw TestError.failed(line)}}
    let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {try? FileManager.default.removeItem(at:root)}
    let file=root.appendingPathComponent("state.json")
    func device(_ id:String,_ ip:String,_ user:Int=1,_ tagged:Bool=false)->[String:Any]{
        ["ID":id,"UserID":user,"Online":true,"TailscaleIPs":[ip],"HostName":"Duplicate",
         "Tags":tagged ? ["tag:service"]:[]]
    }
    let data=try JSONSerialization.data(withJSONObject:[
        "BackendState":"Running","Self":device("mac","100.64.0.1"),
        "CurrentTailnet":["StableID":"net"],
        "User":["1":["LoginName":"me@example.test"]],
        "Peer":["a":device("mobile","100.64.0.2"),"b":device("shared","100.64.0.3",2),
                "c":device("tagged","100.64.0.4",1,true),"d":device("pc","100.64.0.5")]
    ])
    let net=try KiwyNetwork(data:data)
    let phone=net.peers.first{$0.id=="mobile"}!
    let other=net.peers.first{$0.id=="pc"}!
    try check(net.viewer(local:false,ip:phone.ips[0],identity:net.login)?.id=="mobile")
    try check(net.viewer(local:false,ip:phone.ips[0],identity:"other@example.test")==nil)
    for ip in ["100.64.0.3","100.64.0.4","100.64.0.6"]{
        try check(net.viewer(local:false,ip:ip,identity:net.login)==nil)
    }
    var db=KiwyAccounts(file:file)
    let now=Date()
    func request(_ action:String,_ current:KiwyAccounts.Session?=nil,_ device:KiwyNetwork.Device?=nil,_ payload:[String:Any]=[:])throws->HostResponse{
        try db.handle(action:action,local:device==nil,net:net,device:device ?? net.host,current:current,
                      payload:payload,browser:"Test",remoteURL:nil,now:now)
    }
    try check(try request("login",nil,phone).status==403)
    let ownerCookie=try request("login").headers["set-cookie"]!
    let owner=db.current(ownerCookie,local:true,net:net,device:net.host)!
    for id in ["shared","tagged"]{try check(try request("allow",owner,nil,["id":id,"enabled":true]).status==403)}
    for device in [phone,other]{try check(try request("allow",owner,nil,["id":device.id,"enabled":true]).status==200)}
    let cookie=try request("login",nil,phone,["remember":true]).headers["set-cookie"]!
    try check(cookie.contains("HttpOnly") && cookie.contains("Secure") && cookie.contains("Max-Age=2592000"))
    let login=db.current(cookie,local:false,net:net,device:phone)!
    try check(try request("allow",login,phone,["id":"pc","enabled":false]).status==403)
    _=try request("favorite",login,phone,["id":"shared","enabled":true])
    let secret=String(cookie.split(separator:";")[0].dropFirst("__Host-kiwy=".count))
    try check(!(try String(contentsOf:file,encoding:.utf8)).contains(secret))
    db=KiwyAccounts(file:file)
    try check(db.current(ownerCookie,local:true,net:net,device:net.host)==nil)
    try check(db.current(cookie,local:false,net:net,device:phone)?.id==login.id)
    try check(db.current(cookie,local:false,net:net,device:other)==nil)
    try check(db.current(cookie,local:false,net:net,device:phone,now:now.addingTimeInterval(30*86400))==nil)
    let result=try JSONSerialization.jsonObject(with:request("me",login,phone).body) as! [String:Any]
    let rows=result["devices"] as! [[String:Any]]
    try check(rows.filter{$0["favorite"] as? Bool==true}.map{$0["id"] as! String}==["shared"])
    let nextCookie=try request("login").headers["set-cookie"]!
    let next=db.current(nextCookie,local:true,net:net,device:net.host)!
    _=try request("allow",next,nil,["id":"mobile","enabled":false])
    try check(!db.validIDs().contains(login.id))
    try check(db.current(cookie,local:false,net:net,device:phone)==nil)
}
