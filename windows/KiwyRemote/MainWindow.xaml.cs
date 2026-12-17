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
    record Peer(string Id,string Name,string IP,string DNS,string OS,bool Online) {
        public string Platform=>$"{OS}  ·  {IP}";
        public string Availability {get;init;}="Verificando Kiwy…";
        public string Tone=>Availability=="Kiwy disponible"?"#087259":"#61747D";
        public string Description=>$"{Name}  ·  {IP}";
    }
    static readonly string Folder=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"KiwyRemote");
    static readonly string Links=Path.Combine(Folder,"equipment.txt");
    string self="";
    Uri? local;
    Process? engine;
    bool refreshing,closing,ready;
    readonly bool startup=Environment.GetCommandLineArgs().Contains("--startup");
    bool resumePending;
    int attempts;
    readonly System.Windows.Threading.DispatcherTimer timer=new(){Interval=TimeSpan.FromSeconds(15)};
    readonly List<Grant> grants=new();
    static long Now=>DateTimeOffset.UtcNow.ToUnixTimeSeconds();

    public MainWindow()
    {
        InitializeComponent();
        Machine.Text=Environment.MachineName;
        VersionBadge.Text="Windows  ·  "+typeof(MainWindow).Assembly.GetName().Version!.ToString(3);
        SetupExchange();
        ReadSettings();
        if(startup && Startup.IsChecked==true){
            WindowState=WindowState.Minimized;
            resumePending=true;
        }
        Activated+=(_,_)=>ReadSettings();
        timer.Tick+=(_,e)=>{
            if(closing || refreshing)return;
            if(grants.Any(g=>g.Until<=Now)){
                StopSharing();
                grants.RemoveAll(g=>g.Until<=Now);
                SaveGrants();Status.Text="Venció un permiso. Revisa los equipos autorizados.";
            }
            if(resumePending && engine==null){
                if(attempts++<20)Refresh(this,new RoutedEventArgs());
                else{resumePending=false;UpdateControls();}
            }
        };
        timer.Start();
        Loaded+=(_,e)=>{
            try{
                if(File.Exists(Links)) foreach(var row in File.ReadLines(Links).Take(200)){
                    try{Saved.Items.Add(AddressPolicy.Parse(row).AbsoluteUri);}catch(FormatException){}
                }
            }catch(Exception){Status.Text="No se pudieron leer los enlaces.";}
            Refresh(this,e);
            WatchNetwork();
            if(!startup && !File.Exists(Path.Combine(Folder,"welcome-v1")))Guide(this,e);
            if(!closing)StartUpdates();
        };
        Closing+=(_,_)=>{closing=true;StopUpdates();scanning?.Cancel();try{watch?.Kill();}catch(InvalidOperationException){}timer.Stop();StopSharing();};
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
        if(sender is not Button { DataContext:string url })return;
        Saved.Items.Remove(url);
        if(Address.Text==url)Address.Clear();
        WriteLinks();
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
        if(refreshing || closing)return;
        var background=sender==timer;
        refreshing=true;
        if(!background)Status.Text="Consultando Tailscale…";
        try{
            string exe=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),"Tailscale","tailscale.exe");
            using var cli=Process.Start(new ProcessStartInfo(exe,"status --json"){
                UseShellExecute=false,CreateNoWindow=true,RedirectStandardOutput=true,StandardOutputEncoding=Encoding.UTF8
            })!;
            using var timer=new CancellationTokenSource(TimeSpan.FromSeconds(10));
            string data=await cli.StandardOutput.ReadToEndAsync(timer.Token);
            await cli.WaitForExitAsync(timer.Token);
            using var document=JsonDocument.Parse(data);
            if(closing)return;
            var root=document.RootElement;
            if(Field(root,"BackendState")!="Running")throw new InvalidOperationException();
            var me=root.GetProperty("Self");
            var idNow=Field(me,"ID");
            var addressNow=AddressPolicy.Parse(Field(me,"DNSName").TrimEnd('.'));
            if(self!=idNow || local!=addressNow){
                StopSharing();grants.Clear();self=idNow;local=addressNow;
            }
            var rows=new List<Peer>();
            foreach(var entry in root.GetProperty("Peer").EnumerateObject()){
                var node=entry.Value;
                string id=Field(node,"ID");
                if(id=="" || id==self)continue;
                bool online=node.TryGetProperty("Online",out var on) && on.ValueKind==JsonValueKind.True;
                var ip=node.GetProperty("TailscaleIPs").EnumerateArray().FirstOrDefault().ToString();
                if(ip.Length!=0)rows.Add(new Peer(id,Field(node,"HostName"),ip,Field(node,"DNSName").TrimEnd('.'),Field(node,"OS"),online));
            }
            BindPeers(Peers,rows.Where(p=>p.Online).OrderBy(p=>p.Name));
            ShowPeers(rows,!background);
            if(!background || Status.Text.StartsWith("Comprueba") || Status.Text.StartsWith("Tailscale"))
                Status.Text=$"Tailscale conectado   ·   {Peers.Items.Count} dispositivos en línea";
            if(engine!=null || grants.Count>0){UpdateControls();return;}
            var known=root.GetProperty("Peer").EnumerateObject().Select(p=>Field(p.Value,"ID")).ToArray();
            var restored=Grant.Select(Profile.Load(),self,known,Now);
            grants.Clear();grants.AddRange(restored);
            UpdateControls();
            if(resumePending && !Profile.Startup)resumePending=false;
            if(resumePending && restored.Length>0){
                resumePending=false;
                _=Launch();
            }
        }catch(Exception){
            Peers.ItemsSource=null;ShowOffline();
            Resume.IsEnabled=Files.IsEnabled=Start.IsEnabled=false;
            Status.Text="Comprueba Tailscale, MagicDNS y tu perfil local. Volveremos a buscar automáticamente.";
        }
        finally{refreshing=false;}
    }
    void UpdateControls(){
        if(!Trusted.Items.Cast<Grant>().SequenceEqual(grants))Trusted.ItemsSource=grants.ToArray();
        Files.IsEnabled=Start.IsEnabled=local!=null && self!="" && Peers.Items.Count>0 && (engine==null || ready);
        Resume.IsEnabled=local!=null && engine==null && grants.Count>0;
        Stop.Visibility=engine!=null || resumePending?Visibility.Visible:Visibility.Collapsed;
    }
    bool SaveGrants(){
        UpdateControls();
        try{
            Profile.Save(grants);
            if(!grants.Any(g=>g.Remember) && Profile.Startup){Profile.Startup=false;ReadSettings();}
            return true;
        }catch(Exception){
            try{if(Profile.Startup)Profile.Startup=false;}catch(Exception){}
            ReadSettings();
            Status.Text="No se pudieron guardar los permisos. Se detuvo el acceso. Revisa el inicio automático.";
            return false;
        }
    }
    async void Share(object sender,RoutedEventArgs e){
        if(local==null)return;
        if(Peers.SelectedItem is not Peer peer){Status.Text="Elige un dispositivo para compartir.";return;}
        bool files=sender==Files;
        if(files && !Directory.Exists(ExchangePath.Text)){Status.Text="Elige una carpeta válida en Ajustes.";return;}
        bool keep=!files && Remember.IsChecked==true;
        var grant=Grant.Create(self,peer.Id,peer.Description,keep,Now) with { FilesOnly=files };
        if(!grant.Valid(self,Now) || grants.Count>=16 && grants.All(g=>g.Node!=peer.Id)){
            Status.Text="No se pudo agregar. Comprueba el equipo y el límite de 16 autorizaciones.";return;
        }
        string duration=keep?"durante 30 días":"solo esta vez (máximo 24 horas)";
        if(!Confirm(files ? $"¿Permitir a {peer.Description} leer y agregar archivos en {ExchangePath.Text} durante esta sesión (máximo 24 h)? Se reiniciarán las conexiones y se mantendrán los otros permisos." : $"¿Autorizar a {peer.Description} {duration}? Podrá controlar tu escritorio, escuchar audio y transferir archivos. También tendrán acceso los demás equipos de la lista. Se reiniciarán las conexiones activas."))return;
        resumePending=false;
        StopSharing();
        grants.RemoveAll(g=>g.Node==peer.Id);
        grants.Add(grant);
        Remember.IsChecked=false;
        if(SaveGrants())await Launch();
    }
    async void ResumeSharing(object sender,RoutedEventArgs e){
        if(engine!=null || local==null || grants.Count==0)return;
        if(!Confirm("¿Compartir con los equipos de la lista de autorizados? Podrán controlar esta PC, oír audio y transferir archivos."))return;
        resumePending=false;
        await Launch();
    }
    void Revoke(object sender,RoutedEventArgs e){
        if(Trusted.SelectedItem is not Grant grant){Status.Text="Selecciona el dispositivo al que quieres retirar el acceso.";return;}
        if(!Confirm($"¿Retirar acceso a {grant.Label}? Se cerrarán las conexiones actuales."))return;
        resumePending=false;StopSharing();grants.Remove(grant);
        if(SaveGrants()) Status.Text="Permiso retirado. Puedes reanudar con los demás equipos.";
    }
    void ForgetSessions(object sender,RoutedEventArgs e){
        if(!Confirm("¿Cerrar todas las sesiones y detener el acceso? Los equipos recordados tendrán que iniciar sesión de nuevo."))return;
        End(sender,e);
        for(int i=0;i<grants.Count;i++)grants[i]=grants[i] with{Generation=Guid.NewGuid().ToString("N")};
        if(SaveGrants())Status.Text="Sesiones cerradas.";
    }
    async Task Launch(){
        if(engine!=null || closing || local==null || grants.Count==0 || grants.Any(g=>!g.Valid(self,Now)))return;
        Process? child=null;
        try{
            child=Process.Start(new ProcessStartInfo(Path.Combine(AppContext.BaseDirectory,"KiwyHost.exe")){
                UseShellExecute=false,CreateNoWindow=true,RedirectStandardInput=true,RedirectStandardOutput=true,
                Environment={["KIWY_EXCHANGE"]=ExchangePath.Text},StandardInputEncoding=new UTF8Encoding(false)
            })!;
            engine=child;
            UpdateControls();
            Sharing.Text="Iniciando el anfitrión…";
            child.StandardInput.WriteLine(self);
            child.StandardInput.WriteLine(WindowsIdentity());
            foreach(var grant in grants)child.StandardInput.WriteLine(grant.Line);
            child.StandardInput.WriteLine();child.StandardInput.Flush();
            using var timeout=new CancellationTokenSource(TimeSpan.FromSeconds(35));
            var result=await child.StandardOutput.ReadLineAsync(timeout.Token);
            if(engine!=child)return;
            if(result!="READY")throw new InvalidOperationException();
            using var qr=QRCodeGenerator.GenerateQrCode(local.AbsoluteUri,QRCodeGenerator.ECCLevel.M);
            using var render=new PngByteQRCode(qr);
            using var png=new MemoryStream(render.GetGraphic(9));
            var bitmap=new BitmapImage();bitmap.BeginInit();bitmap.CacheOption=BitmapCacheOption.OnLoad;
            bitmap.StreamSource=png;bitmap.EndInit();
            Code.Source=bitmap;Invitation.Visibility=Visibility.Visible;Link.Text=local.AbsoluteUri;
            Sharing.Text=$"Compartiendo por Tailscale   ·   {grants.Count} dispositivo(s) con permiso";
            ready=true;UpdateControls();
            while(await child.StandardOutput.ReadLineAsync() is string line){
                if(engine==child && (line is "SEND" or "RECEIVE"))TransferNotice(line=="SEND");
            }
            await child.WaitForExitAsync();
            if(engine==child){StopSharing();Status.Text="El anfitrión se detuvo. Comprueba la VPN.";}
        }catch(Exception){
            if(engine!=child)return;
            StopSharing();Status.Text="No se pudo compartir. Revisa HTTPS, el puerto 7443 y KiwyHost.exe.";
        }
    }
    void End(object sender,RoutedEventArgs args){
        resumePending=false;StopSharing();
        grants.RemoveAll(g=>!g.Remember);
        try{if(Profile.Startup)Profile.Startup=false;}
        catch(Exception){Status.Text="Revisa el inicio automático en Windows.";}
        ReadSettings();UpdateControls();
    }
    void StopSharing(){
        var child=engine;engine=null;ready=false;
        if(child!=null){
            try{
                child.StandardInput.Close();
                if(!child.WaitForExit(1800))child.Kill(true);
            }catch(InvalidOperationException){}
            finally{child.Dispose();}
        }
        Code.Source=null;Link.Clear();Invitation.Visibility=Visibility.Collapsed;
        Sharing.Text="Sin compartir";UpdateControls();
    }
}
