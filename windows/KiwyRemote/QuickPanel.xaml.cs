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
    const string DefaultServer="";
    enum Phase {Off,Connecting,Available,Calling,Ringing,Accepting,Negotiating}
    Phase phase;
    QuickClient? client;
    QuickCall? session;
    QuickPeer? peer;
    string rid="",requested="";
    bool host;
    readonly DispatcherTimer limit=new(){Interval=TimeSpan.FromSeconds(1)};
    long timeout;
    public QuickPanel(){
        InitializeComponent();
        Server.Text=DefaultServer;
        MainWindow.EnableAnnouncements(Feedback);MainWindow.EnableAnnouncements(Caller);
        Loaded+=(_,_)=>Refresh();
        Unloaded+=(_,_)=>Stop();
        limit.Tick+=(_,_)=>{if(session?.Opened==true)limit.Stop();else if(Environment.TickCount64>=timeout)Stop("La llamada venció. Vuelve a intentarlo.");};
    }
    bool Usable=>IsVisible && Window.GetWindow(this) is MainWindow owner && owner.CanQuick &&
        owner.WindowState!=WindowState.Minimized;
    void Set(Phase state,string text){
        phase=state;Feedback.Text=text;
        bool offline=state is Phase.Off or Phase.Connecting;
        Setup.Visibility=offline?Visibility.Visible:Visibility.Collapsed;
        Start.IsEnabled=Server.IsEnabled=DeviceName.IsEnabled=state==Phase.Off;
        Online.Visibility=offline?Visibility.Collapsed:Visibility.Visible;
        Dialer.Visibility=state==Phase.Available?Visibility.Visible:Visibility.Collapsed;
        Request.Visibility=state==Phase.Ringing?Visibility.Visible:Visibility.Collapsed;
        Options.IsEnabled=state is Phase.Off or Phase.Available or Phase.Ringing;
        Redial.IsEnabled=state is Phase.Off or Phase.Available;
        if(state is Phase.Negotiating or Phase.Calling or Phase.Ringing or Phase.Accepting){
            timeout=Environment.TickCount64+(state==Phase.Negotiating?120000:60000);limit.Start();
        }else limit.Stop();
    }
    public void Stop(string message="Número desconectado."){
        if(session?.Opened!=true){session?.Cancel();client?.Dispose();}
        client=null;session=null;peer=null;requested=rid="";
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
        if(Window.GetWindow(this) is MainWindow owner)owner.DirectTab.IsSelected=true;
    }
    async void StartClick(object sender,RoutedEventArgs e)=>await StartAsync(null);
    async Task StartAsync(RecentDevice? saved){
        if(phase!=Phase.Off)return;
        if(!Usable){Feedback.Text="Termina la otra sesión antes de activar tu número.";return;}
        QuickClient? active=null;
        try{
            var origin=PairingClient.ParseOrigin(saved?.Origin??Server.Text);
            string name=RecentDevice.Clean(DeviceName.Text,48);
            if(saved==null && MessageBox.Show(Window.GetWindow(this),
                $"¿Confiar en {origin.Authority} para asignar tu número y dirigir las llamadas? El servidor recibe tu identificador privado de este servicio, nombre y datos de conexión.",
                "Activar número de Kiwy",MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No)!=MessageBoxResult.Yes)return;
            if(!Usable)return;
            Server.Text=origin.GetLeftPart(UriPartial.Authority);
            client=active=new QuickClient(origin);
            Set(Phase.Connecting,"Activando tu número…");
            await active.Connect(DeviceStore.Key(active.Origin),name);
            if(client!=active)return;
            if(!Usable){Stop();return;}
            Service.Text="Mi número · "+active.Origin;
            Number.Text=RecentDevice.Grouped(active.Number);
            Set(Phase.Available,"Listo para recibir llamadas.");
            _=Listen(active);
            if(saved!=null)await DialAsync(saved.Number);
        }catch(Exception e){
            if(client==active)Stop(e is FormatException?e.Message:"No se pudo activar tu número. Revisa el servidor HTTPS y la conexión.");
        }
    }
    async void CallClick(object sender,RoutedEventArgs e)=>await DialAsync(Dial.Text);
    async void DialKey(object sender,KeyEventArgs e){if(e.Key==Key.Enter){e.Handled=true;await DialAsync(Dial.Text);}}
    async Task DialAsync(string number){
        if(phase!=Phase.Available || client is not {} active || !Usable)return;
        try{
            requested=QuickProtocol.Number(number);
            if(requested==active.Number){Feedback.Text="Introduce el número del otro equipo.";return;}
            host=false;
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
            Set(Phase.Accepting,accept?"Aceptando llamada…":"Rechazando llamada…");
            string old=rid;
            if(!accept){rid="";peer=null;Set(Phase.Available,"Llamada rechazada.");}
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
                    if(!Match(DeviceStore.Load(),active.Origin,target)){
                        Stop("La identidad de ese número cambió. Verifica el equipo por otro medio antes de olvidarlo.");return;
                    }
                    rid=id;peer=target;host=type=="ring";
                    if(host){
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
                    rid=requested="";peer=null;IncludeIPv4.IsChecked=false;
                    Set(Phase.Available,reason);continue;
                }
                if(type=="accepted" && phase==(host?Phase.Accepting:Phase.Calling) && peer!=null){
                    string? address=null;
                    if(IncludeIPv4.IsChecked==true){
                        IncludeIPv4.IsChecked=false;address=DirectIPv4.Read();
                        if(address==null){Stop("No hay una única IPv4 privada válida. Intenta sin esa opción.");return;}
                    }
                    var call=session=new QuickCall(active,peer,rid,host);
                    Set(Phase.Negotiating,"Abriendo la conexión directa…");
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
        try{
            var entries=DeviceStore.Load().Where(d=>d.Favorite || SavedOnly.IsChecked!=true).OrderByDescending(d=>d.Favorite).ToList();
            History.ItemsSource=entries;
            Empty.Visibility=entries.Count==0?Visibility.Visible:Visibility.Collapsed;
            History.SelectedItem=entries.Find(d=>d.Id==selected)??entries.FirstOrDefault();
        }catch(Exception){Feedback.Text="No se pudo leer el historial local.";}
    }
    void FilterClick(object sender,RoutedEventArgs e)=>Refresh();
    void HistoryChanged(object sender,SelectionChangedEventArgs e){
        Edit.Visibility=History.SelectedItem==null?Visibility.Collapsed:Visibility.Visible;
        Picture.Source=null;
        if(History.SelectedItem is not RecentDevice d)return;
        Identity.Text=(d.Favorite?"Guardado · ":"")+d.Label+
            (d.Number==""?"":" · "+RecentDevice.Grouped(d.Number)+" · "+d.Platform+" · "+d.Origin)+
            " · "+(d.Count==1?"1 conexión":d.Count+" conexiones");
        Redial.Visibility=d.Number.Length==12?Visibility.Visible:Visibility.Collapsed;
        Pin.Visibility=d.Number.Length==12?Visibility.Visible:Visibility.Collapsed;
        Pin.Content=d.Favorite?"Quitar de guardados":"Guardar equipo";
        Alias.Text=d.Alias;
        try{Picture.Source=DeviceStore.Preview(d.Thumbnail);}catch(Exception){}
        Picture.Visibility=DeletePhoto.Visibility=Picture.Source==null?Visibility.Collapsed:Visibility.Visible;
    }
    async void RedialClick(object sender,RoutedEventArgs e){
        if(History.SelectedItem is not RecentDevice d || d.Number.Length!=12)return;
        if(client!=null && client.Origin!=d.Origin){Feedback.Text="Desconecta tu número para cambiar de servidor.";return;}
        if(client==null){
            if(!d.Favorite){Server.Text=d.Origin;Dial.Text=d.Number;Feedback.Text="Activa tu número para volver a llamar o guarda este equipo.";Start.BringIntoView();return;}
            await StartAsync(d);
        }else await DialAsync(d.Number);
    }
    void Change(Func<RecentDevice,RecentDevice?> update){
        if(History.SelectedItem is not RecentDevice d)return;
        try{DeviceStore.Change(d.Id,update);Refresh(d.Id);}
        catch(Exception){Feedback.Text="Revisa el alias y el límite de 30 equipos guardados.";}
    }
    void RenameClick(object sender,RoutedEventArgs e)=>Change(d=>d with{Alias=string.IsNullOrWhiteSpace(Alias.Text)?"":RecentDevice.Clean(Alias.Text)});
    void DeletePhotoClick(object sender,RoutedEventArgs e)=>Change(d=>d with{Thumbnail=null});
    void PinClick(object sender,RoutedEventArgs e){
        if(History.SelectedItem is RecentDevice{Favorite:true,Thumbnail:not null} &&
            !Confirm("Al quitarlo de guardados también se borra la miniatura. ¿Continuar?"))return;
        Change(d=>d with{Favorite=!d.Favorite,Thumbnail=null});
    }
    bool Confirm(string text)=>MessageBox.Show(Window.GetWindow(this),text,"Historial local de Kiwy",
        MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No)==MessageBoxResult.Yes;
    void ForgetClick(object sender,RoutedEventArgs e){
        if(Confirm("¿Olvidar este equipo, su identidad guardada, alias y miniatura?"))Change(_=>null);
    }
    void ClearClick(object sender,RoutedEventArgs e){
        if(!Confirm("¿Borrar el historial de los equipos que no están guardados?"))return;
        try{DeviceStore.ClearRecent();Refresh();}catch(Exception){Feedback.Text="No se pudo borrar el historial.";}
    }
}
