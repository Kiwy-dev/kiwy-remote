using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.Json;
using static KiwyRemote.QuickProtocol;

namespace KiwyRemote;

// This overload only exists in Checks. It uses one local test certificate at
// the supplied loopback port, never changes trust stores or follows redirects.
internal sealed partial class QuickClient
{
    internal QuickClient(int port,string pem):this(new Uri($"https://127.0.0.1:{port}")){
        using var fixture=X509Certificate2.CreateFromPem(File.ReadAllText(pem));
        var pin=fixture.GetCertHash(HashAlgorithmName.SHA256);
        http.Dispose();
        http=new HttpMessageInvoker(new SocketsHttpHandler{
            AllowAutoRedirect=false,UseCookies=false,UseProxy=false,
            SslOptions=new(){RemoteCertificateValidationCallback=(_,cert,_,_)=>cert!=null &&
                CryptographicOperations.FixedTimeEquals(pin,cert.GetCertHash(HashAlgorithmName.SHA256))}
        });
    }
}

internal static class QuickChecks
{
    static void Check(bool condition){if(!condition)throw new InvalidDataException("Quick protocol mismatch");}
    static void TrustedCalls(){
        const string service="https://one.example";
        string peerTag=Tag(new string('a',64)),localTag=Tag(new string('b',64));
        // Full tag checks must also catch changes that leave the 12-digit number unchanged.
        string changedPeer=peerTag[..12]+new string('0',52),changedLocal=localTag[..12]+new string('1',52);
        string local=FromTag(localTag);
        var remote=new QuickPeer(FromTag(peerTag),"Sample","windows",peerTag);
        var entries=new List<RecentDevice>();
        var background=new QuickBackground(service,localTag,"Equipo local");
        Check(background.Matches(service,localTag));
        Check(!background.Matches("https://two.example",localTag) && !background.Matches(service,changedLocal));
        var profiles=QuickBackground.Update([],service,background);
        var other=new QuickBackground("https://two.example",changedLocal,"Otra PC");
        profiles=QuickBackground.Update(profiles,other.Origin,other);
        Check(profiles.Single(p=>p.Resume)==other && profiles.Single(p=>p.Origin==service).Resume==false);
        profiles=QuickBackground.Update(profiles,other.Origin,null);
        Check(profiles.Count==1 && !profiles.Any(p=>p.Resume));
        Check(!QuickBackground.CanAccept(false,false,true) && QuickBackground.CanAccept(true,false,true));
        Check(!QuickBackground.CanAccept(false,true,false) && !QuickBackground.CanAccept(true,true,false));
        IncomingDecision Background(bool optedIn,bool interactive)=>RecentDevices.Decide(entries,service,remote,local,localTag,
            QuickBackground.CanAccept(false,optedIn,interactive));
        Check(Background(true,true)==IncomingDecision.Ask);
        IncomingDecision Decide()=>RecentDevices.Decide(entries,service,remote,local,localTag,true);
        Check(Decide()==IncomingDecision.Ask);
        var first=RecentDevices.Record(entries,true,service,remote,10);
        try{first.Authorize(service,local,localTag);throw new Exception("Unsaved device trusted");}catch(InvalidOperationException){}
        entries[0]=first.SetFavorite(true);
        Check(Decide()==IncomingDecision.Ask);
        Check(Background(true,true)==IncomingDecision.Ask);
        var old=JsonSerializer.SerializeToElement(entries[0]);
        var fields=old.EnumerateObject().Where(p=>p.Name!="Permission").ToDictionary(p=>p.Name,p=>p.Value);
        entries[0]=JsonSerializer.Deserialize<RecentDevice>(JsonSerializer.Serialize(fields))!;
        Check(Decide()==IncomingDecision.Ask);
        entries[0]=entries[0].Authorize(service,local,localTag);
        Check(Decide()==IncomingDecision.Accept);
        Check(Background(true,true)==IncomingDecision.Accept);
        Check(Background(true,false)==IncomingDecision.Ask && Background(false,true)==IncomingDecision.Ask);
        Console.WriteLine("Background listener opt-in, per-server identity, lock, no silent fallback and consent checks passed");
        Check(RecentDevices.List(entries,true,"",true,true).Single()==entries[0]);
        var saved=RecentDevices.Record(entries,false,service,remote with{Name="New name"},12);
        Check(Decide()==IncomingDecision.Accept);
        Check(RecentDevices.Decide(entries,service,remote,local,localTag,false)==IncomingDecision.Ask);
        Check(RecentDevices.Decide(entries,"https://two.example",remote,local,localTag,true)==IncomingDecision.Ask);
        Check(RecentDevices.Decide(entries,service,remote with{Tag=changedPeer},local,localTag,true)==IncomingDecision.Reject);
        Check(RecentDevices.Decide(entries,service,remote,local,changedLocal,true)==IncomingDecision.Reject);
        Check(RecentDevices.Decide(entries,service,remote,"000000000000",localTag,true)==IncomingDecision.Reject);
        entries[0]=saved with{Permission=null};Check(Decide()==IncomingDecision.Ask);
        entries[0]=saved.SetFavorite(false).SetFavorite(true);Check(Decide()==IncomingDecision.Ask);
        entries.Clear();Check(Decide()==IncomingDecision.Ask);
        Console.WriteLine("Receiver trust: legacy opt-out, exact identity pair, origin, foreground, revocation and forget passed");
    }
    public static void Validate(){
        TrustedCalls();
        Check(Number("0123 4567 8901")=="012345678901" && FromTag(new string('0',64))=="000000000000");
        foreach(string invalid in new[]{"12345678901","１２３４５６７８９０１２","1234 5678 ab12"})
            try{Number(invalid);throw new Exception();}catch(FormatException){}
        string tag=Tag(new string('3',64));
        var peer=new QuickPeer(FromTag(tag),"Sample","windows",tag);
        var contacts=new List<RecentDevice>();
        var first=RecentDevices.Record(contacts,false,"https://one.example",peer,10);
        contacts[0]=first with{Favorite=true,Alias="Local"};
        var second=RecentDevices.Record(contacts,true,"https://one.example",peer,20);
        Check(second.Favorite && second.Alias=="Local" && second.Count==2 && second.Id==first.Id);
        Check(!Match(contacts,"https://one.example",peer with{Tag=Tag(new string('9',64))}));
        Check(Match(contacts,"https://two.example",peer with{Tag=Tag(new string('9',64))}));
        for(int i=0;i<70;i++)RecentDevices.Record(contacts,false,"",null,i);
        Check(contacts.Count==RecentDevices.Capacity && contacts.Contains(second) && contacts[0].Number=="");
        var recent=RecentDevices.List(contacts,false,"not a match",true,true).ToArray();
        Check(recent.Length==5 && recent[0].LastSeen==69 && recent[4].LastSeen==65 && recent.All(d=>!d.Reconnectable));
        Check(RecentDevices.List(contacts,true,"",true,false).Single()==second);
        Check(!RecentDevices.List(contacts,true,"",false,true).Any());
        Check(RecentDevices.List(contacts,true," samPLE ",false,false).Single()==second);
        Check(RecentDevices.List(contacts,true,"local",false,false).Single()==second);
        Check(RecentDevices.List(contacts,true,RecentDevice.Grouped(peer.Number),false,false).Single()==second);
        Check(RecentDevices.List(contacts,true,"",false,false).First()==second);
        Check(!RecentDevices.List(contacts,true,"-",false,false).Any());
        Console.WriteLine("Home recent records, QR redial exclusion, directory search, saved and auto-accept filters passed");
        Console.WriteLine("Quick numbers, origin isolation, tag mismatch, favorites and capped anonymous history passed");
    }
    public static async Task Loopback(int port,string certificate){
        using var timeout=new CancellationTokenSource(TimeSpan.FromSeconds(20));
        using var a=new QuickClient(port,certificate);
        using var b=new QuickClient(port,certificate);
        static string Key()=>Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(32));
        await a.Connect(Key(),"PC de prueba");
        await b.Connect(Key(),"Visor de prueba");
        async Task<JsonElement> Expect(QuickClient client,string type){
            var data=await client.Receive(timeout.Token);
            Check(Field(data,"t")==type);return data;
        }
        async Task<string> Ring(){
            await b.Send(new{t="call",id=a.Number});
            var ring=await Expect(a,"ring");
            var calling=await Expect(b,"calling");
            Check(Peer(ring.GetProperty("peer")).Number==b.Number && Peer(calling.GetProperty("peer")).Number==a.Number);
            Check(Field(ring,"rid")==Field(calling,"rid"));return Field(ring,"rid");
        }
        var rid=await Ring();await a.Send(new{t="reject",rid});
        await Expect(a,"end");Check(Field(await Expect(b,"end"),"reason")=="rejected");
        rid=await Ring();await a.Send(new{t="accept",rid});
        await Expect(a,"accepted");await Expect(b,"accepted");
        var remote=new QuickPeer(b.Number,"B","windows",b.LocalTag);
        var alice=new QuickCall(a,remote,rid,true);
        var bob=new QuickCall(b,new QuickPeer(a.Number,"A","windows",""),rid,false);
        var expires=DateTimeOffset.UtcNow.ToUnixTimeSeconds()+240;
        var offer=$"K1O.{expires}.fixture";
        var digest=Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(offer)));
        var reply=$"K1A.{expires}.{digest}.test";
        await alice.Local(offer);
        bob.Remote("offer",Field(await Expect(b,"offer"),"code"));Check(bob.Take()==offer);
        await bob.Local(reply);
        alice.Remote("answer",Field(await Expect(a,"answer"),"code"));Check(alice.Take()==reply);
        Check(alice.Exchanged && bob.Exchanged);
        var recent=new List<RecentDevice>();
        var device=RecentDevices.Record(recent,true,a.Origin,remote,10);
        recent[0]=device.SetFavorite(true).Authorize(a.Origin,a.Number,a.LocalTag);
        var authorized=new QuickCall(a,remote,rid,true,device.Id);
        Check(authorized.StillAuthorized(recent));
        recent[0]=recent[0] with{Permission=null};
        Check(!authorized.StillAuthorized(recent));
        b.Dispose();alice.Established();bob.Established();
        Check(alice.Opened && bob.Opened);
        Console.WriteLine("Windows WSS local fixtures: identity, reject, redial, accept, offer/answer and signaling loss after exchange passed");
    }
}
