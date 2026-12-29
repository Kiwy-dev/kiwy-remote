using KiwyRemote;

using System.Text.Json;
using System.Security.Cryptography;

const string setup="KiwyRemote-Setup-x64.exe";
var bytes="Kiwy installer fixture"u8.ToArray();
string hash="sha256:"+Convert.ToHexStringLower(SHA256.HashData(bytes));
object Release(string tag,bool draft=false,string asset=setup,string? digest=null,string? url=null)=>new{
    tag_name=tag,draft,prerelease=true,assets=new[]{new{
        name=asset,digest=digest??hash,
        browser_download_url=url??$"https://github.com/Kiwy-dev/kiwy-remote/releases/download/{tag}/{asset}"
    }}
};
var feed=JsonSerializer.SerializeToElement(new[]{Release("windows-v0.8.0"),Release("android-v2.1.0"),
    Release("windows-v0.9.0",draft:true),Release("windows-v0.8.1"),Release("windows-v1.0.0",asset:"Portable.zip")});
var update=WindowsUpdate.Latest(feed,new Version(0,6,0,0));
if(update?.Version!=new Version(0,8,1) || update.Digest!=hash ||
   !update.Url.EndsWith("/windows-v0.8.1/KiwyRemote-Setup-x64.exe") ||
   WindowsUpdate.Latest(feed,new Version(0,8,1,0))!=null)throw new Exception("Windows update selection");
foreach(var invalid in new[]{Release("windows-v0.8.1",digest:"sha256:bad"),
    Release("windows-v0.8.1",url:"https://example.org/KiwyRemote-Setup-x64.exe")}){
    try{WindowsUpdate.Latest(JsonSerializer.SerializeToElement(new[]{invalid}),new Version(0,6,0));
        throw new Exception("Unexpected Windows installer accepted");}
    catch(InvalidDataException){}
}
string fixture=Path.GetTempFileName();
try{
    await File.WriteAllBytesAsync(fixture,bytes);
    if(!await WindowsUpdate.Verified(fixture,hash,default))throw new Exception("Installer digest");
    await File.AppendAllTextAsync(fixture,"changed");
    if(await WindowsUpdate.Verified(fixture,hash,default))throw new Exception("Changed installer accepted");
}finally{File.Delete(fixture);}
Console.WriteLine("Windows 0.6.0 to 0.8.1 update tag, installer URL, digest and tamper checks passed");

var origin=AddressPolicy.Parse("desktop.example.ts.net");
if(origin.AbsoluteUri!="https://desktop.example.ts.net:7443/")throw new Exception();
foreach(var path in new[]{"","/","/equipos","/conectar"}){
    if(AddressPolicy.Parse("https://desktop.example.ts.net:7443"+path)!=origin)throw new Exception();
}
foreach(var invalid in new[]{"desktop","http://desktop.example.ts.net","file:///example","https://name@desktop.example.ts.net",
    "desktop.example.ts.net:443","desktop.example.ts.net?test=1","desktop.example.ts.net#x","desktop.example.ts.net.example.org","localhost"}){
    try{AddressPolicy.Parse(invalid);throw new Exception("Untrusted address accepted");}catch(FormatException){}
}
if(AddressPolicy.SameHost(origin,"https://other.example.ts.net:7443/") ||
   AddressPolicy.SameHost(origin,"http://desktop.example.ts.net:7443/") ||
   !AddressPolicy.SameHost(origin,origin+"conectar")) throw new Exception("Navigation policy");
Console.WriteLine("Windows private address checks passed");
long now=1900000000;
var trusted=Grant.Create("pc","phone","POCO",true,now);
var once=Grant.Create("pc","mac","Mac",false,now);
var folder=once with{FilesOnly=true};
if((trusted with{FilesOnly=true}).Valid("pc",now) || new Recovery("pc",[folder]).Schedule(0,now)!=0 ||
   folder.Remember || !folder.Line.StartsWith("mac files ") || !folder.Valid("pc",now))throw new Exception("Folder scope");
if(!trusted.Remember || once.Remember || trusted.Generation==Grant.Create("pc","phone","POCO",true,now).Generation)
    throw new Exception("Grant lifetime or reuse");
if(trusted.Valid("other",now) || trusted.Valid("pc",now+30*86400) ||
   once.Valid("pc",now+86400) || (trusted with{Node="phone\nother"}).Valid("pc",now) ||
   (trusted with{Generation="../test"}).Valid("pc",now))throw new Exception("Invalid grant accepted");
if(Grant.Select([trusted,once,trusted],"pc",["mac","phone"],now).Length!=2 ||
   Grant.Select([trusted,once],"pc",["mac"],now).Single()!=once ||
   Grant.Select([trusted,once],"other",["mac","phone"],now).Any())throw new Exception("Grant isolation");
Console.WriteLine("Grant isolation, expiry and revocation checks passed");

if(!AddressPolicy.TryWindow(origin,origin+"display/DISPLAY1",out var local,out var display) ||
   local!=origin || display?.AbsolutePath!="/display/DISPLAY1" ||
   !AddressPolicy.TryWindow(origin,"https://mac.example.ts.net:7443/",out var remote,out display) ||
   remote.IdnHost!="mac.example.ts.net" || display!=null)throw new Exception("Valid window rejected");
foreach(string bad in new[]{"https://mac.example.ts.net:7443/display/1",origin+"display/../other",
    origin+"display/abc%2f123",origin+"display/1#secret","https://example.org:7443/","file:///abc","about:blank"})
    if(AddressPolicy.TryWindow(origin,bad,out _,out _))throw new Exception("Invalid window accepted");
Console.WriteLine("Viewer destinations passed");

var retry=new Recovery("pc",[trusted,once]);
var changed=trusted with{Generation=Guid.NewGuid().ToString("N")};
if(retry.Eligible([trusted,once],"pc",["phone","mac"],now).Single()!=trusted ||
   retry.Eligible([changed],"pc",["phone"],now).Any() || retry.Eligible([trusted],"other",["phone"],now).Any() ||
   retry.Eligible([trusted],"pc",[],now).Any() || retry.Eligible([trusted],"pc",["phone"],trusted.Until).Any() ||
   new Recovery("pc",[once]).Schedule(0,now)!=0)throw new Exception("Unapproved recovery");
foreach(int delay in new[]{2,4,8,16,30,60,0})
    if(retry.Schedule(1000,now)!=delay || (delay!=0 && retry.NextTick!=1000+delay*1000))
        throw new Exception("Unexpected retry schedule");
Console.WriteLine("Bounded recovery and grant revalidation passed");

await PairingChecks.Run();
DirectIPv4Checks.Run();
await DirectChecks.Run();
await StreamChecks.Run();
QuickChecks.Validate();
if(args is ["--quick-loopback",var portText,var certificate])
    await QuickChecks.Loopback(int.Parse(portText),certificate);
if(args.Contains("--local-pairing"))await PairingIntegration.Run();

if(DeviceInbox.FolderName("Mac_a1-Z")!="Equipo-~Mac_a1-~Z" ||
   DeviceInbox.FolderName("Mac").Equals(DeviceInbox.FolderName("mac"),StringComparison.OrdinalIgnoreCase))
    throw new Exception("Inconsistent inbox name");
foreach(string invalid in new[]{"~Mac","../bad","C:", "","mac/dir",new string('a',97)})
    try{DeviceInbox.FolderName(invalid);throw new Exception("Invalid inbox path");}catch(FormatException){}
var scratch=Directory.CreateTempSubdirectory("kiwy-inbox-");
try{
    if(DeviceInbox.List(scratch.FullName).Length!=0)throw new Exception("Unexpected inbox");
    var root=scratch.CreateSubdirectory(DeviceInbox.RootName);
    root.CreateSubdirectory(DeviceInbox.FolderName("Mac"));
    root.CreateSubdirectory(DeviceInbox.FolderName("mac"));
    root.CreateSubdirectory("Previously saved");
    if(DeviceInbox.List(scratch.FullName).Length!=2)throw new Exception("Missing device folder");
}finally{scratch.Delete(true);}
Console.WriteLine("Device folder mapping and inbox listing passed");

InputChecks.Run();
