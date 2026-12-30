using System.Globalization;
using System.IO;
using System.Net.Http;
using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace KiwyRemote;

internal sealed record QuickPeer(string Number,string Name,string Platform,string Tag)
{
    internal string Description=>Name+" · "+RecentDevice.Grouped(Number)+" · "+Platform;
}

internal static class QuickProtocol
{
    internal const int Limit=32768;
    internal static string Number(string text){
        var digits=text.Replace(" ","").Replace("-","");
        if(digits.Length!=12 || !digits.All(char.IsAsciiDigit))throw new FormatException("Escribe los 12 dígitos del equipo.");
        return digits;
    }
    internal static bool Hex(string s,int length)=>s.Length==length && s.All(char.IsAsciiHexDigitLower);
    internal static string Tag(string key)=>Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes("kiwy-quick-v2:"+key)));
    internal static string FromTag(string tag){
        if(!Hex(tag,64))throw new InvalidDataException();
        return (Convert.ToUInt64(tag[..12],16)%1_000_000_000_000UL).ToString("D12",CultureInfo.InvariantCulture);
    }
    internal static string Field(JsonElement obj,string key)=>obj.TryGetProperty(key,out var value)
        && value.ValueKind==JsonValueKind.String?value.GetString()!:"";
    internal static string Id(JsonElement obj,string expectedTag){
        string id=Field(obj,"id");
        if(Field(obj,"tag")!=expectedTag || FromTag(expectedTag)!=id)throw new InvalidDataException();
        return id;
    }
    internal static QuickPeer Peer(JsonElement json){
        string tag=Field(json,"tag"),platform=Field(json,"platform");
        if(platform is not ("macos" or "android" or "windows"))throw new InvalidDataException();
        return new(Id(json,tag),RecentDevice.Clean(Field(json,"name"),48),platform,tag);
    }
    internal static bool Match(List<RecentDevice> entries,string origin,QuickPeer peer)=>
        entries.All(d=>d.Origin!=origin || d.Number!=peer.Number || d.Tag==peer.Tag);
    internal static string Error(string reason)=>reason switch{
        "rejected"=>"El otro equipo rechazó la llamada.",
        "busy"=>"El otro equipo está ocupado.",
        "offline"=>"El equipo no está disponible. Pídele que active su número en Inicio o Por código.",
        "timeout" or "expired"=>"La llamada venció. Vuelve a intentarlo.",
        "limit"=>"Se alcanzó el límite de solicitudes. Inténtalo más tarde.",
        "duplicate"=>"Tu número ya está activo. Cierra la otra ventana y vuelve a intentarlo.",
        "invalid"=>"Se rechazó la solicitud. Comprueba el número y el servidor.",
        "cancelled"=>"Se canceló la llamada.",
        _=>"No se pudo continuar. Comprueba la red y vuelve a activar el número."
    };
}

internal sealed partial class QuickClient(Uri origin):IDisposable
{
    readonly ClientWebSocket socket=new();
    readonly HttpMessageInvoker http=new(new SocketsHttpHandler{AllowAutoRedirect=false,UseCookies=false});
    readonly SemaphoreSlim writer=new(1);
    readonly CancellationTokenSource lifetime=new();
    bool disposed;
    public string Origin=>origin.GetLeftPart(UriPartial.Authority);
    public string Number {get;private set;}="";
    public string LocalTag {get;private set;}="";
    public bool Temporary {get;private set;}
    public Task ConnectTemporary(){
        Temporary=true;
        return Connect(RandomNumberGenerator.GetHexString(64,lowercase:true),"Asistencia temporal");
    }
    public async Task Connect(string key,string name){
        using var timeout=CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
        timeout.CancelAfter(TimeSpan.FromSeconds(12));
        if(origin.Scheme!="https" || !QuickProtocol.Hex(key,64))throw new InvalidDataException();
        var endpoint=new UriBuilder(origin){Scheme="wss",Port=origin.Port,Path="/v2/live"}.Uri;
        await socket.ConnectAsync(endpoint,http,timeout.Token);
        await Send(new{t="hello",key,name=RecentDevice.Clean(name,48),platform="windows",recover="1"});
        var hello=await Receive(timeout.Token);
        if(QuickProtocol.Field(hello,"t")=="error")throw new FormatException(QuickProtocol.Error(QuickProtocol.Field(hello,"reason")));
        if(QuickProtocol.Field(hello,"t")!="hello")throw new InvalidDataException();
        string tag=QuickProtocol.Tag(key);
        Number=QuickProtocol.Id(hello,tag);
        LocalTag=tag;
    }
    public async Task Send(object data){
        using var timeout=CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
        timeout.CancelAfter(TimeSpan.FromSeconds(8));
        byte[] bytes=JsonSerializer.SerializeToUtf8Bytes(data);
        if(bytes.Length>QuickProtocol.Limit)throw new InvalidDataException();
        await writer.WaitAsync(timeout.Token);
        try{await socket.SendAsync(bytes.AsMemory(),WebSocketMessageType.Text,true,timeout.Token);}
        finally{writer.Release();CryptographicOperations.ZeroMemory(bytes);}
    }
    public async Task<JsonElement> Receive(CancellationToken ct=default){
        using var source=CancellationTokenSource.CreateLinkedTokenSource(ct,lifetime.Token);
        var buffer=new byte[QuickProtocol.Limit];
        int length=0;
        while(true){
            if(length>=buffer.Length)throw new InvalidDataException();
            var message=await socket.ReceiveAsync(buffer.AsMemory(length),source.Token);
            if(message.MessageType==WebSocketMessageType.Close)throw new EndOfStreamException();
            if(message.MessageType!=WebSocketMessageType.Text)throw new InvalidDataException();
            length+=message.Count;
            if(message.EndOfMessage)break;
        }
        using var json=JsonDocument.Parse(buffer.AsMemory(0,length),new JsonDocumentOptions{MaxDepth=5});
        if(json.RootElement.ValueKind!=JsonValueKind.Object)throw new InvalidDataException();
        return json.RootElement.Clone();
    }
    public void Dispose(){
        if(disposed)return;
        disposed=true;lifetime.Cancel();socket.Dispose();http.Dispose();lifetime.Dispose();
    }
}

// Created only after both caller intent and explicit recipient acceptance.
// Signaling cannot replace or reconfigure a negotiated data channel.
internal sealed class QuickCall(QuickClient client,QuickPeer peer,string rid,bool host,string? permissionId=null)
{
    public string Origin=>client.Origin;
    public bool Temporary=>client.Temporary;
    public string? PermissionId=>host && !Temporary?permissionId:null;
    public bool StillAuthorized(List<RecentDevice> entries)=>PermissionId==null ||
        (entries.Any(d=>d.Id==PermissionId && d.Origin==Origin && d.Number==Peer.Number) &&
         RecentDevices.Decide(entries,Origin,Peer,client.Number,client.LocalTag,true)==IncomingDecision.Accept);
    public QuickPeer Peer=>peer;
    public bool Host=>host;
    public bool Opened {get;private set;}
    public bool Closed {get;private set;}
    public bool Exchanged=>local && remote;
    public string? PendingCode {get;private set;}
    public event Action? Changed;
    bool local,remote;
    public void Remote(string type,string code){
        if(Opened || Closed || remote || host!=local || type!=(host?"answer":"offer") ||
            code.Length>24576 || !code.StartsWith(host?"K1A.":"K1O.",StringComparison.Ordinal))throw new InvalidDataException();
        remote=true;PendingCode=code;Changed?.Invoke();
    }
    public string? Take(){
        string? code=PendingCode;PendingCode=null;return code;
    }
    public async Task Local(string code){
        if(Opened || Closed || local || host==remote || code.Length>24576 ||
            !code.StartsWith(host?"K1O.":"K1A.",StringComparison.Ordinal))throw new InvalidDataException();
        local=true;
        await client.Send(new{t=host?"offer":"answer",rid,code});
    }
    public void Established(){
        if(!local || !remote || Opened || Closed)throw new InvalidDataException();
        Opened=true;PendingCode=null;
        _=Done();
    }
    async Task Done(){
        try{await client.Send(new{t="done",rid});}catch(Exception){}
        finally{client.Dispose();}
    }
    public void Cancel(){
        if(Opened || Closed)return;
        Closed=true;client.Dispose();PendingCode=null;Changed?.Invoke();
    }
}
