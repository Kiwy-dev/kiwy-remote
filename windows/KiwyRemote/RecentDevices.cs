using System.Globalization;
using System.Text.Json.Serialization;

namespace KiwyRemote;

// This permission only admits a Quick call. It is local to the recipient
// and never grants capture, input or file access.
internal sealed record AutoAccept(string Origin,string PeerTag,string LocalNumber,string LocalTag);
internal enum IncomingDecision {Ask,Accept,Reject}

// A manual invitation is single-use. Never turn it into a reusable device ID.
// A quick number is meaningful only at its original trusted coordinator.
internal sealed record RecentDevice(string Id,string Origin,string Number,string Label,string Tag,string Platform,string Alias,bool Favorite,
    bool Host,long LastSeen,int Count,byte[]? Thumbnail,AutoAccept? Permission=null)
{
    [JsonIgnore] public string Display=>(Favorite?"★ ":"")+(Alias.Length>0?Alias:Label)+
        (Permission==null?"":" · Aceptación automática");
    [JsonIgnore] public bool Reconnectable=>Number.Length==12;
    [JsonIgnore] public string Detail=>(Reconnectable?Grouped(Number)+" · "+PlatformLabel:"Invitación QR")+
        " · "+(Host?"Recibida":"Iniciada")+" · "+DateTimeOffset.FromUnixTimeSeconds(LastSeen).LocalDateTime.ToString("g");
    [JsonIgnore] public string PlatformLabel=>Platform switch {"macos"=>"Mac","android"=>"Android","windows"=>"Windows",_=>"Equipo"};
    internal RecentDevice SetFavorite(bool saved)=>this with{
        Favorite=saved,Permission=saved?Permission:null,Thumbnail=saved?Thumbnail:null
    };
    internal RecentDevice Authorize(string origin,string localNumber,string localTag){
        if(!Favorite || Count<1 || Origin!=origin || origin.Length==0 || Number==localNumber ||
           Number!=QuickProtocol.FromTag(Tag) || localNumber!=QuickProtocol.FromTag(localTag))
            throw new InvalidOperationException();
        return this with{Permission=new AutoAccept(origin,Tag,localNumber,localTag)};
    }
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
    internal static IEnumerable<RecentDevice> List(IEnumerable<RecentDevice> all,bool directory,string query,bool saved,bool automatic){
        if(!directory)return all.OrderByDescending(d=>d.LastSeen).Take(5);
        string term=query.Trim(),digits=term.Replace(" ","").Replace("-","");
        return all.Where(d=>(!saved || d.Favorite) && (!automatic || d.Permission!=null) &&
            (term.Length==0 || d.Label.Contains(term,StringComparison.OrdinalIgnoreCase) ||
             d.Alias.Contains(term,StringComparison.OrdinalIgnoreCase) ||
             digits.Length>0 && d.Number.Contains(digits,StringComparison.Ordinal)))
            .OrderByDescending(d=>d.Favorite).ThenByDescending(d=>d.LastSeen);
    }
    internal static IncomingDecision Decide(List<RecentDevice> entries,string origin,QuickPeer peer,
        string localNumber,string localTag,bool listening){
        // Only a pinned, verified number in this exact service can use the exception.
        if(!QuickProtocol.Hex(peer.Tag,64) || !QuickProtocol.Hex(localTag,64) ||
           QuickProtocol.FromTag(peer.Tag)!=peer.Number || QuickProtocol.FromTag(localTag)!=localNumber ||
           peer.Number==localNumber || origin.Length==0)return IncomingDecision.Reject;
        var matches=entries.Where(d=>d.Origin==origin && d.Number==peer.Number).ToArray();
        if(matches.Length==0)return IncomingDecision.Ask;
        if(matches.Length!=1 || matches[0].Tag!=peer.Tag)return IncomingDecision.Reject;
        var saved=matches[0];
        if(saved.Permission is not {} permit || !saved.Favorite || saved.Count<1)return IncomingDecision.Ask;
        if(permit.Origin!=origin || permit.PeerTag!=peer.Tag || permit.LocalNumber!=localNumber ||
           permit.LocalTag!=localTag)return IncomingDecision.Reject;
        return listening?IncomingDecision.Accept:IncomingDecision.Ask;
    }
    internal static RecentDevice Record(List<RecentDevice> entries,bool host,string origin,QuickPeer? peer,long now){
        string number=peer?.Number??"";
        if(peer!=null && !QuickProtocol.Match(entries,origin,peer))throw new InvalidOperationException();
        if(number.Length!=0 && (number.Length!=12 || !number.All(char.IsAsciiDigit) || origin.Length==0))
            throw new FormatException();
        var prior=number.Length==0?null:entries.Find(item=>item.Origin==origin && item.Number==number);
        var value=new RecentDevice(prior?.Id??Guid.NewGuid().ToString("N"),origin,number,peer?.Name??"Sesión por QR",peer?.Tag??"",peer?.Platform??"",
            prior?.Alias??"",prior?.Favorite??false,host,now,(prior?.Count??0)+1,prior?.Thumbnail,prior?.Favorite==true?prior.Permission:null);
        if(prior!=null)entries.Remove(prior);
        entries.Insert(0,value);
        while(entries.Count>Capacity)entries.RemoveAt(entries.FindLastIndex(d=>!d.Favorite));
        return value;
    }
}
