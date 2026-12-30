using System.Globalization;
using System.IO;
using System.Security.Cryptography;
using System.Text.Json;

namespace KiwyRemote;

// One consent-bound transfer. Ordered frames and 16 outstanding chunks cap
// the data in flight even when a source or destination drive is slow.
internal sealed class DirectFiles(Action<object> send) : IDisposable
{
    public const int MaxBytes=25*1024*1024, ChunkSize=12288, Window=16, StreamChunk=36864;
    public const long MaxStreamBytes=300_000_000_000;
    public sealed record Offer(string Id,string Name,long Size,string Sha);
    public Offer? Current {get;private set;}
    public bool Pending=>Current!=null && !outgoing && !accepted;
    public bool IsPending(Offer offer)=>Pending && ReferenceEquals(Current,offer);
    public bool Busy=>reading || Current!=null;
    public bool Version2 {get;set;}
    public long Limit=>Version2?MaxStreamBytes:MaxBytes;
    public string? ActiveId=>Version2 && accepted?Current?.Id:null;
    public bool Stalled=>accepted && Environment.TickCount64-lastActivity>=120000;
    int Block=>Version2?StreamChunk:ChunkSize;
    public long Completed=>Current==null?0:Math.Min(Current.Size,outgoing?(long)acked*Block:received);
    public int Progress=>Current==null?0:(int)(Completed*100/Current.Size);
    public string Notice {get;private set;}="";
    bool outgoing,reading,accepted,closed,digestSent;
    FileStream? stream;
    string? destination,temp;
    IncrementalHash? hash;
    readonly byte[] buffer=new byte[StreamChunk];
    int next,acked,queued;
    long received,lastActivity;
    readonly SemaphoreSlim serial=new(1);
    CancellationTokenSource? operation;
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
        if(!LocalPath(path) || (File.GetAttributes(path)&(FileAttributes.Directory|FileAttributes.Device|FileAttributes.ReparsePoint))!=0)
            throw new InvalidDataException();
        var cancel=operation=new CancellationTokenSource();
        reading=true;
        try{
            stream=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.Read,65536,
                FileOptions.Asynchronous|FileOptions.SequentialScan);
            long size=stream.Length;
            if(size<=0 || size>Limit)throw new InvalidDataException();
            string sha="";
            if(!Version2){
                sha=Convert.ToHexStringLower(await SHA256.HashDataAsync(stream,cancel.Token));
                if(closed || operation!=cancel)return;
                stream.Position=0;
            }
            var id=Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(16));
            Current=new Offer(id,Path.GetFileName(path),size,sha);
            outgoing=true;reading=false;
            Notice="Esperando que el otro equipo elija dónde guardar.";
            if(Version2)send(new{t="file",v=2,id,name=Current.Name,size});
            else send(new{t="file",id,name=Current.Name,size,sha});
        }catch{
            if(operation==cancel)Reset("No se pudo preparar el archivo.");
            else return;
            throw;
        }
    }
    void Reset(string result){
        operation?.Cancel();operation?.Dispose();operation=null;
        hash?.Dispose();hash=null;
        try{stream?.Dispose();}catch(IOException){}stream=null;
        if(temp!=null)try{File.Delete(temp);}catch(IOException){}catch(UnauthorizedAccessException){}
        outgoing=accepted=reading=digestSent=false;next=acked=0;received=0;
        Current=null;destination=temp=null;Notice=result;
    }
    public void Dispose(){closed=true;Reset("");}
    public void Cancel(string result="Transferencia cancelada."){
        var old=Current;
        Reset(result);
        if(!closed && old!=null)send(new{t="cancel",id=old.Id});
    }
    public void Accept(Offer offer,string path){
        if(closed || !IsPending(offer))return;
        if(!LocalPath(path) || File.Exists(path) || Directory.Exists(path))
            throw new IOException("Elige un nombre nuevo en una carpeta local.");
        if(OperatingSystem.IsWindows()){
            var drive=new DriveInfo(Path.GetPathRoot(path)!);
            if(drive.DriveType==DriveType.Network || (drive.IsReady && drive.AvailableFreeSpace<offer.Size))
                throw new IOException("No hay suficiente espacio en la unidad local.");
        }
        var partial=Path.Combine(Path.GetDirectoryName(path)!,".kiwy-"+Guid.NewGuid().ToString("N")+".part");
        stream=new FileStream(partial,FileMode.CreateNew,FileAccess.Write,FileShare.None,65536,
            FileOptions.Asynchronous|FileOptions.SequentialScan);
        temp=partial;destination=path;
        operation=new CancellationTokenSource();
        hash=IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        lastActivity=Environment.TickCount64;accepted=true;
        Notice="Recibiendo archivo cifrado…";
        send(new{t="accept",id=offer.Id});
    }
    void CheckSource(){
        if(stream!.Length!=Current!.Size)throw new IOException();
    }
    async Task FillWindow(Offer active,CancellationToken token){
        while(next-acked<Window && (long)next*Block<active.Size){
            int count=(int)Math.Min(Block,active.Size-(long)next*Block);
            var chunk=buffer;
            CheckSource();
            await stream!.ReadExactlyAsync(chunk.AsMemory(0,count),token);
            token.ThrowIfCancellationRequested();
            hash?.AppendData(chunk,0,count);
            send(new{t="chunk",id=active.Id,n=next++,data=Convert.ToBase64String(chunk,0,count)});
        }
    }
    public async Task ReceiveAsync(JsonElement packet,bool locked=false){
        if(closed)return;
        if(Interlocked.Increment(ref queued)>Window+4){
            Interlocked.Decrement(ref queued);throw new InvalidDataException();
        }
        await serial.WaitAsync();
        try{
            if(closed)return;
            var prior=Current;
            try{await ReceiveOne(packet,locked);}
            catch(Exception e) when(e is IOException or UnauthorizedAccessException or OperationCanceledException or ObjectDisposedException){
                if(!closed && ReferenceEquals(prior,Current))Cancel("Se interrumpió la transferencia. Revisa el archivo y el espacio disponible.");
            }
        }finally{serial.Release();Interlocked.Decrement(ref queued);}
    }
    async Task ReceiveOne(JsonElement packet,bool locked){
        string type=Field(packet,"t"),id=Field(packet,"id");
        if(!Hex(id,32))throw new InvalidDataException();
        if(type=="file"){
            string name=Field(packet,"name"),sha=Field(packet,"sha");
            bool hasVersion=packet.TryGetProperty("v",out var version);
            bool valid=Version2
                ?hasVersion && version.ValueKind==JsonValueKind.Number && version.TryGetInt32(out int v) && v==2 && !packet.TryGetProperty("sha",out _)
                :!hasVersion && Hex(sha,64);
            if(locked || Busy || !SafeName(name) || !valid ||
               !packet.TryGetProperty("size",out var value) || value.ValueKind!=JsonValueKind.Number ||
               !value.TryGetInt64(out long size) || size<=0 || size>Limit){
                if(Current?.Id==id)Cancel();
                else send(new{t="cancel",id});
                return;
            }
            Current=new Offer(id,name,size,sha);
            Notice="Solicitud de archivo. Revisa el nombre antes de elegir un destino.";
            return;
        }
        if(Current==null || Current.Id!=id)return;
        if(type=="cancel"){Reset("El otro equipo canceló la transferencia.");return;}
        if(locked || Stalled){Cancel();return;}
        var active=Current;
        int n=packet.TryGetProperty("n",out var index) && index.ValueKind==JsonValueKind.Number &&
            index.TryGetInt32(out var number)?number:-1;
        switch(type){
            case "accept" when outgoing && !accepted:
                accepted=true;lastActivity=Environment.TickCount64;
                if(Version2)hash=IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
                Notice="Enviando archivo cifrado…";await FillWindow(active,operation!.Token);return;
            case "ack" when outgoing && accepted && n==acked && n<next:
                acked++;lastActivity=Environment.TickCount64;
                await FillWindow(active,operation!.Token);
                if(active!=Current)return;
                if((long)acked*Block>=active.Size){
                    CheckSource();
                    if(Version2){
                        digestSent=true;
                        send(new{t="digest",id,sha=Convert.ToHexStringLower(hash!.GetHashAndReset())});
                    }
                    Notice="Esperando confirmación de guardado.";
                }
                return;
            case "saved" when outgoing && accepted && (long)acked*Block>=active.Size && (!Version2 || digestSent):
                Reset("El otro equipo confirmó que guardó "+active.Name+".");return;
            case "chunk" when !outgoing && accepted && n==next && received<active.Size:
                string raw=Field(packet,"data");
                int count=(int)Math.Min(Block,active.Size-received);
                if(raw.Length!=(count+2)/3*4 || !Convert.TryFromBase64String(raw,buffer.AsSpan(0,count),out int wrote)
                    || wrote!=count || Convert.ToBase64String(buffer,0,count)!=raw)break;
                var token=operation!.Token;
                await stream!.WriteAsync(buffer.AsMemory(0,count),token);
                token.ThrowIfCancellationRequested();
                hash!.AppendData(buffer,0,count);
                next++;received+=count;lastActivity=Environment.TickCount64;
                send(new{t="ack",id,n});
                if(received==active.Size && !Version2)await Commit(active,active.Sha,token);
                return;
            case "digest" when Version2 && !outgoing && accepted && received==active.Size:
                await Commit(active,Field(packet,"sha"),operation!.Token);return;
        }
        Cancel("Se canceló por datos incompletos o fuera de orden.");
    }
    async Task Commit(Offer active,string digest,CancellationToken token){
        if(!Hex(digest,64) || Convert.ToHexStringLower(hash!.GetHashAndReset())!=digest){
            Cancel("El archivo no pasó la comprobación SHA-256.");return;
        }
        await stream!.FlushAsync(token);
        token.ThrowIfCancellationRequested();
        if(stream.Length!=active.Size)throw new IOException();
        stream.Dispose();stream=null;
        var target=destination!;
        File.Move(temp!,target,overwrite:false);temp=null;
        Reset("Guardado y verificado en "+target);
        send(new{t="saved",id=active.Id});
    }
}
