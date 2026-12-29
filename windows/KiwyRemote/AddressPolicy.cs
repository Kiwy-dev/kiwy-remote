using System.Text.RegularExpressions;

namespace KiwyRemote;

internal static class AddressPolicy
{
    public static Uri Parse(string input)
    {
        string raw=input.Trim();
        if (raw.Length>320 || !Regex.IsMatch(raw,
            @"\A(?:https://)?(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.){2,}ts\.net(?::7443)?(?:/(?:equipos|conectar)?)?\z",
            RegexOptions.IgnoreCase | RegexOptions.CultureInvariant,TimeSpan.FromMilliseconds(150)))
            throw new FormatException("Usa el nombre completo de Tailscale o el enlace HTTPS de Kiwy Remote.");
        var uri=new Uri(raw.StartsWith("https://",StringComparison.OrdinalIgnoreCase)?raw:"https://"+raw);
        return new Uri("https://"+uri.IdnHost+":7443/");
    }

    public static bool TryWindow(Uri origin,string link,out Uri target,out Uri? display)
    {
        target=origin;
        display=null;
        if(link.Length>400 || !Uri.TryCreate(link,UriKind.Absolute,out var uri) ||
           uri.Scheme!="https" || uri.UserInfo.Length!=0 || uri.Port!=7443 ||
           uri.Query.Length!=0 || uri.Fragment.Length!=0)return false;
        if(SameHost(origin,link) && Regex.IsMatch(link,
            @"\Ahttps://[A-Za-z0-9.-]+:7443/display/[A-Za-z0-9_-]{1,128}\z",
            RegexOptions.CultureInvariant,TimeSpan.FromMilliseconds(150))){
            display=uri;
            return true;
        }
        try{target=Parse(link);return true;}
        catch(FormatException){return false;}
    }

    public static bool SameHost(Uri origin,string value) =>
        Uri.TryCreate(value,UriKind.Absolute,out var uri) && uri.Scheme=="https" &&
        uri.Port==origin.Port && uri.IdnHost==origin.IdnHost && uri.UserInfo.Length==0;
}
