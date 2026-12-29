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
    bool directory;
    List<RecentDevice> devices=[];
    internal static readonly DependencyProperty CanConnectProperty=DependencyProperty.Register(nameof(CanConnect),typeof(bool),typeof(QuickPanel),new PropertyMetadata(true));
    public bool CanConnect {get=>(bool)GetValue(CanConnectProperty);private set=>SetValue(CanConnectProperty,value);}
    QuickClient? client;
    QuickCall? session;
    QuickPeer? peer;
    string rid="",requested="";
    bool host;
    string? automatic;
    bool ListeningInForeground=>Usable && Window.GetWindow(this)?.IsActive==true;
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
        limit.Tick+=(_,_)=>{if(session?.Opened==true)limit.Stop();else if(Environment.TickCount64>=timeout)Stop("La llamada venció. Vuelve a intentarlo.");};
    }
    internal void AssistanceOnly()=>ManualServer.Visibility=Visibility.Visible;
    internal void ShowDirectory(bool enabled){
        directory=enabled;
        Filters.Visibility=Clear.Visibility=enabled?Visibility.Visible:Visibility.Collapsed;
        All.Visibility=enabled?Visibility.Collapsed:Visibility.Visible;
        Title.Text=enabled?"Mis equipos":"Recientes";
        History.MaxHeight=enabled?380:245;
        Help.IsChecked=More.IsChecked=false;
        Page.ScrollToTop();
        Refresh();
    }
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
        Number.Text="Sin activar";
        Service.Text="Actívalo para recibir solicitudes.";
        try{
            var origin=PairingClient.ParseOrigin(Server.Text).GetLeftPart(UriPartial.Authority);
            string existing=DeviceStore.ExistingNumber(origin);
            if(existing.Length==12){
                Number.Text=RecentDevice.Grouped(existing);
                Service.Text="Inactivo · Actívalo para recibir solicitudes.";
            }
            if(origin!=DefaultServer)Service.Text+=" "+origin;
        }catch(FormatException){Service.Text="Revisa el servidor en Opciones de conexión.";}
        catch(Exception){Service.Text="No se pudo leer el número de esta PC.";}
    }
    bool Usable=>IsVisible && Window.GetWindow(this) is MainWindow owner && owner.CanQuick &&
        owner.WindowState!=WindowState.Minimized;
    void Set(Phase state,string text){
        phase=state;Feedback.Text=text;
        UpdateTrust();
        bool offline=state==Phase.Off;
        CanConnect=state is Phase.Off or Phase.Available;
        Start.Visibility=offline?Visibility.Visible:Visibility.Collapsed;
        Server.IsEnabled=DeviceName.IsEnabled=offline;
        ChangeHint.Visibility=Disconnect.Visibility=offline?Visibility.Collapsed:Visibility.Visible;
        Disconnect.Content=state is Phase.Calling or Phase.Connecting?"Cancelar":"Desconectar";
        CopyNumber.Visibility=state is Phase.Off or Phase.Connecting?Visibility.Collapsed:Visibility.Visible;
        Dialer.Visibility=CanConnect?Visibility.Visible:Visibility.Collapsed;
        Request.Visibility=state==Phase.Ringing?Visibility.Visible:Visibility.Collapsed;
        Options.IsEnabled=state is Phase.Off or Phase.Available or Phase.Ringing;
        Redial.IsEnabled=CanConnect;
        if(offline)InactiveNumber();
        else if(state==Phase.Connecting){Number.Text="Activando…";Service.Text="";}
        if(!CanConnect)Page.ScrollToTop();
        if(state is Phase.Negotiating or Phase.Calling or Phase.Ringing or Phase.Accepting){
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
    void StopClick(object sender,RoutedEventArgs e)=>Stop();
    void CopyClick(object sender,RoutedEventArgs e){
        try{if(client!=null)Clipboard.SetText(client.Number);}
        catch(Exception){Feedback.Text="No se pudo copiar el número.";}
    }
    void OpenManual(object sender,RoutedEventArgs e){
        if(Window.GetWindow(this) is MainWindow owner)owner.ShowDirect(sender,e);
    }
    async void StartClick(object sender,RoutedEventArgs e)=>await StartAsync(null);
    async Task StartAsync(RecentDevice? saved,string? dial=null){
        if(phase!=Phase.Off)return;
        if(!Usable){Feedback.Text="Termina la otra sesión antes de activar tu número.";return;}
        QuickClient? active=null;
        try{
            var origin=PairingClient.ParseOrigin(saved?.Origin??Server.Text);
            string name=RecentDevice.Clean(DeviceName.Text,48);
            if(saved?.Favorite!=true && MessageBox.Show(Window.GetWindow(this),
                $"¿Activar tu número con {origin.Authority}?\n\nEl servidor recibe tu identificador, tu nombre ({name}) y datos de conexión. Cloudflare recibe tu IP para buscar una ruta directa. Tú decides si compartes pantalla, control o archivos.",
                "Activar número de Kiwy",MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No)!=MessageBoxResult.Yes)return;
            if(!Usable)return;
            Server.Text=origin.GetLeftPart(UriPartial.Authority);
            client=active=new QuickClient(origin);
            Set(Phase.Connecting,"Activando tu número…");
            await active.Connect(DeviceStore.Key(active.Origin),name);
            if(client!=active)return;
            if(!Usable){Stop();return;}
            Service.Text="Activo · Mantén Inicio o Equipos abierto."+(active.Origin==DefaultServer?"":" "+active.Origin);
            Number.Text=RecentDevice.Grouped(active.Number);
            Set(Phase.Available,"");
            _=Listen(active);
            if(saved!=null)await DialAsync(saved.Number);
            else if(dial!=null)await DialAsync(dial);
            else Dial.Focus();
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
        if(phase!=Phase.Available || client is not {} active || !Usable)return;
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
        if(phase!=Phase.Ringing || !host || client is not {} active || !Usable)return;
        try{
            if(automatic!=null && (!ListeningInForeground || peer==null ||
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
                if(client!=active || session?.Opened==true)return;
                if(!Usable){Stop();return;}
                string type=Field(msg,"t"),id=Field(msg,"rid");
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
                    var entries=DeviceStore.Load();
                    if(!Match(entries,active.Origin,target)){
                        Stop("La identidad de ese número cambió. Verifica el equipo por otro medio antes de olvidarlo.");return;
                    }
                    rid=id;peer=target;host=type=="ring";
                    automatic=null;
                    if(host){
                        var decision=RecentDevices.Decide(entries,active.Origin,target,active.Number,active.LocalTag,ListeningInForeground);
                        if(decision==IncomingDecision.Reject){
                            await active.Send(new{t="reject",rid});
                            rid="";peer=null;IncludeIPv4.IsChecked=false;
                            Set(Phase.Available,"Cambió la identidad de uno de los equipos. Revisa y retira la autorización anterior.");
                            continue;
                        }
                        if(decision==IncomingDecision.Accept){
                            automatic=entries.Single(d=>d.Origin==active.Origin && d.Number==target.Number).Id;
                            Set(Phase.Ringing,"Equipo de confianza · "+target.Description);
                            await Decide(true);continue;
                        }
                        Caller.Text="Llamada de "+target.Description;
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
                    if(automatic!=null && (!host || !ListeningInForeground ||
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
        try{new DirectWindow(call.Host,true,address,call){Owner=Window.GetWindow(this)}.ShowDialog();}
        catch(Exception){call.Cancel();}
        finally{if(session==call)Stop("Llamada finalizada. Activa tu número para volver a recibir llamadas.");Refresh();}
    }
    void Refresh(string? selected=null){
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
        bool available=phase==Phase.Available && client!=null;
        var selected=History.SelectedItem as RecentDevice;
        TrustSettings.Visibility=selected is {Favorite:true,Number.Length:12}?Visibility.Visible:Visibility.Collapsed;
        bool enabled=selected?.Permission!=null;
        Trust.IsChecked=enabled;
        Trust.IsEnabled=enabled || available && selected!=null && selected.Origin==client!.Origin;
        TrustHelp.Text=enabled
            ?"Activado para esta PC y el servidor original. Desmarca para volver a pedir confirmación."
            :Trust.IsEnabled?"Solo si Inicio o Equipos está en primer plano. La pantalla, el control y los archivos siempre piden permiso."
            :"Para activarlo, conecta tu número en el servidor original del equipo.";
        int count=available?devices.Count(d=>d.Favorite && d.Origin==client!.Origin &&
            d.Permission is {} grant && grant.LocalTag==client.LocalTag && grant.LocalNumber==client.Number):0;
        TrustSummary.Text=count==0?"":$"Aceptación automática activa para {count} equipo(s) con esta pestaña en primer plano.";
        TrustSummary.Visibility=count>0?Visibility.Visible:Visibility.Collapsed;
    }
    void TrustClick(object sender,RoutedEventArgs e){
        if(History.SelectedItem is not RecentDevice d)return;
        bool allow=Trust.IsChecked==true;
        Trust.IsChecked=d.Permission!=null;
        try{
            if(allow){
                if(phase!=Phase.Available || !ListeningInForeground || client is not {} active || active.Origin!=d.Origin)return;
                string prompt=$"¿Aceptar sin preguntar las llamadas de {d.Label} ({RecentDevice.Grouped(d.Number)}) en esta PC ({RecentDevice.Grouped(active.Number)})?\n\nServidor de confianza · {d.Origin}\n\nSolo con tu número activo y la ventana de Inicio o Equipos en primer plano. Se intercambiarán datos de conexión de red. La pantalla, el control y cada archivo requieren tu permiso. Puedes desmarcar esta opción cuando quieras.";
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
