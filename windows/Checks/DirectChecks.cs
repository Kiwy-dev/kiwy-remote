using System.Security.Cryptography;
using System.Text.Json;
using KiwyRemote;

internal static class DirectChecks
{
    static void Check(bool value){if(!value)throw new Exception("Direct file check failed");}
    static string Type(JsonElement message)=>message.GetProperty("t").GetString()!;
    static string Hash(byte[] data)=>Convert.ToHexStringLower(SHA256.HashData(data));
    static JsonElement Json(object packet)=>JsonSerializer.SerializeToElement(packet);

    static void QrChecks(){
        var writer=new ZXing.BarcodeWriterPixelData{Format=ZXing.BarcodeFormat.QR_CODE,
            Options=new ZXing.Common.EncodingOptions{Width=690,Height=690}};
        foreach(string prefix in new[]{"K1O.1900000000.","K1A.1900000000."+new string('a',64)+"."}){
            string sample=prefix+Convert.ToBase64String(RandomNumberGenerator.GetBytes(700)).TrimEnd('=').Replace('/','_').Replace('+','-');
            var image=writer.Write(sample);
            Check(DirectQr.Decode(image.Pixels,image.Width,image.Height)==sample);
        }
        foreach(string wrong in new[]{"https://example.org","K1O.invalid url","K1A./path"}){
            var image=writer.Write(wrong);
            try{DirectQr.Decode(image.Pixels,image.Width,image.Height);throw new Exception("Foreign QR accepted");}
            catch(InvalidDataException){}
        }
        foreach(var (width,height) in new[]{(4097,100),(3000,3000),(100,-1),(int.MaxValue,10)}){
            try{DirectQr.BufferSize(width,height);throw new Exception("Image outside bounds accepted");}
            catch(InvalidDataException){}
        }
        Console.WriteLine("Direct QR invitation and answer, foreign QR rejection and image size guards passed");
    }
    public static async Task Run(){
        QrChecks();
        foreach(string invalid in new[]{"","../x","CON","Lpt1.txt","NUL .txt","x\\name","reporte.pdf.exe:stream",
            ".env","a\n","test\u202Efdp.exe","archivo.","x.lnk","foo.url","nombre | dato",new string('a',201)})
            Check(!DirectFiles.SafeName(invalid));
        Check(DirectFiles.SafeName("Cotización útil 02.pdf"));
        var dir=Directory.CreateTempSubdirectory("kiwy-direct-");
        try{
            foreach(int size in new[]{1,DirectFiles.ChunkSize,DirectFiles.ChunkSize*17+2,DirectFiles.MaxBytes})
                await Transfer(dir.FullName,size);
            await Reject(dir.FullName);
        }finally{dir.Delete(recursive:true);}
        Console.WriteLine("Direct .NET transfer: 1 B to 25 MiB, 16-chunk window, explicit acceptance, SHA-256, cancel, conflicts and unsafe inputs passed");
    }

    static async Task Transfer(string folder,int size){
        string source=Path.Combine(folder,"archivo válido.bin"),target=Path.Combine(folder,"destino.bin");
        byte[] data=RandomNumberGenerator.GetBytes(size);
        await File.WriteAllBytesAsync(source,data);
        var sent=new Queue<JsonElement>();var replies=new Queue<JsonElement>();
        using var a=new DirectFiles(packet=>sent.Enqueue(Json(packet)));
        using var b=new DirectFiles(packet=>replies.Enqueue(Json(packet)));
        await a.SendAsync(source);
        Check(a.Busy && sent.Count==1 && !a.IsPending(a.Current!));
        var meta=sent.Dequeue();
        Check(Type(meta)=="file" && meta.GetProperty("sha").GetString()==Hash(data));
        await b.ReceiveAsync(meta);
        var offered=b.Current!;
        Check(b.IsPending(offered) && replies.Count==0 && !File.Exists(target));
        b.Accept(offered,target);
        Check(!b.IsPending(offered));
        await a.ReceiveAsync(replies.Dequeue());
        Check(sent.Count==Math.Min(DirectFiles.Window,(size+DirectFiles.ChunkSize-1)/DirectFiles.ChunkSize));
        for(int n=0;sent.Count>0;n++){
            Check(sent.Count<=16 && a.Busy && !File.Exists(target));
            var chunk=sent.Dequeue();
            Check(Type(chunk)=="chunk" && chunk.GetProperty("n").GetInt32()==n);
            await b.ReceiveAsync(chunk);
            var ack=replies.Dequeue();
            Check(Type(ack)=="ack" && ack.GetProperty("n").GetInt32()==n);
            await a.ReceiveAsync(ack);
        }
        Check(a.Busy && !b.Busy && replies.Count==1 && Type(replies.Peek())=="saved");
        Check(File.ReadAllBytes(target).SequenceEqual(data));
        await a.ReceiveAsync(replies.Dequeue());Check(!a.Busy);
        File.Delete(source);File.Delete(target);
    }

    static async Task Reject(string folder){
        string target=Path.Combine(folder,"guardado.txt"),id=new string('a',32);
        byte[] data=[1,2,3];
        JsonElement Meta(string name="real.txt",int size=3)=>Json(new{t="file",id,name,size,sha=Hash(data)});
        JsonElement Chunk(int n=0,string chunk="AQID")=>Json(new{t="chunk",id,n,data=chunk});
        var sent=new Queue<JsonElement>();
        using var files=new DirectFiles(packet=>sent.Enqueue(Json(packet)));
        void Canceled(){
            Check(!files.Busy && Type(sent.Last())=="cancel" && !sent.Any(p=>Type(p)=="saved"));
            sent.Clear();
        }
        foreach(var bad in new[]{Meta("bad:aux"),Meta(size:0),Meta(size:DirectFiles.MaxBytes+1)}){
            await files.ReceiveAsync(bad);Canceled();
        }
        await files.ReceiveAsync(Meta(),true);Canceled(); // blocked by local screen sharing
        await files.ReceiveAsync(Meta());await files.ReceiveAsync(Chunk());Canceled(); // no consent
        await files.ReceiveAsync(Meta());var old=files.Current!;files.Cancel();Canceled();
        Check(!files.IsPending(old));
        await files.ReceiveAsync(Meta());
        // A notice for an earlier offer must not act on a new one with identical metadata.
        Check(!files.IsPending(old) && files.IsPending(files.Current!));
        files.Accept(old,target);Check(files.Pending);files.Cancel();Canceled();
        foreach(var invalid in new[]{Chunk(1),Chunk(0,"IQID"),Chunk(0,"AQ=="),Chunk(0,"????")}){
            await files.ReceiveAsync(Meta());files.Accept(files.Current!,target);
            await files.ReceiveAsync(invalid);Canceled();Check(!File.Exists(target));
        }
        await files.ReceiveAsync(Meta());files.Accept(files.Current!,target);
        await File.WriteAllTextAsync(target,"do not replace");
        await files.ReceiveAsync(Chunk());Canceled();
        Check(File.ReadAllText(target)=="do not replace" && Directory.GetFiles(folder).Length==1);
        await files.ReceiveAsync(Meta());
        try{files.Accept(files.Current!,target);throw new Exception("Existing file accepted");}catch(IOException){}
        files.Cancel();Canceled();
        await files.SendAsync(target);
        string outgoing=sent.Dequeue().GetProperty("id").GetString()!;
        await files.ReceiveAsync(Json(new{t="saved",id=outgoing}));Canceled();
        await files.SendAsync(target);
        outgoing=sent.Dequeue().GetProperty("id").GetString()!;
        await files.ReceiveAsync(Json(new{t="accept",id=outgoing}));
        await files.ReceiveAsync(Json(new{t="ack",id=outgoing,n=5}));Canceled();
    }
}
