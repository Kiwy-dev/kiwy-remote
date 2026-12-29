using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Interop;
using Microsoft.Web.WebView2.Core;

namespace KiwyRemote;

internal partial class AssistanceWindow : Window
{
    const string Origin="https://kiwy-assistance.invalid/";
    readonly bool host;
    readonly PairingClient.Room room;
    readonly PairingClient client;
    readonly CancellationToken cancellation;
    readonly SessionInput input=new();
    readonly System.Windows.Threading.DispatcherTimer clock=new(){Interval=TimeSpan.FromMilliseconds(500)};
    bool closed,initialized,selected,signalled,connected,loaded;
    long expires,deadline;
    string? pending;
    public bool Received {get;private set;}
    public string Result {get;private set;}="Asistencia terminada.";

    public AssistanceWindow(bool host,PairingClient.Room room,PairingClient client,CancellationToken cancellation){
        InitializeComponent();
        this.host=host;this.room=room;this.client=client;this.cancellation=cancellation;
        Peer.Text=(host?"Compartir con ":"Conectado con ")+room.Peer;
        State.Text=host?"Elige una fuente cuando estés listo.":"Esperando la pantalla del otro equipo.";
        if(host){Width=530;Height=355;Topmost=true;}
        StateChanged+=(_,_)=>{if(host && WindowState==WindowState.Minimized)Finish("Se detuvo la pantalla al minimizar.");};
        Loaded+=async (_,_)=>await Start();
        Closing+=(_,_)=>{
            closed=true;clock.Stop();input.Dispose();
            if(initialized)try{Post(new{type="end"});}catch(Exception){}
            Surface.Dispose();
        };
        clock.Tick+=(_,_)=>{
            if(closed)return;
            if(host && (!IsVisible || Owner?.WindowState==WindowState.Minimized)){
                Finish("Se detuvo la asistencia al ocultar la ventana.");
                return;
            }
            if(input.Allowed && !input.CanContinue())RevokeLocal();
            if(DateTimeOffset.UtcNow.ToUnixTimeSeconds()>=expires || cancellation.IsCancellationRequested ||
               (deadline!=0 && Environment.TickCount64>deadline && !connected))
                Finish("Se cerró la asistencia por vencimiento o falta de conexión.");
        };
        expires=room.Expires;
        if(!host)deadline=Environment.TickCount64+180000;
        clock.Start();
    }
    void Finish(string reason){
        if(closed)return;
        Result=reason;
        Close();
    }
    void StopSession(object sender,RoutedEventArgs e)=>Close();
    void EnterVideo(object sender,RoutedEventArgs e){
        if(initialized && !closed){Surface.Focus();Post(new{type="focus"});}
    }
    void RevokeInput(object sender,RoutedEventArgs e)=>RevokeLocal();
    void RevokeLocal(){
        input.Dispose();
        Revoke.Visibility=Visibility.Collapsed;
        State.Text="Solo vista. Se retiró el control de esta sesión.";
        try{Post(new{type="revoke"});}catch(Exception){Finish("Control retirado.");}
    }
    void Post(object data)=>Surface.CoreWebView2.PostWebMessageAsJson(JsonSerializer.Serialize(data));
    public void UpdateRoom(PairingClient.Room latest){
        expires=latest.Expires;
        if(closed || Received || string.IsNullOrEmpty(latest.Sdp))return;
        pending=latest.Sdp;
        Deliver();
    }
    void Deliver(){
        if(!initialized || pending==null || (host && !signalled))return;
        Received=true;
        Post(new{type="remote",sdp=pending});
        deadline=Environment.TickCount64+45000;
        pending=null;
    }
    async Task Start(){
        if(loaded)return;loaded=true;
        try{
            var env=await CoreWebView2Environment.CreateAsync(null,Path.Combine(Profile.Folder,"Assistance"));
            if(closed)return;
            var options=env.CreateCoreWebView2ControllerOptions();options.IsInPrivateModeEnabled=true;
            await Surface.EnsureCoreWebView2Async(env,options);
            if(closed)return;
            var core=Surface.CoreWebView2;
            core.Settings.AreHostObjectsAllowed=false;
            core.Settings.IsWebMessageEnabled=true;
            core.Settings.IsPasswordAutosaveEnabled=false;
            core.Settings.IsGeneralAutofillEnabled=false;
            core.Settings.AreDevToolsEnabled=false;
            core.Settings.AreDefaultContextMenusEnabled=false;
            core.Settings.AreBrowserAcceleratorKeysEnabled=false;
            core.Settings.IsStatusBarEnabled=false;
            core.Settings.IsZoomControlEnabled=false;
            bool navigated=false;
            core.NavigationStarting+=(_,e)=>{
                e.Cancel=navigated || e.Uri!=Origin;
                if(!e.Cancel)navigated=true;
            };
            core.NewWindowRequested+=(_,e)=>e.Handled=true;
            core.PermissionRequested+=(_,e)=>e.State=CoreWebView2PermissionState.Deny;
            core.DownloadStarting+=(_,e)=>e.Cancel=true;
            core.ScreenCaptureStarting+=(_,e)=>{
                // Leave the system picker in charge. Never auto-select or auto-grant.
                if(!host || closed || selected || core.Source!=Origin || !IsActive)e.Cancel=true;
            };
            core.AddWebResourceRequestedFilter("*",CoreWebView2WebResourceContext.All);
            core.WebResourceRequested+=(_,e)=>{
                string? asset=e.Request.Uri switch{Origin=>"Kiwy.Assistance.html",Origin+"session.js"=>"Kiwy.Assistance.js",_=>null};
                var bytes=asset==null?null:typeof(AssistanceWindow).Assembly.GetManifestResourceStream(asset);
                var mime=asset=="Kiwy.Assistance.js"?"text/javascript":"text/html";
                e.Response=env.CreateWebResourceResponse(bytes,bytes==null?403:200,bytes==null?"Denied":"OK",
                    "Content-Type: "+mime+"; charset=utf-8\r\nCache-Control: no-store\r\n"+
                    "Content-Security-Policy: default-src 'none'; script-src 'self'; style-src 'unsafe-inline'; media-src blob:; base-uri 'none'; frame-ancestors 'none'");
            };
            core.WebMessageReceived+=(_,e)=>{
                if(closed || core.Source!=Origin || e.Source!=Origin)return;
                var raw=e.WebMessageAsJson;
                if(raw.Length>135000)return;
                // Never show a native modal prompt on WebView's event stack.
                _=Dispatcher.InvokeAsync(()=>Receive(raw));
            };
            core.ProcessFailed+=(_,_)=>Dispatcher.InvokeAsync(()=>Finish("Se interrumpió el motor de video."));
            core.Navigate(Origin);
        }catch(Exception){Finish("No se pudo abrir el motor local. Actualiza WebView2 Runtime.");}
    }
    async void Receive(string raw){
        if(closed || cancellation.IsCancellationRequested)return;
        try{
            if(Surface.CoreWebView2.Source!=Origin)return;
            using var doc=JsonDocument.Parse(raw);
            var msg=doc.RootElement;
            switch(msg.GetProperty("type").GetString()){
                case "loaded" when !initialized:
                    initialized=true;
                    Post(new{type="init",host,control=room.Control,ice=room.Servers});
                    Deliver();break;
                case "selected" when host && initialized && !selected:
                    selected=true;
                    bool display=msg.GetProperty("monitor").GetBoolean();
                    bool eligible=display && room.Control && SessionInput.SingleMonitor() &&
                        msg.TryGetProperty("width",out var width) && width.TryGetInt32(out var w) && w>0 &&
                        msg.TryGetProperty("height",out var height) && height.TryGetInt32(out var h) && h>0;
                    bool allow=eligible && MessageBox.Show(this,
                        $"¿Permitir que {room.Peer} use el teclado y el ratón de toda esta PC durante esta asistencia?\n\nElige No para compartir solo video. Puedes retirar el control o pulsar Ctrl + Alt + F8 para terminar.",
                        "Control remoto de esta pantalla",MessageBoxButton.YesNo,MessageBoxImage.Warning,MessageBoxResult.No)==MessageBoxResult.Yes;
                    if(closed || cancellation.IsCancellationRequested)return;
                    allow=allow && input.Enable(new WindowInteropHelper(this).Handle,()=>Finish("Asistencia detenida desde el teclado."));
                    Revoke.Visibility=allow?Visibility.Visible:Visibility.Collapsed;
                    State.Text=allow?"Control permitido · Ctrl + Alt + F8 termina la asistencia.":"Solo vista · No se autorizó el control o la fuente no es compatible.";
                    Post(new{type="start",control=allow});
                    deadline=Environment.TickCount64+60000;
                    break;
                case "signal" when initialized && !signalled && (host?selected:Received):
                    signalled=true;
                    await client.Signal(host,msg.GetProperty("sdp").GetString()!,cancellation);
                    if(!closed)Deliver();
                    break;
                case "connected": connected=true;break;
                case "input" when host && selected && connected && input.Allowed:
                    if(!input.Accept(msg))RevokeLocal();
                    break;
                case "revoked" when host && input.Allowed:RevokeLocal();break;
                case "video" when !host:
                    State.Text=msg.GetProperty("enabled").GetBoolean() && room.Control
                        ?"Control autorizado. Pulsa F8 para volver a Kiwy.":"Solo vista · El anfitrión conserva el control.";
                    FocusVideo.Visibility=Visibility.Visible;
                    break;
                case "focus":Stop.Focus();break;
                case "end":Finish("La otra persona dejó de compartir, se canceló la selección o se interrumpió la conexión.");break;
            }
        }catch(Exception){Finish("No se pudo continuar con la asistencia. Comprueba la red y vuelve a vincular.");}
    }
}
