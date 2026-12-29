using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace KiwyRemote;

// This client has no dependency on WebView, saved hosts or Tailscale permissions.
internal sealed class PairingClient : IDisposable
{
    readonly HttpClient http;
    string? token;
    public Uri Origin { get; }
    public sealed record Invitation(string Code, string Link);
    public sealed record Ice(string urls,string? username=null,string? credential=null);
    public sealed record Room(string Status,string Peer,string Check,long Expires,string Platform,
                              bool Control,string Sdp,Ice[] Servers);
    static Ice[] ParseIce(JsonElement data){
        if(!data.TryGetProperty("ice",out var list))return [];
        if(list.ValueKind!=JsonValueKind.Array || list.GetArrayLength()>6)throw new JsonException();
        var servers=new List<Ice>();
        foreach(var item in list.EnumerateArray()){
            string url=Field(item,"url");
            if(url.Length>320 || !Matches(url,@"\A(?:stun|turn|turns):[a-zA-Z0-9.-]+(?::[0-9]{1,5})?(?:\?transport=(?:udp|tcp))?\z"))
                throw new JsonException();
            if(url.StartsWith("stun:",StringComparison.Ordinal))servers.Add(new Ice(url));
            else{
                string user=Field(item,"username"),key=Field(item,"credential");
                if(user.Length is <1 or >512 || key.Length is <1 or >512)throw new JsonException();
                servers.Add(new Ice(url,user,key));
            }
        }
        return servers.ToArray();
    }

    static bool Matches(string s,string pattern) =>
        Regex.IsMatch(s,pattern,RegexOptions.CultureInvariant,TimeSpan.FromMilliseconds(150));
    static bool IsCode(string s)=>Matches(s,@"\A[0-9]{12}\z");
    static bool IsInvitation(string s)=>Matches(s,@"\A[A-Za-z0-9_-]{32}\z");

    public static Uri ParseOrigin(string input)
    {
        string raw=input.Trim();
        if(raw.Length>300 || !Matches(raw,@"\Ahttps://[A-Za-z0-9.-]+(?::[0-9]{1,5})?/?\z") ||
           !Uri.TryCreate(raw,UriKind.Absolute,out var uri) || uri.HostNameType!=UriHostNameType.Dns ||
           !uri.Host.Contains('.') || uri.Host.EndsWith('.') || uri.Port<1 ||
           uri.Host.Split('.').Any(label=>label.Length is <1 or >63 || label.StartsWith('-') || label.EndsWith('-')))
            throw new FormatException("Usa el dominio HTTPS del servidor, sin rutas, códigos ni parámetros.");
        return uri;
    }
    public static string ParseCode(Uri origin,string input)
    {
        string code=input.Trim();
        if(code.StartsWith("https://",StringComparison.Ordinal)){
            int fragment=code.IndexOf("#kiwy=",StringComparison.Ordinal);
            if(fragment<0 || ParseOrigin(code[..fragment])!=origin)
                throw new FormatException("El enlace debe corresponder al mismo servidor de vinculación.");
            code=code[(fragment+6)..];
        }
        if(!IsCode(code) && !IsInvitation(code))
            throw new FormatException("Introduce el código de 12 dígitos o la invitación completa.");
        return code;
    }
    public PairingClient(string server,HttpMessageHandler? handler=null)
    {
        Origin=ParseOrigin(server);
        http=new HttpClient(handler ?? new HttpClientHandler{AllowAutoRedirect=false,UseCookies=false}){
            BaseAddress=Origin,Timeout=TimeSpan.FromSeconds(8),MaxResponseContentBufferSize=98304
        };
    }

    static string Field(JsonElement data,string key)=>
        data.TryGetProperty(key,out var value) && value.ValueKind==JsonValueKind.String ? value.GetString()! : "";
    async Task<JsonElement> Post(string path,object body,bool authenticated,CancellationToken ct)
    {
        using var req=new HttpRequestMessage(HttpMethod.Post,"v1/"+path){Content=JsonContent.Create(body)};
        if(authenticated)req.Headers.Authorization=new AuthenticationHeaderValue("Bearer",token ?? throw new InvalidOperationException());
        using var response=await http.SendAsync(req,ct).ConfigureAwait(false);
        if(!response.IsSuccessStatusCode){
            string error=response.StatusCode switch{
                HttpStatusCode.Gone or HttpStatusCode.NotFound or HttpStatusCode.Unauthorized=>"La sala venció, se cerró o el código no es válido.",
                HttpStatusCode.TooManyRequests=>"Hay demasiados intentos. Espera un momento y vuelve a intentarlo.",
                _=>"El servidor rechazó la solicitud. Verifica el servidor y el código."
            };
            throw new HttpRequestException(error,null,response.StatusCode);
        }
        if(path=="close" || path=="approve")return default;
        var json=await response.Content.ReadFromJsonAsync<JsonElement>(cancellationToken:ct).ConfigureAwait(false);
        if(json.ValueKind!=JsonValueKind.Object)throw new JsonException();
        return json;
    }
    public async Task<Invitation?> Begin(string name,string? code,CancellationToken ct)
    {
        if(token!=null)throw new InvalidOperationException();
        name=name.Trim();
        if(name.Length is <1 or >40 || name.Any(char.IsControl))
            throw new FormatException("Elige un alias de 1 a 40 caracteres.");
        var data=code==null ? await Post("rooms",new{name,platform="windows",control=true},false,ct).ConfigureAwait(false) :
            await Post("join",new{name,platform="windows",control=true,code=ParseCode(Origin,code)},false,ct).ConfigureAwait(false);
        string bearer=Field(data,"token");
        if(bearer.Length is <1 or >2048 || !Matches(bearer,@"\A[A-Za-z0-9._~+/-]+=*\z"))throw new JsonException();
        token=bearer;
        if(code!=null)return null;
        string digits=Field(data,"code"),invite=Field(data,"invite");
        if(!IsCode(digits) || !IsInvitation(invite))throw new JsonException();
        return new Invitation(digits,Origin.AbsoluteUri+"#kiwy="+invite);
    }
    internal static bool ValidVideo(string sdp){
        if(sdp.Length>65536 || sdp.Contains('\0') || !sdp.StartsWith("v=0",StringComparison.Ordinal))return false;
        int video=0,application=0;
        foreach(string line in sdp.Split(new[]{'\r','\n'},StringSplitOptions.RemoveEmptyEntries)){
            if(!line.StartsWith("m=",StringComparison.Ordinal))continue;
            if(line.StartsWith("m=video ",StringComparison.Ordinal))video++;
            else if(line.StartsWith("m=application ",StringComparison.Ordinal) && line.Contains("SCTP"))application++;
            else return false;
        }
        return video==1 && application<=1;
    }
    public async Task<Room> State(CancellationToken ct,bool received=false)
    {
        var data=await Post("state",new{received},true,ct).ConfigureAwait(false);
        string status=Field(data,"status"),check=Field(data,"check"),name=Field(data,"peer");
        if(status is not ("waiting" or "verify" or "ready") ||
           status!="waiting" && !Matches(check,@"\A[0-9]{6}\z") ||
           name.Length>100 || name.Any(char.IsControl) ||
           !data.TryGetProperty("expires",out var t) || !t.TryGetInt64(out long expires) ||
           expires<=DateTimeOffset.UtcNow.ToUnixTimeSeconds() || expires>253402300799)throw new JsonException();
        bool control=data.TryGetProperty("peerControl",out var capability) && capability.ValueKind==JsonValueKind.True;
        string sdp=Field(data,"sdp");
        if(sdp.Length>0 && (status!="ready" || !ValidVideo(sdp)))throw new JsonException();
        return new Room(status,name,check,expires,Field(data,"peerPlatform"),control,sdp,ParseIce(data));
    }
    public async Task Signal(bool host,string sdp,CancellationToken ct){
        if(!ValidVideo(sdp))throw new JsonException();
        var data=await Post("signal",new{type=host?"offer":"answer",sdp},true,ct).ConfigureAwait(false);
        if(!data.TryGetProperty("ok",out var ok) || ok.ValueKind!=JsonValueKind.True)throw new JsonException();
    }
    public Task Approve(CancellationToken ct)=>Post("approve",new{},true,ct);
    public async Task Close(){
        if(token==null)return;
        using var cts=new CancellationTokenSource(TimeSpan.FromSeconds(2));
        try{await Post("close",new{},true,cts.Token).ConfigureAwait(false);}
        finally{token=null;}
    }
    public void Dispose(){token=null;http.Dispose();}
}
