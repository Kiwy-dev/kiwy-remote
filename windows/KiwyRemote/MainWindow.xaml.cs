using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Automation.Peers;
using System.ComponentModel;
using System.Windows.Input;
using System.Windows.Media.Imaging;
using QRCoder;

namespace KiwyRemote;

public partial class MainWindow : Window
{
    internal record Peer(string Id,string Name,string IP,string DNS,string OS,bool Online) {
        public string Platform=>$"{OS}  ·  {IP}";
        public bool PortalConfirmed {get;init;}
        public string Availability {get;init;}="Verificando Kiwy…";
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
    #if !KIWY_ASSISTANCE_ONLY
    int attempts;
    #endif
    Recovery? recovery;
    long nextStartupTick;
    bool Pending => resumePending || recovery != null;
    readonly System.Windows.Threading.DispatcherTimer timer=new(){Interval=TimeSpan.FromSeconds(1)};
    readonly List<Grant> grants=new();
    static long Now=>DateTimeOffset.UtcNow.ToUnixTimeSeconds();

    internal bool CanQuick=>!closing && engine==null && !Pending && !Pairing.InUse;
    public MainWindow()
    {
        InitializeComponent();
        Quick.Attach(this);
        Height=Math.Min(Height,SystemParameters.WorkArea.Height);
        Width=Math.Min(Width,SystemParameters.WorkArea.Width);
        Sections.SelectionChanged+=(_,args)=>{
            if(args.OriginalSource!=Sections)return;
            ShowSection();
            if(FilesTab.IsSelected)RefreshInbox(this,args);
        };
        ShowSection();
        Pairing.RoomVisibilityChanged+=open=>PairTab.Tag=open?"InUse":"Advanced";
        StateChanged+=(_,_)=>{if(WindowState==WindowState.Minimized && !Quick.BackgroundActive)Quick.Stop();};
        if(!startup)Loaded+=(_,_)=>Quick.ResumeBackground();
        EnableAnnouncements(InboxStatus);
        EnableAnnouncements(Status);
        EnableAnnouncements(Sharing);
#if KIWY_ASSISTANCE_ONLY
        // Standalone WPF preview, independent of the Win32 host and tailnet settings.
        Title="Kiwy Remote · Asistencia temporal";
        Quick.AssistanceOnly();
        QuickTab.IsSelected=true;
        foreach(TabItem tab in Sections.Items)if(tab!=PairTab && tab!=DirectTab && tab!=QuickTab && tab!=DevicesTab)tab.Visibility=Visibility.Collapsed;
        Sharing.Text="Asistencia temporal · Tú eliges qué compartir en cada sesión.";
#else
        EnableAnnouncements(UpdateStatus);
        EnableAnnouncements(StartupNotice);
        EnableAnnouncements(ExchangeNotice);
        Machine.Text=Environment.MachineName;
        VersionBadge.Text="Windows  ·  "+typeof(MainWindow).Assembly.GetName().Version!.ToString(3)+"  ·  Vista previa";
        SetupExchange();
        ReadSettings();
        if(startup && Startup.IsChecked==true){
            WindowState=WindowState.Minimized;
            resumePending=true;
        }
        Activated+=(_,_)=>ReadSettings();
        UpdateControls();
        timer.Tick+=(_,e)=>{
            if(closing)return;
            long now=Now;
            if(grants.RemoveAll(g=>g.Until<=now)>0){
                if(grants.Count==0){
                    CancelRetries();
                    StopSharing();
                }
                if(!SaveGrants()){
                    CancelRetries();
                    StopSharing();
                    return;
                }
                if(ready) ShowSharing();
                Status.Text="Venció un permiso. Revisa los equipos autorizados.";
            }
            if(engine!=null || refreshing)return;
            if(recovery!=null && Environment.TickCount64>=recovery.NextTick)
                Refresh(this,new RoutedEventArgs());
            else if(resumePending && Environment.TickCount64>=nextStartupTick){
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
            UpdateFavorites();
            Refresh(this,e);
            WatchNetwork();
            if(!closing)StartUpdates();
        };
#endif
        bool cleanupComplete=false;
        Closing+=async (_,e)=>{
            if(cleanupComplete)return;
            e.Cancel=true;
            if(closing)return;
            closing=true;
#if !KIWY_ASSISTANCE_ONLY
            StopUpdates();scanning?.Cancel();
            try{watch?.Kill();}catch(InvalidOperationException){}catch(Win32Exception){}
            timer.Stop();CancelRetries();StopSharing();
#endif
            IsEnabled=false;
            Quick.Stop();
            await Pairing.CloseRoomAsync();
            cleanupComplete=true;
            _=Dispatcher.InvokeAsync(Close);
        };
    }
    void ShowSection(){
        bool network=ConnectTab.IsSelected || ShareTab.IsSelected;
        Status.Visibility=network ? Visibility.Visible : Visibility.Collapsed;
        RefreshButton.Visibility=Status.Visibility;
        if(QuickTab.IsSelected || DevicesTab.IsSelected){
            // Both pages share one listener, one history and the same explicit consent.
            var target=DevicesTab.IsSelected ? DevicesHost : HomeHost;
            if(target.Content!=Quick){
                HomeHost.Content=DevicesHost.Content=null;
                target.Content=Quick;
            }
            Quick.ShowDirectory(DevicesTab.IsSelected);
        }else if(Quick.InUse && !(Quick.BackgroundActive && (FilesTab.IsSelected || SettingsTab.IsSelected)))Quick.Stop();
        if(SettingsTab.IsSelected)SettingsScroll.ScrollToTop();
    }
    internal void PresentIncoming(string message){
        if(closing)return;
        if(!QuickTab.IsSelected && !DevicesTab.IsSelected)QuickTab.IsSelected=true;
        if(WindowState==WindowState.Minimized)WindowState=WindowState.Normal;
        if(Activate())return;
        // Windows may decline to focus an app in the background. Keep a visible
        // notice with no actions; approval remains in the normal Kiwy window.
        var area=SystemParameters.WorkArea;
        var notice=new Window{
            Owner=this,ShowActivated=false,ShowInTaskbar=false,Topmost=true,WindowStyle=WindowStyle.None,
            ResizeMode=ResizeMode.NoResize,Width=320,Height=112,Left=area.Right-340,Top=area.Bottom-132,
            Background=Background,Foreground=Foreground,
            Content=new TextBlock{Text="Kiwy Remote\n"+message,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(12)}};
        var hide=new System.Windows.Threading.DispatcherTimer{Interval=TimeSpan.FromSeconds(6)};
        hide.Tick+=(_,_)=>notice.Close();
        notice.Closed+=(_,_)=>hide.Stop();
        notice.Show();hide.Start();
    }
    internal void ShowDevices(){DevicesTab.IsSelected=true;DevicesTab.Focus();}
    internal void ShowDirect(object sender,RoutedEventArgs e){DirectTab.IsSelected=true;DirectTab.Focus();}
    void ShowConnect(object sender,RoutedEventArgs e){ConnectTab.IsSelected=true;ConnectTab.Focus();}
    void ShowRdp(object sender,RoutedEventArgs e){
        SettingsTab.IsSelected=true;PrivateNetwork.IsExpanded=RdpOptions.IsExpanded=true;
        _=Dispatcher.InvokeAsync(()=>{RdpOptions.BringIntoView();RdpOptions.Focus();});
    }
    void ShowExchange(object sender,RoutedEventArgs e){
        SettingsTab.IsSelected=true;PrivateNetwork.IsExpanded=true;
        _=Dispatcher.InvokeAsync(()=>{ExchangeCard.BringIntoView();ExchangePath.Focus();});
    }
    void OpenDirect(object sender,RoutedEventArgs e){
        if(closing)return;
        if(Pairing.InUse || engine!=null || Pending){
            MessageBox.Show(this,"Termina la sesión con servidor o deja de compartir por Tailscale antes de iniciar Directo.",
                "Otra sesión en curso",MessageBoxButton.OK,MessageBoxImage.Information);
            return;
        }
        string? localIPv4=null;
        if(IncludeIPv4.IsChecked==true){
            IncludeIPv4.IsChecked=false;
            localIPv4=DirectIPv4.Read();
            if(localIPv4==null){
                MessageBox.Show(this,"No se encontró una única IPv4 privada en una red Wi-Fi o Ethernet activa con puerta de enlace. Vuelve a intentarlo sin incluir la IPv4 o usa una sola conexión.",
                    "No se compartió ninguna dirección",MessageBoxButton.OK,MessageBoxImage.Information);
                return;
            }
        }
        new DirectWindow(sender==Invite,Internet.IsChecked==true,localIPv4){Owner=this}.ShowDialog();
    }
    internal static void EnableAnnouncements(TextBlock label){
        DependencyPropertyDescriptor.FromProperty(TextBlock.TextProperty,typeof(TextBlock))
            .AddValueChanged(label,(_,_)=>{
                if(!label.IsLoaded || !AutomationPeer.ListenerExists(AutomationEvents.LiveRegionChanged))return;
                UIElementAutomationPeer.CreatePeerForElement(label)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
            });
    }
    void SavedKey(object sender,KeyEventArgs e){
        if(e.Key!=Key.Enter || Saved.SelectedItem is not string item)return;
        e.Handled=true; Address.Text=item; Connect(sender,e);
    }
    void CancelRetries(){
        recovery=null;
        resumePending=false;
    }
    void ScheduleRecovery(Recovery retry){
        int delay=retry.Schedule(Environment.TickCount64,Now);
        recovery=delay>0 ? retry : null;
        Status.Text=delay>0
            ? $"VPN interrumpida. Reintento en {delay} s con los permisos recordados. Puedes dejar de compartir."
            : "No se reanudó el acceso. Revisa la VPN y los equipos autorizados antes de volver a compartir.";
        UpdateControls();
    }
    void ShowSharing(){
        bool folders=grants.All(g=>g.FilesOnly);
        string scope=folders?"Solo carpeta":grants.Any(g=>g.FilesOnly)?"Escritorio y carpeta según permiso":"Ver y controlar";
        InvitationTitle.Text=scope+" · Tailscale";
        System.Windows.Automation.AutomationProperties.SetName(Code,"QR de "+InvitationTitle.Text+". Requiere autorización e inicio de sesión.");
        Sharing.Text=$"{scope} por Tailscale   ·   {grants.Count} dispositivo(s) con permiso";
    }
    void Choose(object sender,SelectionChangedEventArgs args){
        if(Saved.SelectedItem is string item)Address.Text=item;
    }
    void UpdateFavorites(){
        Saved.Visibility=Saved.Items.Count==0?Visibility.Collapsed:Visibility.Visible;
        NoFavorites.Visibility=Saved.Items.Count==0?Visibility.Visible:Visibility.Collapsed;
    }
    void WriteLinks(){
        UpdateFavorites();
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
        // A network notification must never bypass the bounded recovery timer.
        if(background && Pending)return;
        var retry=recovery;
        if(resumePending)nextStartupTick=Environment.TickCount64+15000;
        refreshing=true;
        if(!background)Status.Text="Consultando Tailscale…";
        try{
            string exe=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),"Tailscale","tailscale.exe");
            using var cli=Process.Start(new ProcessStartInfo(exe,"status --json"){
                UseShellExecute=false,CreateNoWindow=true,RedirectStandardOutput=true,StandardOutputEncoding=Encoding.UTF8
            })!;
            using var timeout=new CancellationTokenSource(TimeSpan.FromSeconds(10));
            string data;
            try{
                data=await cli.StandardOutput.ReadToEndAsync(timeout.Token);
                await cli.WaitForExitAsync(timeout.Token);
            }catch(OperationCanceledException){
                try{if(!cli.HasExited)cli.Kill();}catch(InvalidOperationException){}catch(Win32Exception){}
                throw;
            }
            using var document=JsonDocument.Parse(data);
            if(closing || retry!=recovery)return;
            var root=document.RootElement;
            if(Field(root,"BackendState")!="Running")throw new InvalidOperationException();
            var me=root.GetProperty("Self");
            var identity=Field(me,"ID");
            if(retry!=null && identity!=retry.Host){
                CancelRetries();
                grants.Clear();self="";local=null;Peers.ItemsSource=null;ShowOffline();
                Status.Text="La identidad de Tailscale cambió. Verifica tu cuenta y pulsa Actualizar.";
                return;
            }
            if(identity.Length==0 || me.TryGetProperty("Online",out var isOnline) && !isOnline.GetBoolean())
                throw new InvalidOperationException();
            var addressNow=AddressPolicy.Parse(Field(me,"DNSName").TrimEnd('.'));
            if(self!=identity || local!=null && local!=addressNow){
                if(engine!=null)StopSharing();
                scanning?.Cancel();
                Quick.SetTailnet(null);
                grants.Clear();
            }
            self=identity;
            local=addressNow;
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
            if(engine!=null || (grants.Count>0 && !Pending))return;
            var known=root.GetProperty("Peer").EnumerateObject().Select(p=>Field(p.Value,"ID")).ToArray();
            var saved=Profile.Load();
            var restored=Grant.Select(saved,self,known,Now);
            if(retry!=null){
                // Don't overwrite the profile with a partial snapshot from the outage.
                // A changed or removed grant must be acknowledged before manual sharing.
                var eligible=retry.Eligible(saved,self,known,Now);
                if(eligible.Length==0 || eligible.Length!=restored.Length){
                    CancelRetries();
                    grants.Clear();
                    grants.AddRange(restored);
                    Status.Text="Los permisos cambiaron o ya no están disponibles. Compruébalos antes de compartir.";
                    return;
                }
            }
            grants.Clear();grants.AddRange(restored);
            UpdateControls();
            if(resumePending && !Profile.Startup)resumePending=false;
            if((resumePending || retry!=null) && restored.Length>0){
                resumePending=false;
                _=Launch(retry);
            }
        }catch(Exception){
            if(closing || retry!=recovery)return;
            Peers.ItemsSource=null;ShowOffline();
            // The native host reports a broken VPN itself. A failed CLI poll
            // must neither terminate a healthy host nor clear its active URL.
            if(engine==null)local=null;
            if(retry!=null)ScheduleRecovery(retry);
            else if(!background || (Status.Text.StartsWith("Tailscale") && !Pending))Status.Text="Comprueba Tailscale, MagicDNS y tu perfil local. Volveremos a buscar automáticamente.";
        }
        finally{refreshing=false;UpdateControls();}
    }
    void UpdateControls(){
        PeerHint.Text=local==null ? "Conecta Tailscale y pulsa Actualizar VPN." : Peers.Items.Count==0
            ? "No hay otros equipos en línea. Abre Tailscale en el otro dispositivo y actualiza la VPN."
            : "Verifica el nombre y la IP antes de autorizar.";
        if(!Trusted.Items.Cast<Grant>().SequenceEqual(grants))Trusted.ItemsSource=grants.ToArray();
        Files.IsEnabled=Start.IsEnabled=local!=null && self!="" && Peers.Items.Count>0 && (engine==null || ready);
        Resume.IsEnabled=local!=null && engine==null && grants.Count>0;
        Stop.Visibility=engine!=null || Pending?Visibility.Visible:Visibility.Collapsed;
        SharingStatus.Visibility=engine!=null || Pending?Visibility.Visible:Visibility.Collapsed;
        if(engine==null)Sharing.Text=Pending?"Esperando conexión. Aún no se comparte.":"Sin compartir";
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
        if(closing || local==null || self!=grant.Self || Peers.SelectedItem is not Peer current || current.Id!=peer.Id){
            Status.Text="La conexión cambió. Verifica de nuevo el dispositivo.";return;
        }
        CancelRetries();
        StopSharing();
        grants.RemoveAll(g=>g.Node==peer.Id);
        grants.Add(grant);
        Remember.IsChecked=false;
        if(SaveGrants())await Launch();
    }
    async void ResumeSharing(object sender,RoutedEventArgs e){
        if(engine!=null || local==null || grants.Count==0)return;
        var approved=grants.ToArray();
        var message=approved.Any(g=>g.FilesOnly)
            ? "Los equipos de Solo carpeta podrán leer y agregar archivos en la carpeta elegida. Los demás podrán controlar esta PC, oír audio y transferir archivos."
            : "Podrán controlar esta PC, oír audio y transferir archivos.";
        if(!Confirm("¿Compartir con los equipos de la lista de autorizados? "+message) || !grants.SequenceEqual(approved))return;
        CancelRetries();
        await Launch();
    }
    void Revoke(object sender,RoutedEventArgs e){
        if(Trusted.SelectedItem is not Grant grant){Status.Text="Selecciona el dispositivo al que quieres retirar el acceso.";return;}
        if(!Confirm($"¿Retirar acceso a {grant.Label}? Se cerrarán las conexiones actuales."))return;
        CancelRetries();StopSharing();grants.Remove(grant);
        if(SaveGrants()) Status.Text="Permiso retirado. Puedes reanudar con los demás equipos.";
    }
    void ForgetSessions(object sender,RoutedEventArgs e){
        if(!Confirm("¿Cerrar todas las sesiones y detener el acceso? Los equipos recordados tendrán que iniciar sesión de nuevo."))return;
        End(sender,e);
        for(int i=0;i<grants.Count;i++)grants[i]=grants[i] with{Generation=Guid.NewGuid().ToString("N")};
        if(SaveGrants())Status.Text="Sesiones cerradas.";
    }
    async Task Launch(Recovery? retry=null){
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
            if(result=="VPN_RETRY"){
                StopSharing();
                ScheduleRecovery(retry ?? new Recovery(self,grants));
                return;
            }
            if(result!="READY")throw new InvalidOperationException();
            recovery=null;
            using var qr=QRCodeGenerator.GenerateQrCode(local.AbsoluteUri,QRCodeGenerator.ECCLevel.M);
            using var render=new PngByteQRCode(qr);
            using var png=new MemoryStream(render.GetGraphic(9));
            var bitmap=new BitmapImage();bitmap.BeginInit();bitmap.CacheOption=BitmapCacheOption.OnLoad;
            bitmap.StreamSource=png;bitmap.EndInit();
            Code.Source=bitmap;Invitation.Visibility=Visibility.Visible;Link.Text=local.AbsoluteUri;
            ShowSharing();
            ready=true;UpdateControls();
            if(ShareTab.IsSelected && IsActive){Link.Focus();Link.SelectAll();Link.BringIntoView();}
            string? reason=null;
            while(await child.StandardOutput.ReadLineAsync() is string line){
                if(engine!=child)return;
                if(line=="VPN_RETRY")reason=line;
                else if(line is "SEND" or "RECEIVE")TransferNotice(line=="SEND");
            }
            await child.WaitForExitAsync();
            if(engine!=child)return;
            StopSharing();
            if(reason=="VPN_RETRY")ScheduleRecovery(new Recovery(self,grants));
            else Status.Text="El anfitrión se detuvo. Comprueba la VPN y los permisos.";
        }catch(Exception){
            if(engine!=child)return;
            CancelRetries();StopSharing();Status.Text="No se pudo compartir. Revisa HTTPS, el puerto 7443 y KiwyHost.exe.";
        }
    }
    void End(object sender,RoutedEventArgs args){
        CancelRetries();StopSharing();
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
