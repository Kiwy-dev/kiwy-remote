import Foundation

@main enum MacReleaseChecks {
    static func main() throws {
        func item(_ tag:String, digest:String? = "sha256:" + String(repeating:"ab", count:32),
                  asset:String = MacRelease.asset, draft:Bool=false, state:String="uploaded",
                  origin:String="https://github.com/Kiwy-dev/kiwy-remote") -> [String:Any] {
            ["tag_name":tag, "draft":draft, "prerelease":true, "html_url":origin+"/releases/tag/"+tag,
             "assets":[["name":asset, "state":state, "digest":digest as Any]]]
        }
        let invalid = [item("v9.9.9"), item("macos-v1.0.0",draft:true), item("macos-v2.0.0",digest:nil),
                       item("macos-v3.0.0",digest:"sha256:00"), item("macos-v4.0.0",asset:"other.dmg"),
                       item("macos-v5.0.0",state:"open"), item("macos-v6.0.0",origin:"https://example.com"),
                       item("macos-v7.0.0/other"), item("macos-v8.0.0",digest:"sha256:"+String(repeating:"x",count:64))]
        let rejected = try MacRelease.parse(JSONSerialization.data(withJSONObject:invalid))
        precondition(rejected.latest == nil)
        let fixture = invalid + [item("macos-v0.8.1"),item("macos-v0.10.0"),item("macos-v0.9.9")]
        let result = try MacRelease.parse(JSONSerialization.data(withJSONObject:fixture))
        let latest = result.latest!
        precondition(result.count == fixture.count && latest.version == "0.10.0" && latest.preview)
        precondition(latest.page.absoluteString == "https://github.com/Kiwy-dev/kiwy-remote/releases/tag/macos-v0.10.0")
        let newer = try latest.newer(than:"0.8.1"), same = try latest.newer(than:"0.10.0"), older = try latest.newer(than:"1.0.0")
        precondition(newer && !same && !older && (try? latest.newer(than:"unknown")) == nil)
        precondition((try? MacRelease.parse(Data("{}".utf8))) == nil)
        print("Kiwy macOS release fixtures passed")
    }
}
