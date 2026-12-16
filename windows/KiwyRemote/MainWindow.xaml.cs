using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media.Imaging;
using QRCoder;

namespace KiwyRemote;

public partial class MainWindow : Window
{
    record Peer(string Id,string Name,string IP) {
        public string Description=>$"{Name}  ·  {IP}";
    }
    static readonly string Folder=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"KiwyRemote");
    static readonly string Links=Path.Combine(Folder,"equipment.txt");
    string self="";
    Uri? local;
    Process? engine;
    bool refreshing;

    public MainWindow()
    {
        InitializeComponent();
        Loaded+=(_,e)=>{
            try{
                if(File.Exists(Links)) foreach(var row in File.ReadLines(Links).Take(200)){
                    try{Saved.Items.Add(AddressPolicy.Parse(row).AbsoluteUri);}catch(FormatException){}
                }
            }catch(Exception){Status.Text="No se pudieron leer los enlaces.";}
            Refresh(this,e);
        };
        Closing+=(_,_)=>StopSharing();
    }
    void Choose(object sender,SelectionChangedEventArgs args){
        if(Saved.SelectedItem is string item)Address.Text=item;
    }
    void WriteLinks(){
        try{
            Directory.CreateDirectory(Folder);
            File.WriteAllLines(Links,Saved.Items.Cast<string>());
            Status.Text="Enlaces actualizados en esta PC.";
        }catch(Exception){Status.Text="No se pudieron guardar los cambios.";}
    }
    void Save(object sender,RoutedEventArgs args){
        try{
            var url=AddressPolicy.Parse(Address.Text).AbsoluteUri;
            if(!Saved.Items.Contains(url))Saved.Items.Add(url);
            Saved.SelectedItem=url;WriteLinks();
        }catch(FormatException e){Status.Text=e.Message;}
    }
    void Remove(object sender,RoutedEventArgs args){
        if(Saved.SelectedIndex<0)return;
        Saved.Items.RemoveAt(Saved.SelectedIndex);Address.Clear();WriteLinks();
    }
    void AddressKey(object sender,KeyEventArgs e){
        if(e.Key==Key.Enter)Connect(sender,e);
    }
    void Connect(object sender,RoutedEventArgs args){
        try{new Viewer(AddressPolicy.Parse(Address.Text),Folder){Owner=this}.Show();}
        catch(FormatException e){Status.Text=e.Message;}
    }
    static string Field(JsonElement node,string key)=>node.TryGetProperty(key,out var value)?value.ToString():"";
    async void Refresh(object sender,RoutedEventArgs args){
        if(refreshing || engine!=null)return;
        refreshing=true;Start.IsEnabled=false;local=null;Peers.ItemsSource=null;
        Status.Text="Consultando Tailscale…";
        try{
            string exe=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),"Tailscale","tailscale.exe");
            using var cli=Process.Start(new ProcessStartInfo(exe,"status --json"){
                UseShellExecute=false,CreateNoWindow=true,RedirectStandardOutput=true,StandardOutputEncoding=Encoding.UTF8
            })!;
            using var timer=new CancellationTokenSource(TimeSpan.FromSeconds(10));
            string data=await cli.StandardOutput.ReadToEndAsync(timer.Token);
            await cli.WaitForExitAsync(timer.Token);
            using var document=JsonDocument.Parse(data);
            var root=document.RootElement;
            if(Field(root,"BackendState")!="Running")throw new InvalidOperationException();
            var me=root.GetProperty("Self");
            self=Field(me,"ID");
            local=AddressPolicy.Parse(Field(me,"DNSName").TrimEnd('.'));
            var rows=new List<Peer>();
            foreach(var entry in root.GetProperty("Peer").EnumerateObject()){
                var node=entry.Value;
                string id=Field(node,"ID");
                if(id=="" || id==self || !node.TryGetProperty("Online",out var on) || !on.GetBoolean())continue;
                var ip=node.GetProperty("TailscaleIPs").EnumerateArray().FirstOrDefault().ToString();
                if(ip.Length!=0)rows.Add(new Peer(id,Field(node,"HostName"),ip));
            }
            Peers.ItemsSource=rows.OrderBy(p=>p.Name).ToArray();
            Peers.SelectedIndex=-1;
            Start.IsEnabled=self!="" && rows.Count>0;
            Status.Text=$"Tailscale conectado   ·   {rows.Count} dispositivos en línea";
        }catch(Exception){Status.Text="Conecta Tailscale y revisa MagicDNS. Después pulsa Actualizar.";}
        finally{refreshing=false;}
    }
    async void Share(object sender,RoutedEventArgs e){
        if(engine!=null || local==null)return;
        if(Peers.SelectedItem is not Peer peer){Status.Text="Elige un dispositivo para compartir.";return;}
        if(MessageBox.Show(this,$"¿Permitir que {peer.Description} controle esta PC, reciba audio y transfiera archivos hasta que dejes de compartir? Se usará Tailscale Serve en el puerto 7443.",
            "Autorizar dispositivo",MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No)!=MessageBoxResult.Yes)return;
        Process? child=null;
        try{
            child=Process.Start(new ProcessStartInfo(Path.Combine(AppContext.BaseDirectory,"KiwyHost.exe")){
                UseShellExecute=false,CreateNoWindow=true,RedirectStandardInput=true,RedirectStandardOutput=true,
                StandardInputEncoding=new UTF8Encoding(false)
            })!;
            engine=child;
            Start.Visibility=Visibility.Collapsed;Stop.Visibility=Visibility.Visible;Peers.IsEnabled=false;
            Sharing.Text="Iniciando el anfitrión…";
            child.StandardInput.WriteLine(self);child.StandardInput.WriteLine(peer.Id);child.StandardInput.Flush();
            using var timer=new CancellationTokenSource(TimeSpan.FromSeconds(35));
            var result=await child.StandardOutput.ReadLineAsync(timer.Token);
            if(engine!=child)return;
            if(result!="READY")throw new InvalidOperationException();
            using var qr=QRCodeGenerator.GenerateQrCode(local.AbsoluteUri,QRCodeGenerator.ECCLevel.M);
            using var render=new PngByteQRCode(qr);
            using var png=new MemoryStream(render.GetGraphic(9));
            var bitmap=new BitmapImage();bitmap.BeginInit();bitmap.CacheOption=BitmapCacheOption.OnLoad;
            bitmap.StreamSource=png;bitmap.EndInit();
            Code.Source=bitmap;Code.Visibility=Link.Visibility=Visibility.Visible;Link.Text=local.AbsoluteUri;
            Sharing.Text="Compartiendo con "+peer.Description;
            await child.WaitForExitAsync();
            if(engine==child){StopSharing();Status.Text="El anfitrión se detuvo. Comprueba la VPN.";}
        }catch(Exception){
            if(engine!=child)return;
            StopSharing();Status.Text="No se pudo compartir. Revisa HTTPS, el puerto 7443 y KiwyHost.exe.";
        }
    }
    void End(object sender,RoutedEventArgs args)=>StopSharing();
    void StopSharing(){
        var child=engine;engine=null;
        if(child!=null){
            try{
                child.StandardInput.Close();
                if(!child.WaitForExit(1800))child.Kill(true);
            }catch(InvalidOperationException){}
            finally{child.Dispose();}
        }
        Code.Source=null;Link.Clear();Code.Visibility=Link.Visibility=Stop.Visibility=Visibility.Collapsed;
        Peers.IsEnabled=true;Start.Visibility=Visibility.Visible;Sharing.Text="Sin compartir";
    }
}
