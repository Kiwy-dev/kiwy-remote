using System.IO;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace KiwyRemote;

// Releases share a repository with other platforms. A preview can carry a
// windows-vX.Y.Z tag, so select by version and the exact Windows asset.
internal sealed record WindowsUpdate(Version Version,string Url,string Digest)
{
    const string Installer="KiwyRemote-Setup-x64.exe";
    static string? Text(JsonElement element,string key)=>
        element.TryGetProperty(key,out var value) && value.ValueKind==JsonValueKind.String ? value.GetString() : null;

    internal static WindowsUpdate? Latest(JsonElement releases,Version installed){
        WindowsUpdate? latest=null;
        foreach(var release in releases.EnumerateArray()){
            if(release.TryGetProperty("draft",out var draft) && draft.ValueKind!=JsonValueKind.False)continue;
            string tag=Text(release,"tag_name")??"";
            var match=Regex.Match(tag,@"\A(?:windows-)?v([0-9]+\.[0-9]+\.[0-9]+)(?:-preview\.[0-9]+)?\z");
            if(!match.Success || !Version.TryParse(match.Groups[1].Value,out var version) ||
               version<=installed || latest!=null && version<=latest.Version)continue;
            if(!release.TryGetProperty("assets",out var assets) || assets.ValueKind!=JsonValueKind.Array)continue;
            foreach(var asset in assets.EnumerateArray()){
                if(Text(asset,"name")!=Installer)continue;
                string url=$"https://github.com/Kiwy-dev/kiwy-remote/releases/download/{tag}/{Installer}";
                string digest=Text(asset,"digest")??"";
                if(Text(asset,"browser_download_url")!=url || !Regex.IsMatch(digest,@"\Asha256:[0-9a-fA-F]{64}\z"))
                    throw new InvalidDataException();
                latest=new WindowsUpdate(version,url,digest);
                break;
            }
        }
        return latest;
    }
    internal static async Task<bool> Verified(string file,string digest,CancellationToken token){
        if(!File.Exists(file))return false;
        await using var stream=File.OpenRead(file);
        var hash=await SHA256.HashDataAsync(stream,token);
        return string.Equals("sha256:"+Convert.ToHexString(hash),digest,StringComparison.OrdinalIgnoreCase);
    }
}
