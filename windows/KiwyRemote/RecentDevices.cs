using System.Globalization;
using System.Text.Json.Serialization;

namespace KiwyRemote;

// A manual invitation is single-use. Never turn it into a reusable device ID.
// A quick number is meaningful only at its original trusted coordinator.
internal sealed record RecentDevice(string Id,string Origin,string Number,string Label,string Tag,string Platform,string Alias,bool Favorite,
    bool Host,long LastSeen,int Count,byte[]? Thumbnail)
{
    [JsonIgnore] public string Display=>(Favorite?"★ ":"")+(Alias.Length>0?Alias:Label);
    [JsonIgnore] public string Detail=>(Number.Length==12?Grouped(Number)+" · "+Origin:"Directo por QR")+
        " · "+(Host?"Recibida":"Iniciada")+" · "+DateTimeOffset.FromUnixTimeSeconds(LastSeen).LocalDateTime.ToString("g");
    internal static string Grouped(string digits)=>string.Join(" ",digits.Chunk(4).Select(p=>new string(p)));
    internal static string Clean(string input,int max=40){
        string v=input.Trim();
        if(v.Length is 0 || v.Length>max || v.Any(c=>char.IsControl(c) || char.GetUnicodeCategory(c) is
           UnicodeCategory.Format or UnicodeCategory.LineSeparator or UnicodeCategory.ParagraphSeparator))
            throw new FormatException("Usa un nombre de 1 a "+max+" caracteres.");
        return v;
    }
}

internal static class RecentDevices
{
    public const int Capacity=60,MaxSaved=30;
    internal static RecentDevice Record(List<RecentDevice> entries,bool host,string origin,QuickPeer? peer,long now){
        string number=peer?.Number??"";
        if(peer!=null && !QuickProtocol.Match(entries,origin,peer))throw new InvalidOperationException();
        if(number.Length!=0 && (number.Length!=12 || !number.All(char.IsAsciiDigit) || origin.Length==0))
            throw new FormatException();
        var prior=number.Length==0?null:entries.Find(item=>item.Origin==origin && item.Number==number);
        var value=new RecentDevice(prior?.Id??Guid.NewGuid().ToString("N"),origin,number,peer?.Name??"Sesión por QR",peer?.Tag??"",peer?.Platform??"",
            prior?.Alias??"",prior?.Favorite??false,host,now,(prior?.Count??0)+1,prior?.Thumbnail);
        if(prior!=null)entries.Remove(prior);
        entries.Insert(0,value);
        while(entries.Count>Capacity)entries.RemoveAt(entries.FindLastIndex(d=>!d.Favorite));
        return value;
    }
}
