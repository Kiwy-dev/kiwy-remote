using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using static KiwyRemote.QuickProtocol;

namespace KiwyRemote;

public partial class QuickPanel:UserControl
{
    const string DefaultServer="https://kiwy-remote-quick.kiwystudio.workers.dev";
    enum Phase {Off,Connecting,Available,Calling,Ringing,Accepting,Negotiating}
    Phase phase;
    internal bool InUse=>phase!=Phase.Off;
    bool directory,temporary;
    long temporaryDeadline;
    List<RecentDevice> devices=[];
    internal static readonly DependencyProperty CanConnectProperty=DependencyProperty.Register(nameof(CanConnect),typeof(bool),typeof(QuickPanel),new PropertyMetadata(true));
    public bool CanConnect {get=>(bool)GetValue(CanConnectProperty);private set=>SetValue(CanConnectProperty,value);}
    QuickClient? client;
    QuickCall? session;
    QuickPeer? peer;
    string rid="",requested="";
    bool host;
    string? automatic;
    MainWindow? owner;
    QuickBackground? preference;
    bool ListeningInForeground=>IsVisible && owner is {IsActive:true,CanQuick:true} &&
        owner.WindowState!=WindowState.Minimized;
    internal bool BackgroundActive=>!temporary && preference!=null && client is {} active && active.Origin==preference.Origin &&
        (phase==Phase.Connecting || active.LocalTag==preference.LocalTag);
    bool AutoAllowed=>!temporary && Usable && QuickBackground.CanAccept(ListeningInForeground,BackgroundActive,QuickDesktop.Interactive());
    readonly DispatcherTimer limit=new(){Interval=TimeSpan.FromSeconds(1)};
    long timeout;
    public QuickPanel(){
        InitializeComponent();
        Server.Text=DefaultServer;
        MainWindow.EnableAnnouncements(TrustSummary);
        MainWindow.EnableAnnouncements(Feedback);MainWindow.EnableAnnouncements(Caller);
        Server.TextChanged+=(_,_)=>{if(!InUse)InactiveNumber();};
        MainWindow.EnableAnnouncements(Number);
        Set(Phase.Off,"");
        limit.Tick+=(_,_)=>{
            if(ExpireTemporary())return;
            if(temporary && phase==Phase.Available){ActiveStatus();return;}
            if(session?.Opened==true)limit.Stop();
            else if(Environment.TickCount64>=timeout)Stop("La llamada venció. Vuelve a intentarlo.");
        };
    }
    internal void AssistanceOnly()=>ManualServer.Visibility=Visibility.Visible;
    internal void Attach(MainWindow window)=>owner=window;
    internal void ResumeBackground(){
        if(temporary || InUse || owner is not {CanQuick:true,IsLoaded:true})return;
        try{
            if(DeviceStore.Background() is {} restore)_=StartAsync(null,resume:restore);
        }catch(Exception){Feedback.Text="No se pudo recuperar la opción de segundo plano. Activa tu número manualmente.";}
    }
    void ReadPreference(string origin){
        preference=DeviceStore.Background(origin);
        ReceiveInBackground.IsChecked=preference!=null;
        ReceiveInBackground.IsEnabled=preference!=null || phase==Phase.Available;
    }
    void ActiveStatus(){
        if(client==null)return;
        if(temporary){
            var remaining=TimeSpan.FromMilliseconds(Math.Max(0,temporaryDeadline-Environment.TickCount64+999));
            Service.Text=$"Una conexión · Vence en {remaining.Minutes:00}:{remaining.Seconds:00}. Tú aceptas la solicitud.";
            return;
        }
        Service.Text=(BackgroundActive?"Activo · También en segundo plano.":"Activo · Mantén Inicio o Equipos abierto.")+
            (client.Origin==DefaultServer?"":" "+client.Origin);
    }
    void BackgroundClick(object sender,RoutedEventArgs e){
        if(temporary)return;
        bool allow=ReceiveInBackground.IsChecked==true;
        ReceiveInBackground.IsChecked=preference!=null;
        try{
            string origin=PairingClient.ParseOrigin(Server.Text).GetLeftPart(UriPartial.Authority);
            QuickBackground? updated=null;
            if(allow){
                if(phase!=Phase.Available || !ListeningInForeground || client is not {} active || active.Origin!=origin)return;
                string prompt=$"¿Recibir llamadas en segundo plano desde {origin}?\n\nAl abrir Kiwy manualmente y al terminar cada llamada, esta PC volverá a registrar su número y nombre en este servidor. Podrás minimizar Kiwy. Solo los equipos con aceptación automática podrán conectarse sin preguntar y verás un aviso. Pantalla, control y archivos requieren permisos separados.\n\nDesconectar desactiva esta opción. Cerrar Kiwy deja de recibir hasta que vuelvas a abrirlo.";
                if(!Confirm(prompt) || phase!=Phase.Available || client!=active || !ListeningInForeground)return;
                updated=new(origin,active.LocalTag,RecentDevice.Clean(DeviceName.Text,48));
            }
            DeviceStore.SetBackground(origin,updated);
            ReadPreference(origin);
            ActiveStatus();UpdateTrust();
            Feedback.Text=allow?"Kiwy recibirá llamadas mientras esté abierto.":"Recepción en segundo plano desactivada.";
        }catch(Exception){
            Stop("No se pudo guardar el cambio. Comprueba la opción antes de volver a abrir Kiwy.");
        }
    }
    internal void ShowDirectory(bool enabled){
        directory=enabled;
        UpdateTailnetVisibility();
        Filters.Visibility=Clear.Visibility=enabled?Visibility.Visible:Visibility.Collapsed;
        All.Visibility=enabled?Visibility.Collapsed:Visibility.Visible;
        Title.Text=enabled?"Mis equipos":"Recientes";
        History.MaxHeight=enabled?380:245;
        Help.IsChecked=More.IsChecked=false;
        Page.ScrollToTop();
        Refresh();
    }
    internal void SetTailnet(MainWindow.Peer[]? hosts){
#if !KIWY_ASSISTANCE_ONLY
        // Mirror the existing Tailscale check without adding peers to Quick history.
        if(hosts!=null && TailnetHosts.ItemsSource is MainWindow.Peer[] old && old.SequenceEqual(hosts))return;
        TailnetHosts.ItemsSource=hosts;
        TailnetHint.Visibility=hosts is {Length:0}?Visibility.Visible:Visibility.Collapsed;
        UpdateTailnetVisibility();
#endif
    }
    void UpdateTailnetVisibility(){
        TailnetCard.Visibility=directory && CanConnect && TailnetHosts.ItemsSource!=null?Visibility.Visible:Visibility.Collapsed;
    }
    void TailnetConnect(object sender,RoutedEventArgs e)=>owner?.OpenTailnetPeer(sender,e);
    void TailnetPermissions(object sender,RoutedEventArgs e)=>owner?.OpenTailnetPermissions(sender,e);
    void Reflow(object sender,SizeChangedEventArgs e){
        bool sideBySide=e.NewSize.Width>=730;
        DialWidth.Width=new GridLength(sideBySide?1.18:0,GridUnitType.Star);
        Grid.SetColumn(Dialer,sideBySide?1:0);Grid.SetRow(Dialer,sideBySide?0:1);
        Dialer.Margin=sideBySide?new Thickness(18,0,0,0):new Thickness(0,14,0,0);
    }
    void AllClick(object sender,RoutedEventArgs e){
        if(Window.GetWindow(this) is MainWindow owner)owner.ShowDevices();
    }
    void OpenPairing(object sender,RoutedEventArgs e){
        if(Window.GetWindow(this) is MainWindow owner)owner.ShowPairing(sender,e);
    }
    void InactiveNumber(){
        preference=null;
        ReceiveInBackground.IsEnabled=false;
        ReceiveInBackground.IsChecked=false;
        if(temporary){
            Number.Text="Sin código";
            Service.Text="Tu ID fijo sigue oculto. Genera otro código si necesitas ayuda.";
            return;
        }
        Number.Text="Sin activar";
        Service.Text="Actívalo para recibir solicitudes.";
        try{
            var origin=PairingClient.ParseOrigin(Server.Text).GetLeftPart(UriPartial.Authority);
            string existing=DeviceStore.ExistingNumber(origin);
            if(existing.Length==12){
                ReadPreference(origin);
                Number.Text=RecentDevice.Grouped(existing);
                Service.Text="Inactivo · Actívalo para recibir solicitudes.";
            }
            if(origin!=DefaultServer)Service.Text+=" "+origin;
        }catch(FormatException){Service.Text="Revisa el servidor en Opciones de conexión.";}
        catch(Exception){Service.Text="No se pudo leer el número de esta PC.";}
    }
    bool Usable=>owner is {CanQuick:true,IsLoaded:true} &&
        (BackgroundActive || IsVisible && owner.WindowState!=WindowState.Minimized);
    void Set(Phase state,string text){
        phase=state;Feedback.Text=text;
        UpdateTrust();
        bool offline=state==Phase.Off;
        bool idle=state is Phase.Off or Phase.Available;
        CanConnect=!temporary && idle;
        UpdateTailnetVisibility();
        ReceiveInBackground.IsEnabled=!temporary && state==Phase.Available;
        NumberHeading.Text=temporary?"Código temporal":"Tu ID fijo";
        Start.Visibility=offline && !temporary?Visibility.Visible:Visibility.Collapsed;
        TemporaryCode.Visibility=(temporary?offline:idle)?Visibility.Visible:Visibility.Collapsed;
        TemporaryCode.Content=temporary?"Generar otro código":"Código temporal";
        ReturnToFixed.Visibility=temporary && idle?Visibility.Visible:Visibility.Collapsed;
        Tools.Visibility=RecentCard.Visibility=temporary?Visibility.Collapsed:Visibility.Visible;
        Server.IsEnabled=DeviceName.IsEnabled=offline;
        ChangeHint.Visibility=Disconnect.Visibility=offline?Visibility.Collapsed:Visibility.Visible;
        Disconnect.Content=state is Phase.Calling or Phase.Connecting?"Cancelar":temporary?"Anular código":"Desconectar";
        CopyNumber.Visibility=state is Phase.Off or Phase.Connecting?Visibility.Collapsed:Visibility.Visible;
        Dialer.Visibility=CanConnect?Visibility.Visible:Visibility.Collapsed;
        Request.Visibility=state==Phase.Ringing?Visibility.Visible:Visibility.Collapsed;
        Options.IsEnabled=state is Phase.Off or Phase.Available or Phase.Ringing;
        Redial.IsEnabled=CanConnect;
        if(offline)InactiveNumber();
        else if(state==Phase.Connecting){Number.Text="Activando…";Service.Text="";}
        else if(state==Phase.Available)ActiveStatus();
        if(!CanConnect)Page.ScrollToTop();
        if(temporary && state==Phase.Available)limit.Start();
        else if(state is Phase.Negotiating or Phase.Calling or Phase.Ringing or Phase.Accepting){
            timeout=Environment.TickCount64+(state==Phase.Negotiating?120000:60000);limit.Start();
        }else limit.Stop();
    }
    public void Stop(string message="Número desconectado."){
        if(session?.Opened!=true){session?.Cancel();client?.Dispose();}
        client=null;session=null;peer=null;automatic=null;requested=rid="";
        Number.Text=Caller.Text=Service.Text="";
        IncludeIPv4.IsChecked=false;
        Set(Phase.Off,message);
    }
    void StopClick(object sender,RoutedEventArgs e){
        if(temporary){Stop("Código temporal anulado.");return;}
        try{
            if(BackgroundActive)DeviceStore.SetBackground(client!.Origin,null);
            Stop(BackgroundActive?"Número y recepción en segundo plano desactivados.":"Número desconectado.");
        }catch(Exception){Stop("Se desconectó el número, pero no se pudo borrar la preferencia de segundo plano.");}
    }
    void CopyClick(object sender,RoutedEventArgs e){
        if(ExpireTemporary())return;
        try{if(client!=null)Clipboard.SetText(client.Number);}
        catch(Exception){Feedback.Text="No se pudo copiar el número.";}
    }
    void OpenManual(object sender,RoutedEventArgs e){
        if(Window.GetWindow(this) is MainWindow owner)owner.ShowDirect(sender,e);
    }
    async void StartClick(object sender,RoutedEventArgs e)=>await StartAsync(null);
    bool ExpireTemporary(){
        if(!temporary || phase is not (Phase.Available or Phase.Ringing or Phase.Accepting) ||
           Environment.TickCount64<temporaryDeadline)return false;
        Stop("El código temporal venció.");
        return true;
    }
    void FixedClick(object sender,RoutedEventArgs e){
        if(!temporary || phase is not (Phase.Off or Phase.Available))return;
        Stop("");
        temporary=false;
        Set(Phase.Off,"");
        Refresh();
    }
    async void TemporaryClick(object sender,RoutedEventArgs e){
        if(phase is not (Phase.Off or Phase.Available) || !Usable)return;
        temporary=true;
        Help.IsChecked=More.IsChecked=false;
        Stop("");
        QuickClient? active=null;
        try{
            var origin=PairingClient.ParseOrigin(Server.Text);
            if(MessageBox.Show(Window.GetWindow(this),
                $"¿Generar un código para recibir asistencia? Vence en 10 minutos o tras una conexión. Tu ID fijo queda en pausa.\n\n{origin.Authority} recibirá una identidad temporal y datos de conexión. Cloudflare recibe tu IP para buscar una ruta directa.",
                "Asistencia temporal",MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No)!=MessageBoxResult.Yes ||
                !temporary || !Usable || phase!=Phase.Off)return;
            client=active=new QuickClient(origin);
            Set(Phase.Connecting,"Generando código temporal…");
            await active.ConnectTemporary();
            if(active!=client)return;
            if(!Usable){Stop("");return;}
            temporaryDeadline=Environment.TickCount64+600_000;
            Number.Text=RecentDevice.Grouped(active.Number);
            Set(Phase.Available,"");
            _=Listen(active);
        }catch(Exception){
            if(temporary && client==active)Stop("No se pudo generar el código temporal. Revisa la conexión y el servidor.");
        }
    }
    async Task StartAsync(RecentDevice? saved,string? dial=null,QuickBackground? resume=null){
        if(temporary || phase!=Phase.Off)return;
        if(resume==null && !Usable){Feedback.Text="Termina la otra sesión antes de activar tu número.";return;}
        if(resume!=null && (saved!=null || dial!=null || owner is not {CanQuick:true,IsLoaded:true}))return;
        QuickClient? active=null;
        try{
            var origin=PairingClient.ParseOrigin(resume?.Origin??saved?.Origin??Server.Text);
            string name=RecentDevice.Clean(resume?.Name??DeviceName.Text,48);
            if(resume==null && saved?.Favorite!=true && MessageBox.Show(Window.GetWindow(this),
                $"¿Activar tu número con {origin.Authority}?\n\nEl servidor recibe tu identificador, tu nombre ({name}) y datos de conexión. Cloudflare recibe tu IP para buscar una ruta directa. Tú decides si compartes pantalla, control o archivos.",
                "Activar número de Kiwy",MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No)!=MessageBoxResult.Yes)return;
            if(resume==null && (!Usable || phase!=Phase.Off))return;
            Server.Text=origin.GetLeftPart(UriPartial.Authority);
            DeviceName.Text=name;
            var key=resume!=null?DeviceStore.ResumeKey(resume):DeviceStore.Key(Server.Text);
            ReadPreference(Server.Text);
            client=active=new QuickClient(origin);
            Set(Phase.Connecting,"Activando tu número…");
            await active.Connect(key,name);
            if(client!=active)return;
            if(!Usable || resume!=null && !resume.Matches(active.Origin,active.LocalTag)){Stop();return;}
            Number.Text=RecentDevice.Grouped(active.Number);
            Set(Phase.Available,"");
            _=Listen(active);
            if(saved!=null)await DialAsync(saved.Number);
            else if(dial!=null)await DialAsync(dial);
            else if(resume==null)Dial.Focus();
        }catch(Exception e){
            if(client==active)Stop(e is FormatException?e.Message:"No se pudo activar tu número. Revisa el servidor HTTPS y la conexión.");
        }
    }
    async void CallClick(object sender,RoutedEventArgs e)=>await Connect();
    async void DialKey(object sender,KeyEventArgs e){if(e.Key==Key.Enter){e.Handled=true;await Connect();}}
    async Task Connect(){
        if(!CanConnect)return;
        try{
            string number=QuickProtocol.Number(Dial.Text);
            if(phase==Phase.Off)await StartAsync(null,number);
            else await DialAsync(number);
        }catch(FormatException ex){Feedback.Text=ex.Message;Dial.Focus();}
    }
    async Task DialAsync(string number){
        if(temporary || phase!=Phase.Available || client is not {} active || !Usable)return;
        try{
            requested=QuickProtocol.Number(number);
            if(requested==active.Number){Feedback.Text="Introduce el número del otro equipo.";return;}
            host=false;automatic=null;
            Set(Phase.Calling,"Llamando al "+RecentDevice.Grouped(requested)+"…");
            await active.Send(new{t="call",id=requested});
        }catch(FormatException ex){Feedback.Text=ex.Message;}
        catch(Exception){if(active==client)Stop("Se interrumpió la llamada.");}
    }
    async void RejectClick(object sender,RoutedEventArgs e)=>await Decide(false);
    async void AcceptClick(object sender,RoutedEventArgs e)=>await Decide(true);
    async Task Decide(bool accept){
        if(ExpireTemporary() || phase!=Phase.Ringing || !host || client is not {} active || !Usable)return;
        try{
            if(automatic!=null && (!AutoAllowed || peer==null ||
               RecentDevices.Decide(DeviceStore.Load(),active.Origin,peer,active.Number,active.LocalTag,true)!=IncomingDecision.Accept)){
                Stop("La autorización cambió. Vuelve a activar tu número.");return;
            }
            Set(Phase.Accepting,automatic!=null?"Aceptando automáticamente a "+peer!.Description:
                accept?"Aceptando llamada…":"Rechazando llamada…");
            string old=rid;
            if(!accept){rid="";peer=null;automatic=null;IncludeIPv4.IsChecked=false;Set(Phase.Available,"Llamada rechazada.");}
            await active.Send(new{t=accept?"accept":"reject",rid=old});
        }catch(Exception){if(active==client)Stop("La llamada se interrumpió.");}
    }
    async Task Listen(QuickClient active){
        try{
            while(active==client && session?.Opened!=true){
                var msg=await active.Receive();
                if(client!=active || session?.Opened==true || ExpireTemporary())return;
                if(!Usable){Stop();return;}
                string type=Field(msg,"t"),id=Field(msg,"rid");
                if(type=="ping"){await active.Send(new{t="pong"});continue;}
                if(type=="error"){
                    string error=Error(Field(msg,"reason"));
                    if(phase==Phase.Calling && rid==""){requested="";IncludeIPv4.IsChecked=false;Set(Phase.Available,error);continue;}
                    Stop(error);return;
                }
                if(!Hex(id,32))throw new InvalidDataException();
                if(type is "calling" or "ring"){
                    if(rid!="" || phase!=(type=="calling"?Phase.Calling:Phase.Available))throw new InvalidDataException();
                    var target=Peer(msg.GetProperty("peer"));
                    if(target.Number==active.Number || type=="calling" && target.Number!=requested)throw new InvalidDataException();
                    if(active.Temporary){
                        if(type!="ring")throw new InvalidDataException();
                        rid=id;peer=target;host=true;automatic=null;
                        Caller.Text="Solicitud de "+target.Description;
                        Set(Phase.Ringing,"Comprueba quién solicita acceso antes de aceptar.");
                        Reject.Focus();Reject.BringIntoView();continue;
                    }
                    var entries=DeviceStore.Load();
                    if(!Match(entries,active.Origin,target)){
                        Stop("La identidad de ese número cambió. Verifica el equipo por otro medio antes de olvidarlo.");return;
                    }
                    rid=id;peer=target;host=type=="ring";
                    automatic=null;
                    if(host){
                        if(BackgroundActive && !QuickDesktop.Interactive()){
                            rid="";peer=null;IncludeIPv4.IsChecked=false;
                            await active.Send(new{t="reject",rid=id});
                            continue;
                        }
                        var decision=RecentDevices.Decide(entries,active.Origin,target,active.Number,active.LocalTag,AutoAllowed);
                        if(decision==IncomingDecision.Reject){
                            await active.Send(new{t="reject",rid});
                            if(active!=client)return;
                            rid="";peer=null;IncludeIPv4.IsChecked=false;
                            Set(Phase.Available,"Cambió la identidad de uno de los equipos. Revisa y retira la autorización anterior.");
                            continue;
                        }
                        var saved=entries.SingleOrDefault(d=>d.Origin==active.Origin && d.Number==target.Number);
                        string label=saved is {Alias.Length:>0}?saved.Alias+" · "+target.Description:target.Description;
                        bool trusted=decision==IncomingDecision.Accept;
                        if(BackgroundActive && !ListeningInForeground){
                            IncludeIPv4.IsChecked=false;
                            owner!.PresentIncoming((trusted?"Equipo de confianza · ":"Solicitud de ")+label);
                        }
                        if(trusted){
                            automatic=saved!.Id;
                            Set(Phase.Ringing,"Equipo de confianza · "+label);
                            await Decide(true);continue;
                        }
                        Caller.Text="Llamada de "+label;
                        Set(Phase.Ringing,"Verifica el número antes de aceptar.");Reject.Focus();Reject.BringIntoView();
                    }else Feedback.Text="Esperando a "+target.Description+".";
                    continue;
                }
                if(rid!=id){if(type=="end")continue;throw new InvalidDataException();}
                if(type=="end"){
                    string reason=Error(Field(msg,"reason"));
                    if(session?.Exchanged==true && Field(msg,"reason") is "offline" or "complete")return;
                    if(session!=null){Stop(reason);return;}
                    rid=requested="";peer=null;automatic=null;IncludeIPv4.IsChecked=false;
                    Set(Phase.Available,reason);continue;
                }
                if(type=="accepted" && phase==(host?Phase.Accepting:Phase.Calling) && peer!=null){
                    if(automatic!=null && (!host || !AutoAllowed ||
                       RecentDevices.Decide(DeviceStore.Load(),active.Origin,peer,active.Number,active.LocalTag,true)!=IncomingDecision.Accept)){
                        Stop("Ya no hay permiso para aceptar esta llamada.");return;
                    }
                    string? address=null;
                    if(IncludeIPv4.IsChecked==true){
                        IncludeIPv4.IsChecked=false;address=DirectIPv4.Read();
                        if(address==null){Stop("No hay una única IPv4 privada válida. Intenta sin esa opción.");return;}
                    }
                    var call=session=new QuickCall(active,peer,rid,host,automatic);
                    Set(Phase.Negotiating,automatic==null?"Abriendo la conexión directa…":"Conexión automática · "+peer.Description);
                    _=Dispatcher.InvokeAsync(()=>Open(call,address));
                    continue;
                }
                if(type is "offer" or "answer" && phase==Phase.Negotiating && session!=null){
                    session.Remote(type,Field(msg,"code"));continue;
                }
                throw new InvalidDataException();
            }
        }catch(Exception ex){
            // Signaling can disappear after answer, while ICE is still connecting.
            if(session?.Exchanged==true && ex is System.Net.WebSockets.WebSocketException or EndOfStreamException or OperationCanceledException)return;
            if(client==active && session?.Opened!=true)Stop("Se interrumpió el servicio. Vuelve a activar tu número.");
        }
    }
    void Open(QuickCall call,string? address){
        if(session!=call || call.Closed)return;
        try{
            if(!Usable || call.PermissionId!=null && !AutoAllowed){call.Cancel();return;}
            new DirectWindow(call.Host,true,address,call){Owner=owner}.ShowDialog();
        }
        catch(Exception){call.Cancel();}
        finally{
            if(session==call){
                var resume=call.Opened && BackgroundActive && owner is {CanQuick:true}?preference:null;
                Stop(temporary?"Asistencia finalizada. El código ya no sirve.":"Llamada finalizada. Activa tu número para volver a recibir llamadas.");
                if(resume!=null)_=StartAsync(null,resume:resume);
            }
            Refresh();
        }
    }
    void Refresh(string? selected=null){
        if(temporary)return;
        try{devices=DeviceStore.Load();}
        catch(Exception){devices=[];Feedback.Text="No se pudo leer el historial local.";}
        Filter(selected);
    }
    void Filter(string? selected=null){
        var entries=RecentDevices.List(devices,directory,Search.Text,SavedOnly.IsChecked==true,TrustedOnly.IsChecked==true).ToList();
        History.ItemsSource=entries;
        Empty.Text=devices.Count==0?"Al conectar por primera vez, aquí verás tus equipos.":"No hay equipos que coincidan.";
        Empty.Visibility=entries.Count==0?Visibility.Visible:Visibility.Collapsed;
        History.Visibility=entries.Count==0?Visibility.Collapsed:Visibility.Visible;
        All.Visibility=!directory && devices.Count>0?Visibility.Visible:Visibility.Collapsed;
        Clear.Visibility=directory && devices.Any(d=>!d.Favorite)?Visibility.Visible:Visibility.Collapsed;
        History.SelectedItem=entries.Find(d=>d.Id==selected);
        UpdateTrust();
    }
    void UpdateTrust(){
        if(temporary){TrustSummary.Visibility=TrustSettings.Visibility=Visibility.Collapsed;return;}
        bool available=phase==Phase.Available && client!=null;
        var selected=History.SelectedItem as RecentDevice;
        TrustSettings.Visibility=selected is {Favorite:true,Number.Length:12}?Visibility.Visible:Visibility.Collapsed;
        bool enabled=selected?.Permission!=null;
        Trust.IsChecked=enabled;
        Trust.IsEnabled=enabled || available && selected!=null && selected.Origin==client!.Origin;
        TrustHelp.Text=enabled
            ?"Activado para esta PC y el servidor original. Desmarca para volver a pedir confirmación."
            :Trust.IsEnabled?"Pantalla, control y archivos requieren permiso incluso si recibes en segundo plano."
            :"Para activarlo, conecta tu número en el servidor original del equipo.";
        int count=available?devices.Count(d=>d.Favorite && d.Origin==client!.Origin &&
            d.Permission is {} grant && grant.LocalTag==client.LocalTag && grant.LocalNumber==client.Number):0;
        TrustSummary.Text=count==0?"":$"Aceptación automática para {count} equipo(s) "+(BackgroundActive?"también en segundo plano.":"con esta pestaña en primer plano.");
        TrustSummary.Visibility=count>0?Visibility.Visible:Visibility.Collapsed;
    }
    void TrustClick(object sender,RoutedEventArgs e){
        if(temporary || History.SelectedItem is not RecentDevice d)return;
        bool allow=Trust.IsChecked==true;
        Trust.IsChecked=d.Permission!=null;
        try{
            if(allow){
                if(phase!=Phase.Available || !ListeningInForeground || client is not {} active || active.Origin!=d.Origin)return;
                string prompt=$"¿Aceptar sin preguntar las llamadas de {d.Label} ({RecentDevice.Grouped(d.Number)}) en esta PC ({RecentDevice.Grouped(active.Number)})?\n\nServidor de confianza · {d.Origin}\n\nSolo con tu número activo en primer plano o si habilitas Recibir en segundo plano. Se intercambiarán datos de conexión de red. La pantalla, el control y cada archivo requieren tu permiso. Puedes desmarcar esta opción cuando quieras.";
                if(!Confirm(prompt) || phase!=Phase.Available || active!=client || !Usable)return;
                DeviceStore.Change(d.Id,item=>{
                    if(item.Origin!=d.Origin || item.Number!=d.Number || item.Tag!=d.Tag)throw new InvalidOperationException();
                    return item.Authorize(active.Origin,active.Number,active.LocalTag);
                });
                Feedback.Text="Activaste la aceptación automática para "+RecentDevice.Grouped(d.Number)+".";
            }else{
                DeviceStore.Change(d.Id,item=>item with{Permission=null});
                Feedback.Text="Permiso retirado. Las próximas llamadas pedirán confirmación.";
                if(automatic==d.Id)Stop("Se retiró el permiso y se canceló la conexión.");
            }
            Refresh(d.Id);
        }catch(Exception){Feedback.Text="No se pudo actualizar el permiso de este equipo.";Refresh(d.Id);}
    }
    void FilterClick(object sender,RoutedEventArgs e)=>Filter();
    void SearchChanged(object sender,TextChangedEventArgs e){if(directory)Filter();}
    void HistoryChanged(object sender,SelectionChangedEventArgs e){
        Edit.Visibility=History.SelectedItem==null?Visibility.Collapsed:Visibility.Visible;
        UpdateTrust();Picture.Source=null;
        if(History.SelectedItem is not RecentDevice d)return;
        Identity.Text=(d.Favorite?"Guardado · ":"")+d.Label+(d.Alias==""?"":" · "+d.Alias);
        IdentityDetails.Text=(d.Reconnectable?RecentDevice.Grouped(d.Number)+" · "+d.PlatformLabel+" · "+d.Origin:"Invitación QR de un solo uso")+
            " · "+(d.Count==1?"1 conexión":d.Count+" conexiones");
        EditOptions.IsExpanded=false;
        Redial.Visibility=d.Number.Length==12?Visibility.Visible:Visibility.Collapsed;
        Pin.Visibility=d.Number.Length==12?Visibility.Visible:Visibility.Collapsed;
        Pin.Content=d.Favorite?"Quitar de guardados":"Guardar equipo";
        Alias.Text=d.Alias;
        try{Picture.Source=DeviceStore.Preview(d.Thumbnail);}catch(Exception){}
        Picture.Visibility=DeletePhoto.Visibility=Picture.Source==null?Visibility.Collapsed:Visibility.Visible;
    }
    async void ContactClick(object sender,RoutedEventArgs e){
        if(sender is Button {DataContext:RecentDevice d})await Reconnect(d);
    }
    async void RedialClick(object sender,RoutedEventArgs e){
        if(History.SelectedItem is RecentDevice d)await Reconnect(d);
    }
    async Task Reconnect(RecentDevice d){
        if(!CanConnect || !d.Reconnectable)return;
        Page.ScrollToTop();
        if(client!=null && client.Origin!=d.Origin){Feedback.Text="Desconecta tu número para cambiar de servidor.";return;}
        if(client==null)await StartAsync(d);
        else await DialAsync(d.Number);
    }
    void Change(Func<RecentDevice,RecentDevice?> update){
        if(History.SelectedItem is not RecentDevice d)return;
        try{DeviceStore.Change(d.Id,update);Refresh(d.Id);}
        catch(Exception){Feedback.Text="Revisa el alias y el límite de 30 equipos guardados.";}
    }
    void RenameClick(object sender,RoutedEventArgs e)=>Change(d=>d with{Alias=string.IsNullOrWhiteSpace(Alias.Text)?"":RecentDevice.Clean(Alias.Text)});
    void DeletePhotoClick(object sender,RoutedEventArgs e)=>Change(d=>d with{Thumbnail=null});
    void PinClick(object sender,RoutedEventArgs e){
        if(History.SelectedItem is RecentDevice{Favorite:true} &&
            !Confirm("Al quitarlo de guardados se retira la aceptación automática y se borra su miniatura. ¿Continuar?"))return;
        Change(d=>d.SetFavorite(!d.Favorite));
    }
    bool Confirm(string text)=>MessageBox.Show(Window.GetWindow(this),text,"Historial local de Kiwy",
        MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No)==MessageBoxResult.Yes;
    void ForgetClick(object sender,RoutedEventArgs e){
        if(Confirm("¿Olvidar este equipo, su aceptación automática, identidad, alias y miniatura?"))Change(_=>null);
    }
    void ClearClick(object sender,RoutedEventArgs e){
        if(!Confirm("¿Borrar el historial de los equipos que no están guardados?"))return;
        try{DeviceStore.ClearRecent();Refresh();}catch(Exception){Feedback.Text="No se pudo borrar el historial.";}
    }
}
