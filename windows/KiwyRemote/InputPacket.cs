using System.Buffers.Binary;
using System.Text;
using System.Text.Json;

namespace KiwyRemote;

// Only the Kiwy pointer/key protocol is accepted. No clipboard or system commands.
internal readonly record struct InputPacket(int Tag,int X=0,int Y=0,int Button=0,float Dx=0,float Dy=0,string Text="")
{
    public static InputPacket Parse(JsonElement message){
        if(message.TryGetProperty("text",out var text)){
            using var json=JsonDocument.Parse(text.GetString()!);
            var value=json.RootElement;
            var type=value.GetProperty("type").GetString();
            if(type=="release")return new(0);
            if(type=="text" && value.GetProperty("text").GetString() is { Length:>0 and <=512 } s &&
               !s.Any(char.IsControl))return new(7,Text:s);
            throw new FormatException();
        }
        var bytes=message.GetProperty("packet").GetBytesFromBase64();
        if(bytes.Length is <4 or >96)throw new FormatException();
        int tag=bytes[0];
        if(tag is 5 or 6 && bytes.Length==bytes[3]+4 && bytes[3] is >0 and <40){
            string code=Encoding.ASCII.GetString(bytes,4,bytes[3]);
            if(code.All(char.IsAsciiLetterOrDigit))return new(tag,Text:code);
            throw new FormatException();
        }
        if(bytes.Length!=(tag switch{1=>10,2 or 3=>11,4=>15,_=>0}))throw new FormatException();
        int start=tag==1?2:3;
        var x=BinaryPrimitives.ReadUInt16LittleEndian(bytes.AsSpan(start));
        var y=BinaryPrimitives.ReadUInt16LittleEndian(bytes.AsSpan(start+2));
        if(tag==4){
            float dx=BinaryPrimitives.ReadSingleLittleEndian(bytes.AsSpan(7)),dy=BinaryPrimitives.ReadSingleLittleEndian(bytes.AsSpan(11));
            if(!float.IsFinite(dx) || !float.IsFinite(dy))throw new FormatException();
            return new(tag,x,y,Dx:Math.Clamp(dx,-1200,1200),Dy:Math.Clamp(dy,-1200,1200));
        }
        if(tag!=1 && bytes[2]>2)throw new FormatException();
        return new(tag,x,y,tag==1?0:bytes[2]);
    }
}
