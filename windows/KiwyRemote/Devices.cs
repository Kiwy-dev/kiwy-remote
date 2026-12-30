using System.Net.Http;
using System.Windows;
using System.Windows.Controls;

namespace KiwyRemote;

public partial class MainWindow {
    static readonly HttpClient portal=new(new HttpClientHandler{
        AllowAutoRedirect=false,UseCookies=false,UseProxy=false
    }){Timeout=TimeSpan.FromSeconds(4),MaxResponseContentBufferSize=65536};
    CancellationTokenSource? scanning;
    Peer[] snapshot=[];
    long lastScan;

    void Reflow(object sender,SizeChangedEventArgs e){
        bool wide=e.NewSize.Width>=790;
        SideWidth.Width=new GridLength(wide ? Math.Min(420,e.NewSize.Width*.42) : 0);
        Grid.SetRow(ToolsPanel,wide?0:1);Grid.SetColumn(ToolsPanel,wide?1:0);
        ToolsPanel.Margin=new Thickness(wide?18:0,0,0,0);
    }
    void OpenSelected(object sender,System.Windows.Input.MouseButtonEventArgs e){
        if(e.OriginalSource is TextBlock { DataContext:string url }){
            Address.Text=url;Connect(sender,e);
        }
    }
    void OpenFavorite(object sender,RoutedEventArgs e){
        if(sender is Button {DataContext:string url}){Address.Text=url;Connect(sender,e);}
    }
    void SavePeer(object sender,RoutedEventArgs e){
        if(sender is Button {DataContext:Peer peer}){Address.Text=peer.DNS;Save(sender,e);}
    }
    void ConnectPeer(object sender,RoutedEventArgs e){
        if(sender is Button {DataContext:Peer peer}){Address.Text=peer.DNS;Connect(sender,e);}
    }
    internal void OpenTailnetPeer(object sender,RoutedEventArgs e){
        if(!closing && DevicesTab.IsSelected && Quick.CanConnect && local!=null &&
           sender is Button {DataContext:Peer {Online:true,PortalConfirmed:true} peer} && Nearby.Items.Contains(peer))
            ConnectPeer(sender,e);
    }
    internal void OpenTailnetPermissions(object sender,RoutedEventArgs e){
        bool Available()=>!closing && DevicesTab.IsSelected && Quick.CanConnect && local!=null && sender is Button {IsVisible:true};
        if(!Available())return;
        if(Quick.InUse && !Confirm("Al abrir los permisos de Tailscale dejarás de recibir llamadas por número. ¿Continuar?"))return;
        if(Available())ShowShare(sender,e);
    }
    void ShowOffline(){
        scanning?.Cancel();snapshot=[];Nearby.ItemsSource=null;
        Quick.SetTailnet(null);
        NetworkBadge.Text="Sin conexión";
        NetworkHint.Text="Abre Tailscale en ambos equipos y activa la conexión.";
        NetworkTime.Text="Reintentando automáticamente…";
    }
    static async Task<Peer> Probe(Peer peer,CancellationToken token){
        if(!peer.Online)return peer with{Availability="Sin conexión"};
        try{
            var url=new Uri(AddressPolicy.Parse(peer.DNS),"equipos");
            var page=await portal.GetStringAsync(url,token);
            if(page.Contains("Kiwy Remote</title>") && page.Contains("/equipos.js"))
                return peer with{PortalConfirmed=true,Availability="Kiwy disponible"};
        }catch(Exception ex) when(ex is HttpRequestException or OperationCanceledException or FormatException){}
        return peer with{Availability="En VPN · Verifica el permiso en Kiwy"};
    }
    async void ShowPeers(List<Peer> rows,bool force){
        NetworkBadge.Text="●  Tailscale conectado";
        var computers=rows.Where(p=>p.DNS.Length>0 && p.OS.ToLowerInvariant() is "windows" or "macos" or "linux")
            .OrderByDescending(p=>p.Online).ThenBy(p=>p.Name).ToArray();
        var changed=!snapshot.SequenceEqual(computers);
        if(!force && !changed && Environment.TickCount64-lastScan<14000)return;
        lastScan=Environment.TickCount64;
        scanning?.Cancel();
        using var scan=new CancellationTokenSource();
        scanning=scan;
        try{
            snapshot=computers;
            if(changed){
                Nearby.ItemsSource=computers;
                Quick.SetTailnet(null);
            }
            NetworkHint.Text=computers.Length==0?"Abre Tailscale en la otra computadora para verla aquí.":"Para conectar, abre Kiwy en el otro equipo y autoriza esta PC.";
            NetworkTime.Text="Buscando equipos…";
            var results=new Peer[computers.Length];
            await Parallel.ForEachAsync(Enumerable.Range(0,computers.Length),
                new ParallelOptions{MaxDegreeOfParallelism=6,CancellationToken=scan.Token},
                async (index,token)=>results[index]=await Probe(computers[index],token));
            if(scan.IsCancellationRequested || closing)return;
            var ordered=results.OrderByDescending(p=>p.PortalConfirmed).ToArray();
            if(!Nearby.Items.Cast<Peer>().SequenceEqual(ordered))Nearby.ItemsSource=ordered;
            Quick.SetTailnet(ordered.Where(p=>p.Online && p.PortalConfirmed).ToArray());
            NetworkTime.Text=$"Actualización automática   ·   {DateTime.Now:HH:mm:ss}";
        }catch(OperationCanceledException){}
        catch(Exception){
            if(!scan.IsCancellationRequested){
                Quick.SetTailnet(null);
                NetworkTime.Text="No se pudo verificar Kiwy. Se volverá a intentar.";
            }
        }
        finally{if(scanning==scan)scanning=null;}
    }
}
