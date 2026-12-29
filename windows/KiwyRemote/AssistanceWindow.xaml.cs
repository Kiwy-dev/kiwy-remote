using System.Text.Json;
using System.Windows;
using System.Windows.Interop;

namespace KiwyRemote;

internal partial class AssistanceWindow : Window
{
    const string Origin=LocalRtc.Screen;
    readonly bool host;
    readonly bool direct;
    readonly string? localIPv4;
    readonly PairingClient.Room room;
    readonly Func<bool,string,CancellationToken,Task> signal;
    readonly CancellationToken cancellation;
    readonly SessionInput input=new();
    readonly System.Windows.Threading.DispatcherTimer clock=new(){Interval=TimeSpan.FromMilliseconds(500)};
    bool closed,initialized,selected,signalled,connected,loaded;
    long expires,deadline;
    string? pending;
    string? historyId;
    bool videoShown;
    public string? HistoryId {
        get=>historyId;
        set{historyId=value;if(!host && videoShown && value!=null)KeepPreview.Visibility=Visibility.Visible;}
    }
    bool previewPending;
    public bool Received {get;private set;}
    public string Result {get;private set;}="Asistencia terminada.";

    public AssistanceWindow(bool host,PairingClient.Room room,PairingClient client,CancellationToken cancellation)
        :this(host,room,client.Signal,cancellation){}

    public AssistanceWindow(bool host,PairingClient.Room room,Func<bool,string,CancellationToken,Task> signal,
        CancellationToken cancellation,string? localIPv4=null,bool direct=false){
        this.direct=direct;
        this.localIPv4=localIPv4;
        InitializeComponent();
        this.host=host;this.room=room;this.signal=signal;this.cancellation=cancellation;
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
            if((!connected && expires!=0 && DateTimeOffset.UtcNow.ToUnixTimeSeconds()>=expires) || cancellation.IsCancellationRequested ||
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
    void PreviewClick(object sender,RoutedEventArgs e){
        if(closed || host || HistoryId==null || !connected || !Received || previewPending)return;
        if(MessageBox.Show(this,"¿Guardar una imagen pequeña de la pantalla que estás viendo? Puede contener datos privados. Se guardará solo en el historial de este usuario de Windows.",
            "Guardar una miniatura",MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No)!=MessageBoxResult.Yes)return;
        if(closed || !connected || cancellation.IsCancellationRequested)return;
        previewPending=true;KeepPreview.IsEnabled=false;
        try{Post(new{type="preview"});}catch(Exception){Finish("Se perdió la conexión de pantalla.");}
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
            await LocalRtc.Open(Surface,Origin,()=>closed,Receive,
                ()=>Finish("Se interrumpió el motor de video."),()=>host && !selected && IsActive);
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
                    if(localIPv4==null)Post(new{type="init",host,control=room.Control,ice=room.Servers,direct});
                    else Post(new{type="init",host,control=room.Control,ice=room.Servers,direct,localIPv4});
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
                    await signal(host,msg.GetProperty("sdp").GetString()!,cancellation);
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
                    videoShown=true;if(HistoryId!=null)KeepPreview.Visibility=Visibility.Visible;
                    FocusVideo.Visibility=Visibility.Visible;
                    break;
                case "preview" when !host && connected && HistoryId!=null && previewPending:
                    previewPending=false;KeepPreview.IsEnabled=true;
                    try{
                        var jpeg=Convert.FromBase64String(msg.GetProperty("jpeg").GetString()!);
                        DeviceStore.Preview(jpeg);
                        DeviceStore.Change(HistoryId,d=>d with{Thumbnail=jpeg});
                        KeepPreview.Content="Miniatura guardada · Actualizar";
                    }catch(Exception){KeepPreview.Content="Error al guardar · Reintentar";}
                    break;
                case "focus":Stop.Focus();break;
                case "end":Finish("La otra persona dejó de compartir, se canceló la selección o se interrumpió la conexión.");break;
            }
        }catch(Exception){Finish("No se pudo continuar con la asistencia. Comprueba la red y vuelve a vincular.");}
    }
}
