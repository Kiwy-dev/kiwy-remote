using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;

namespace KiwyRemote;

// Read local adapter metadata only after a per-session opt-in. No network probe.
internal static class DirectIPv4
{
    static readonly string[] Excluded=[
        "virtual","vethernet","vpn","tailscale","tunnel","wireguard","wintun","tap-","tun-",
        "zeroTier","hamachi","hyper-v","vmware","vbox","docker","wsl","loopback","bridge",
        "bluetooth","pseudo","anyconnect","globalprotect","nordlynx","softether","fortinet"
    ];
    internal static bool Eligible(NetworkInterfaceType type,OperationalStatus status,string label)=>
        status==OperationalStatus.Up && type is NetworkInterfaceType.Ethernet or NetworkInterfaceType.Wireless80211 &&
        !Excluded.Any(value=>label.Contains(value,StringComparison.OrdinalIgnoreCase));

    static bool Private(IPAddress ip)=>ip.AddressFamily==AddressFamily.InterNetwork &&
        ip.GetAddressBytes() is [10,_,_,_] or [172,>=16 and <=31,_,_] or [192,168,_,_];

    internal static string? Select(IEnumerable<(IPAddress[] Gateways,IPAddress[] Addresses)> networks){
        string? selected=null;
        foreach(var (gateways,addresses) in networks){
            if(!gateways.Any(ip=>ip.AddressFamily==AddressFamily.InterNetwork && !IPAddress.IsLoopback(ip)
                && ip.GetAddressBytes()[0] is >0 and <224))continue;
            foreach(var ip in addresses.Where(Private)){
                if(selected!=null)return null;
                selected=ip.ToString();
            }
        }
        return selected;
    }
    internal static string? Read(){
        try{
            var adapters=NetworkInterface.GetAllNetworkInterfaces()
                .Where(n=>Eligible(n.NetworkInterfaceType,n.OperationalStatus,n.Name+" "+n.Description)
                    && !n.IsReceiveOnly && n.Supports(NetworkInterfaceComponent.IPv4));
            return Select(adapters.Select(n=>{
                var props=n.GetIPProperties();
                return (props.GatewayAddresses.Select(g=>g.Address).ToArray(),
                    props.UnicastAddresses.Select(u=>u.Address).ToArray());
            }));
        }catch(NetworkInformationException){return null;}
        catch(NotSupportedException){return null;}
        catch(UnauthorizedAccessException){return null;}
    }
}
