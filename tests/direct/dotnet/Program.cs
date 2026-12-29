// Headless driver for the production Windows transfer state machine. The
// synthetic picker always uses new files in its own temporary directory.
using KiwyRemote;
using System.Security.Cryptography;
using System.Text.Json;

var temp=Directory.CreateTempSubdirectory("kiwy-file-test-");
try
{
    var received=Path.Combine(temp.FullName,"received.bin");
    var source=Path.Combine(temp.FullName,"Muestra de envío 01.bin");
    var outgoing=new List<object>();
    using var files=new DirectFiles(outgoing.Add){Version2=true};
    while(Console.ReadLine() is string line)
    {
        outgoing.Clear();
        using var json=JsonDocument.Parse(line);
        var request=json.RootElement;
        switch(request.GetProperty("action").GetString())
        {
            case "take":
                await files.ReceiveAsync(request.GetProperty("packet"));
                break;
            case "allow":
                if(!files.Pending)throw new InvalidDataException();
                files.Accept(files.Current!,received);
                break;
            case "source":
                var count=request.GetProperty("size").GetInt32();
                if(count<1 || count>33554432)throw new InvalidDataException();
                await File.WriteAllBytesAsync(source,RandomNumberGenerator.GetBytes(count));
                await files.SendAsync(source);
                break;
            default: throw new InvalidDataException();
        }
        string? sha=null;
        if(!files.Busy && File.Exists(received))
        {
            sha=Convert.ToHexStringLower(SHA256.HashData(await File.ReadAllBytesAsync(received)));
            File.Delete(received);
        }
        Console.WriteLine(JsonSerializer.Serialize(new{packets=outgoing,busy=files.Busy,pending=files.Pending,sha}));
    }
}
finally
{
    temp.Delete(recursive:true);
}
