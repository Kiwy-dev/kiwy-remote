namespace KiwyRemote;

internal record Grant(string Self,string Node,string Label,string Generation,long Until)
{
    public bool FilesOnly {get; init;}
    public bool Remember => Generation!="-";
    public string Description => FilesOnly ? $"{Label}   ·   solo carpeta (temporal)" : Remember ?
        $"{Label}   ·   hasta {DateTimeOffset.FromUnixTimeSeconds(Until).ToLocalTime():dd MMM HH:mm}" :
        $"{Label}   ·   solo esta vez";
    static bool Id(string s)=> s is {Length:>0 and <=96} && s.All(c=>char.IsAsciiLetterOrDigit(c) || c=='_' || c=='-');
    public bool Valid(string host,long now) =>
        Id(host) && Self==host && Id(Node) && Node!=host && Label is {Length:>0 and <=320} &&
        (!Remember || !FilesOnly && Generation is {Length:32} && Generation.All(char.IsAsciiHexDigit)) &&
        Until>now && Until<=now+30*86400;
    public string Line => FormattableString.Invariant($"{Node} {(FilesOnly?"files":Generation)} {Until}");
    public static Grant Create(string host,string node,string label,bool keep,long now) =>
        new(host,node,label,keep?Guid.NewGuid().ToString("N"):"-",now+(keep?30:1)*86400);
    public static Grant[] Select(IEnumerable<Grant> grants,string host,IEnumerable<string> ids,long now) {
        var known=ids.ToHashSet(StringComparer.Ordinal);
        return grants.Where(g=>g!=null && g.Valid(host,now) && known.Contains(g.Node))
            .DistinctBy(g=>g.Node).Take(16).ToArray();
    }
}
