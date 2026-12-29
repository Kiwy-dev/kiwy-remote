using System.Net;
using System.Net.NetworkInformation;
using KiwyRemote;

internal static class DirectIPv4Checks
{
    internal static void Run(){
        static void Check(bool ok){if(!ok)throw new Exception("Direct IPv4 opt-in policy");}
        const NetworkInterfaceType ethernet=NetworkInterfaceType.Ethernet;
        const OperationalStatus up=OperationalStatus.Up;
        Check(DirectIPv4.Eligible(ethernet,up,"Ethernet Intel"));
        Check(DirectIPv4.Eligible(NetworkInterfaceType.Wireless80211,up,"Wi-Fi Intel"));
        Check(!DirectIPv4.Eligible(ethernet,OperationalStatus.Down,"Ethernet"));
        foreach(var type in new[]{NetworkInterfaceType.Tunnel,NetworkInterfaceType.Loopback,NetworkInterfaceType.Ppp})
            Check(!DirectIPv4.Eligible(type,up,"Ethernet"));
        foreach(var name in new[]{"vEthernet (WSL)","Tailscale","VPN","TAP-Windows","Hyper-V","VMware","WireGuard"})
            Check(!DirectIPv4.Eligible(ethernet,up,name));
        IPAddress[] gateway=[IPAddress.Parse("192.168.1.1")],home=[IPAddress.Parse("192.168.1.4")];
        foreach(string ip in new[]{"192.168.1.4","10.1.2.3","172.16.1.2","172.31.1.2"})
            Check(DirectIPv4.Select([(gateway,[IPAddress.Parse(ip)])])==ip);
        foreach(string ip in new[]{"172.15.1.1","172.32.1.1","100.64.1.4","127.0.0.1","169.254.4.1","203.0.113.5","::1"})
            Check(DirectIPv4.Select([(gateway,[IPAddress.Parse(ip)])])==null);
        Check(DirectIPv4.Select([([],home),([IPAddress.Any,IPAddress.IPv6Loopback],home)])==null);
        Check(DirectIPv4.Select([(gateway,home),(gateway,home)])==null);
        Check(DirectIPv4.Select([(gateway,[..home,IPAddress.Parse("10.0.0.1")])])==null);
        Console.WriteLine("Direct IPv4 private ranges, interface filters, gateway and ambiguity checks passed");
    }
}
