using KiwyRemote;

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
if(folder.Remember || !folder.Line.StartsWith("mac files ") || !folder.Valid("pc",now))throw new Exception("Folder scope");
if(!trusted.Remember || once.Remember || trusted.Generation==Grant.Create("pc","phone","POCO",true,now).Generation)
    throw new Exception("Grant lifetime or reuse");
if(trusted.Valid("other",now) || trusted.Valid("pc",now+30*86400) ||
   once.Valid("pc",now+86400) || (trusted with{Node="phone\nother"}).Valid("pc",now) ||
   (trusted with{Generation="../test"}).Valid("pc",now))throw new Exception("Invalid grant accepted");
if(Grant.Select([trusted,once,trusted],"pc",["mac","phone"],now).Length!=2 ||
   Grant.Select([trusted,once],"pc",["mac"],now).Single()!=once ||
   Grant.Select([trusted,once],"other",["mac","phone"],now).Any())throw new Exception("Grant isolation");
Console.WriteLine("Grant isolation, expiry and revocation checks passed");
