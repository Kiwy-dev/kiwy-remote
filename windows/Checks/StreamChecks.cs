using System.Security.Cryptography;
using System.Text.Json;
using KiwyRemote;

internal static class StreamChecks
{
    static void Check(bool value){if(!value)throw new InvalidDataException("Unexpected v2 transfer state");}
    static JsonElement Json(object value)=>JsonSerializer.SerializeToElement(value);
    static string Type(JsonElement value)=>value.GetProperty("t").GetString()!;
    static string SHA(byte[] value)=>Convert.ToHexStringLower(SHA256.HashData(value));
    public static async Task Run(){
        var root=Directory.CreateTempSubdirectory("kiwy-verified-stream-");
        try{
            foreach(int count in new[]{1,DirectFiles.StreamChunk,DirectFiles.StreamChunk*16+1,DirectFiles.MaxBytes+17})
                await Exchange(root.FullName,count);
            await Negative(root.FullName);
        }finally{root.Delete(recursive:true);}
        Console.WriteLine("Direct v2: streamed 25 MiB + 17 B, 300 GB metadata bound, digest, partial cleanup, cancellation and downgrade rejection passed");
    }
    static async Task Exchange(string dir,int size){
        var source=Path.Combine(dir,"sample.bin");
        var target=Path.Combine(dir,"received.bin");
        var sent=new Queue<JsonElement>();var replies=new Queue<JsonElement>();
        using var a=new DirectFiles(p=>sent.Enqueue(Json(p))){Version2=true};
        using var b=new DirectFiles(p=>replies.Enqueue(Json(p))){Version2=true};
        await using(var output=File.Create(source)){
            var bytes=RandomNumberGenerator.GetBytes(65536);
            for(int written=0;written<size;written+=bytes.Length)
                await output.WriteAsync(bytes.AsMemory(0,Math.Min(bytes.Length,size-written)));
        }
        await a.SendAsync(source);
        var meta=sent.Dequeue();
        Check(!meta.TryGetProperty("sha",out _) && meta.GetProperty("v").GetInt32()==2);
        await b.ReceiveAsync(meta);Check(b.Pending && replies.Count==0 && !File.Exists(target));
        b.Accept(b.Current!,target);
        await a.ReceiveAsync(replies.Dequeue());
        Check(a.ActiveId==b.ActiveId && sent.Count>0);
        while(sent.Count>0 && Type(sent.Peek())=="chunk"){
            Check(sent.Count<=16 && !File.Exists(target));
            var packet=sent.Dequeue();
            Check(packet.GetRawText().Length<=65536);
            await b.ReceiveAsync(packet);
            var ack=replies.Dequeue();Check(Type(ack)=="ack");
            await a.ReceiveAsync(ack);
            Check(a.Progress==b.Progress);
        }
        Check(a.Progress==100 && a.Busy && !File.Exists(target));
        var digest=sent.Dequeue();Check(Type(digest)=="digest" && sent.Count==0);
        await b.ReceiveAsync(digest);
        Check(!b.Busy && a.Busy && File.Exists(target));
        var saved=replies.Dequeue();Check(Type(saved)=="saved");
        await a.ReceiveAsync(saved);
        Check(!a.Busy && !b.Busy && Directory.GetFiles(dir).Length==2);
        await using(var first=File.OpenRead(source))
        await using(var second=File.OpenRead(target))
        {
            byte[] expected=await SHA256.HashDataAsync(first),actual=await SHA256.HashDataAsync(second);
            Check(expected.SequenceEqual(actual));
        }
        File.Delete(target);File.Delete(source);
    }
    static async Task Negative(string dir){
        string id=new string('a',32),target=Path.Combine(dir,"test.bin");
        var sent=new Queue<JsonElement>();
        using var files=new DirectFiles(p=>sent.Enqueue(Json(p))){Version2=true};
        JsonElement Meta(long size=1)=>Json(new{t="file",v=2,id,name="hello.txt",size});
        foreach(var bad in new[]{Meta(0),Meta(DirectFiles.MaxStreamBytes+1),
            Json(new{t="file",id,name="hello.txt",size=1,sha=SHA([1])}),
            Json(new{t="file",id,v=2,name="hello.txt",size=1,sha=SHA([1])})}){
            await files.ReceiveAsync(bad);Check(!files.Busy && Type(sent.Dequeue())=="cancel");
        }
        await files.ReceiveAsync(Meta(300_000_000_000));Check(files.Pending && files.Current?.Size==300_000_000_000);
        files.Cancel();Check(!files.Busy);
        foreach(string failure in new[]{"wrong digest","cancel","early digest","disconnect"}){
            sent.Clear();
            await files.ReceiveAsync(Meta());files.Accept(files.Current!,target);
            Check(Type(sent.Dequeue())=="accept" && !File.Exists(target));
            if(failure!="early digest"){
                await files.ReceiveAsync(Json(new{t="chunk",id,n=0,data="AQ=="}));
                Check(Type(sent.Dequeue())=="ack" && !File.Exists(target));
            }
            if(failure=="disconnect")files.Dispose();
            else if(failure=="cancel")files.Cancel();
            else await files.ReceiveAsync(Json(new{t="digest",id,sha=SHA([2])}));
            Check(!files.Busy && !Directory.GetFiles(dir).Any() && !sent.Any(p=>Type(p)=="saved"));
        }
    }
}
