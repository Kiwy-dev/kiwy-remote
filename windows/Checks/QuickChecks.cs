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
    public static void Validate(){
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
        var alice=new QuickCall(a,new QuickPeer(b.Number,"B","windows",""),rid,true);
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
        b.Dispose();alice.Established();bob.Established();
        Check(alice.Opened && bob.Opened);
        Console.WriteLine("Windows WSS local fixtures: identity, reject, redial, accept, offer/answer and signaling loss after exchange passed");
    }
}
