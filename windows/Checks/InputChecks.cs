using KiwyRemote;
using System.Text.Json;

internal static class InputChecks
{
    static InputPacket Packet(byte[] bytes)=>InputPacket.Parse(JsonSerializer.SerializeToElement(new{packet=bytes}));
    static InputPacket Message(string text)=>InputPacket.Parse(JsonSerializer.SerializeToElement(new{text}));
    public static void Run(){
        if(Packet([1,0,1,2,255,255,0,0,0,0]) is not {Tag:1,X:513,Y:65535} ||
           Packet([2,1,2,0,0,0,0,0,0,0,0]).Button!=2 ||
           Packet([5,2,0,4,75,101,121,67]).Text!="KeyC" ||
           Packet([4,0,3,0,0,0,0,0,0,128,63,0,0,0,0]).Dx!=1 ||
           Message("""{"type":"release"}""").Tag!=0 ||
           Message("""{"type":"text","text":"¡Kiwy!"}""").Text!="¡Kiwy!")throw new Exception("Invalid input decoding");
        byte[][] bad=[[1],[3,0,10,0,0,0,0,0,0,0,0],[4,0,3,0,0,0,0,0,0,128,127,0,0,0,0],[6,0,0,2,3]];
        foreach(var bytes in bad)
            try{Packet(bytes);throw new Exception("Invalid packet accepted");}catch(FormatException){}
        try{Message("""{"type":"sas"}""");throw new Exception("System command accepted");}catch(FormatException){}
        const string video="v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\n";
        if(!PairingClient.ValidVideo(video) || PairingClient.ValidVideo(video+"m=audio 9 UDP/TLS/RTP/SAVPF 111") ||
           PairingClient.ValidVideo(video+video) || PairingClient.ValidVideo("v=0\r\n"))
            throw new Exception("Incorrect media scope");
        Console.WriteLine("Input parsing, release, unsupported packets and single-video SDP passed.");
    }
}
