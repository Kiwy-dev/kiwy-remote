using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using KiwyRemote;

internal static class PairingChecks
{
    const string Server="https://pair.example.org:9443/";
    const string Code="012345678901";
    const string Invite="ABCD_123ABCD-123ABCD_123ABCD-123";
    sealed class Fake : HttpMessageHandler
    {
        public readonly List<string> Paths=[];
        public bool InvalidCheck;
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request,CancellationToken ct){
            if(request.Method!=HttpMethod.Post || !request.RequestUri!.AbsoluteUri.StartsWith(Server+"v1/"))
                throw new Exception("Unexpected destination");
            string path=request.RequestUri.AbsolutePath.Split('/').Last();
            Paths.Add(path);
            bool auth=path is not ("join" or "rooms");
            var body=await request.Content!.ReadFromJsonAsync<JsonElement>(cancellationToken:ct);
            if(request.Headers.Authorization?.ToString()!=(auth?"Bearer test-only":null) ||
               (auth && path!="state" && body.EnumerateObject().Any()) ||
               (path=="state" && body.GetProperty("received").GetBoolean()) ||
               (!auth && (body.GetProperty("name").GetString()!="Alias" || body.GetProperty("platform").GetString()!="windows" || !body.GetProperty("control").GetBoolean())))
                throw new Exception("Invalid request");
            if(path=="join" && body.GetProperty("code").GetString()!=Invite)throw new Exception("Invalid invite");
            long expires=DateTimeOffset.UtcNow.ToUnixTimeSeconds()+300;
            object result=path switch{
                "rooms"=>new{id="abc",token="test-only",code=Code,invite=Invite,expires},
                "join"=>new{id="abc",token="test-only"},
                "state"=>new{status="verify",peer="Invitado",peerPlatform="android",check=InvalidCheck?"bad":"012345",expires},
                "approve" or "close"=>new{ok=true},
                _=>throw new Exception("Unexpected route")
            };
            return new HttpResponseMessage(HttpStatusCode.OK){Content=JsonContent.Create(result)};
        }
    }

    public static async Task Run(){
        var origin=PairingClient.ParseOrigin(Server);
        foreach(var bad in new[]{"http://pair.example.org","https://pair.example.org/path","https://user@pair.example.org",
            "https://pair.example.org?param","https://pair.example.org/#kiwy="+Invite,"https://pair.example.org:0"})
            try{PairingClient.ParseOrigin(bad);throw new Exception("Invalid server accepted");}catch(FormatException){}
        foreach(var bad in new[]{"123456","１２３４５６７８９０１２","https://other.example.org/#kiwy="+Code,
            Server+"#kiwy="+Invite+"!",Server+"#kiwy="+Code+"?extra"})
            try{PairingClient.ParseCode(origin,bad);throw new Exception("Invalid code accepted");}catch(FormatException){}
        if(PairingClient.ParseCode(origin,Code)!=Code)throw new Exception("Lost leading zero");
        var host=new Fake();
        using var a=new PairingClient(Server,host);
        var invitation=await a.Begin("Alias",null,default);
        if(invitation?.Code!=Code || invitation.Link!=Server+"#kiwy="+Invite)throw new Exception("Invalid invitation");
        var guest=new Fake();
        using var b=new PairingClient(Server,guest);
        await b.Begin("Alias",invitation.Link,default);
        if((await b.State(default)).Check!="012345")throw new Exception("Invalid verification");
        guest.InvalidCheck=true;
        try{await b.State(default);throw new Exception("Invalid challenge accepted");}catch(JsonException){}
        await a.Approve(default);
        await a.Close();
        await b.Close();
        if(!host.Paths.SequenceEqual(["rooms","approve","close"]) ||
           !guest.Paths.SequenceEqual(["join","state","state","close"]))throw new Exception("Unexpected sequence");
        Console.WriteLine("Native pairing protocol, validation and close passed (mock HTTP)");
    }
}
