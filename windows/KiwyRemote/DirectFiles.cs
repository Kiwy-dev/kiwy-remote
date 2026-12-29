using System.Globalization;
using System.IO;
using System.Security.Cryptography;
using System.Text.Json;

namespace KiwyRemote;

// The caller opens this state machine only after the two independent confirmations.
// No automatic acceptance. Only the local Save As dialog supplies a destination.
internal sealed class DirectFiles(Action<object> send) : IDisposable
{
    public const int MaxBytes=25*1024*1024, ChunkSize=12288, Window=16;
    public sealed record Offer(string Id,string Name,int Size,string Sha);
    public Offer? Current {get;private set;}
    public bool Pending=>Current!=null && !outgoing && destination==null;
    public bool Busy=>reading || Current!=null;
    public int Progress=>Current==null?0:(int)Math.Min(100,(outgoing?acked*ChunkSize:received)*100L/Current.Size);
    public string Notice {get;private set;}="";
    bool outgoing,reading,accepted,closed;
    byte[]? bytes;
    string? destination;
    int next,acked,received;
    CancellationTokenSource? operation;
    static string Digest(byte[] data)=>Convert.ToHexStringLower(SHA256.HashData(data));
    static bool Hex(string s,int length)=>s.Length==length && s.All(char.IsAsciiHexDigitLower);
    internal static bool SafeName(string name){
        if(name.Length is <1 or >200 || name!=name.Trim() || name.EndsWith('.') || name.StartsWith('.') ||
           name.Any(c=>char.IsControl(c) || char.GetUnicodeCategory(c) is UnicodeCategory.Format
               or UnicodeCategory.LineSeparator or UnicodeCategory.ParagraphSeparator ||
               "<>:\"/\\|?*".Contains(c)))return false;
        string device=name.Split('.')[0].TrimEnd().ToUpperInvariant();
        if(device is "CON" or "AUX" or "NUL" or "PRN" or "CONIN$" or "CONOUT$")return false;
        if(device.Length==4 && device[..3] is "LPT" or "COM" && "0123456789¹²³".Contains(device[3]))return false;
        return Path.GetExtension(name).ToLowerInvariant() is not (".lnk" or ".url" or ".scf" or ".library-ms" or ".search-ms");
    }
    static bool LocalPath(string path)=>Path.IsPathFullyQualified(path) && SafeName(Path.GetFileName(path))
        && (!OperatingSystem.IsWindows() || (char.IsAsciiLetter(path[0]) && path[1]==':' && !path[2..].Contains(':')));
    static string Field(JsonElement packet,string name)=>packet.TryGetProperty(name,out var value) &&
        value.ValueKind==JsonValueKind.String?value.GetString()!:"";

    public async Task SendAsync(string path){
        if(Busy || closed)throw new InvalidOperationException();
        if(!LocalPath(path))throw new InvalidDataException();
        var cancel=operation=new CancellationTokenSource();
        reading=true;
        try{
            await using var input=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.Read,65536,true);
            if(input.Length is <=0 or >MaxBytes)throw new InvalidDataException();
            var snapshot=new byte[(int)input.Length];
            await input.ReadExactlyAsync(snapshot,cancel.Token);
            if(closed || operation!=cancel)return;
            var id=Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(16));
            Current=new Offer(id,Path.GetFileName(path),snapshot.Length,Digest(snapshot));
            outgoing=true;bytes=snapshot;reading=false;
            Notice="Esperando que el otro equipo elija dónde guardar.";
            send(new{t="file",id,name=Current.Name,size=Current.Size,sha=Current.Sha});
        }catch{
            if(operation==cancel)Reset("No se pudo preparar el archivo.");
            throw;
        }
    }
    void Reset(string result){
        operation?.Cancel();operation?.Dispose();operation=null;
        outgoing=accepted=reading=false;next=acked=received=0;
        Current=null;destination=null;bytes=null;Notice=result;
    }
    public void Dispose(){closed=true;Reset("");}
    public void Cancel(string result="Transferencia cancelada."){
        var old=Current;
        Reset(result);
        if(!closed && old!=null)send(new{t="cancel",id=old.Id});
    }
    public void Accept(Offer offer,string path){
        if(closed || !Pending || !ReferenceEquals(Current,offer))return;
        if(!LocalPath(path) || File.Exists(path) || Directory.Exists(path))
            throw new IOException("Elige un nombre nuevo en una carpeta local.");
        operation=new CancellationTokenSource();
        bytes=new byte[offer.Size];destination=path;
        Notice="Recibiendo archivo cifrado…";
        send(new{t="accept",id=offer.Id});
    }
    void FillWindow(){
        while(next-acked<Window && next*ChunkSize<Current!.Size){
            int offset=next*ChunkSize,count=Math.Min(ChunkSize,Current.Size-offset);
            send(new{t="chunk",id=Current.Id,n=next++,data=Convert.ToBase64String(bytes!,offset,count)});
        }
    }
    public async Task ReceiveAsync(JsonElement packet,bool locked=false){
        string type=Field(packet,"t"),id=Field(packet,"id");
        if(closed)return;
        if(!Hex(id,32))throw new InvalidDataException();
        if(type=="file"){
            string name=Field(packet,"name"),sha=Field(packet,"sha");
            if(locked || Busy || !SafeName(name) || !Hex(sha,64) ||
               !packet.TryGetProperty("size",out var value) || value.ValueKind!=JsonValueKind.Number ||
               !value.TryGetInt32(out int size) || size is <=0 or >MaxBytes){
                if(Current?.Id==id)Cancel();
                else send(new{t="cancel",id});
                return;
            }
            Current=new Offer(id,name,size,sha);
            Notice="Solicitud de archivo. Revisa el nombre antes de elegir un destino.";
            return;
        }
        if(Current==null || Current.Id!=id)return; // Late messages after cancellation.
        if(type=="cancel"){Reset("El otro equipo canceló la transferencia.");return;}
        if(locked){Cancel();return;}
        var active=Current;
        int n=packet.TryGetProperty("n",out var index) && index.ValueKind==JsonValueKind.Number &&
            index.TryGetInt32(out var number)?number:-1;
        switch(type){
            case "accept" when outgoing && !accepted:
                accepted=true;Notice="Enviando archivo cifrado…";FillWindow();return;
            case "ack" when outgoing && accepted && n==acked && n<next:
                acked++;FillWindow();
                if(acked*ChunkSize>=active.Size)Notice="Esperando confirmación de guardado.";
                return;
            case "saved" when outgoing && accepted && acked*ChunkSize>=active.Size:
                Reset("El otro equipo confirmó que guardó "+active.Name+".");return;
            case "chunk" when !outgoing && destination!=null && n==next && received<active.Size:
                string raw=Field(packet,"data");
                int count=Math.Min(ChunkSize,active.Size-received);
                if(raw.Length!=(count+2)/3*4 || !Convert.TryFromBase64String(raw,bytes.AsSpan(received,count),out int wrote)
                    || wrote!=count || Convert.ToBase64String(bytes!,received,count)!=raw)break;
                next++;received+=count;
                send(new{t="ack",id,n});
                if(received<active.Size)return;
                if(Digest(bytes!)!=active.Sha){Cancel("El archivo no pasó la comprobación SHA-256.");return;}
                await SaveAsync(active,destination,bytes!,operation!.Token);
                return;
        }
        Cancel("Se canceló por datos incompletos o fuera de orden.");
    }
    async Task SaveAsync(Offer active,string target,byte[] data,CancellationToken token){
        // CreateNew prevents collisions. Never expose a partial file under the chosen name.
        var tmp=Path.Combine(Path.GetDirectoryName(target)!,".kiwy-"+Guid.NewGuid().ToString("N")+".part");
        bool own=false;
        try{
            await using(var stream=new FileStream(tmp,FileMode.CreateNew,FileAccess.Write,FileShare.None,65536,true)){
                own=true;await stream.WriteAsync(data,token);
            }
            token.ThrowIfCancellationRequested();
            if(!ReferenceEquals(active,Current) || closed)return;
            File.Move(tmp,target,overwrite:false);own=false;
        }catch(Exception e) when(e is IOException or UnauthorizedAccessException or OperationCanceledException){
            if(ReferenceEquals(active,Current))Cancel("No se guardó el archivo. Comprueba el espacio y usa un nombre nuevo.");
            return;
        }finally{
            if(own)try{File.Delete(tmp);}catch(IOException){}catch(UnauthorizedAccessException){}
        }
        Reset("Guardado y verificado en "+target);
        send(new{t="saved",id=active.Id});
    }
}
