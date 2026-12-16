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

    public static bool SameHost(Uri origin,string value) =>
        Uri.TryCreate(value,UriKind.Absolute,out var uri) && uri.Scheme=="https" &&
        uri.Port==origin.Port && uri.IdnHost==origin.IdnHost && uri.UserInfo.Length==0;
}
