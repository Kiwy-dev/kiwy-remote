using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Microsoft.Win32;
using QRCoder;

namespace KiwyRemote;

internal partial class DirectWindow : Window
{
    readonly bool host;
    readonly string? localIPv4;
    readonly PairingClient.Ice[] ice;
    readonly CancellationTokenSource lifetime=new();
    readonly DispatcherTimer timer=new(){Interval=TimeSpan.FromMilliseconds(500)};
    readonly DirectFiles files;
    DirectFiles.Offer? announced;
    FileOfferNotice? fileNotice;
    readonly QuickCall? quick;
    RecentDevice? history;
    string FileLimit=>files.Version2?"300 GB":"25 MiB";
    long lastRender;
    string lastNotice="";
    bool initialized,loaded,submitted,opened,approved,ready,ended,selecting;
    long expires,deadline;
    string? code;
    DataObject? copied;
    AssistanceWindow? screen;
    PairingClient.Room? room;
    static long Now=>DateTimeOffset.UtcNow.ToUnixTimeSeconds();
    bool Locked=>!ready || ended || selecting || (host && screen!=null);
    bool Expired=>expires!=0 && (Now>=expires || Environment.TickCount64>=deadline);

    public DirectWindow(bool host,bool internet,string? localIPv4,QuickCall? quick=null){
        this.quick=quick;
        this.localIPv4=localIPv4;
        InitializeComponent();
        Width=Math.Min(Width,SystemParameters.WorkArea.Width);
        Height=Math.Min(Height,SystemParameters.WorkArea.Height);
        this.host=host;
        ice=internet?[new PairingClient.Ice("stun:stun.cloudflare.com:3478")]:[];
        files=new DirectFiles(Send);
        if(quick!=null){
            if(quick.Host!=host || quick.Closed)throw new InvalidOperationException();
            quick.Changed+=QuickChanged;
            ModeHeading.Text=quick.Temporary?"Asistencia temporal":"Por código";
            Title="Kiwy Remote · "+ModeHeading.Text;
            if(quick.PermissionId!=null){
                if(!quick.StillAuthorized(DeviceStore.Load()))throw new InvalidOperationException();
                Title="Kiwy Remote · Conexión automática";
                MainWindow.EnableAnnouncements(AutomaticPeer);
                AutomaticBanner.Visibility=Visibility.Visible;
                AutomaticPeer.Text="Llamada aceptada automáticamente · "+quick.Peer.Description;
            }
            PeerLabel.Text=quick.Peer.Description;
            PeerLabel.Visibility=Visibility.Visible;
            Feedback.Text="Conectando con "+quick.Peer.Description+"…";
        }
        MainWindow.EnableAnnouncements(Feedback);
        MainWindow.EnableAnnouncements(FileState);
        EntryHeading.Text=host?"2. Introduce la respuesta":"1. Introduce la invitación";
        EntryHelp.Text=host?"Pega el código que empieza con K1A.":"Pide el código completo que empieza con K1O.";
        Submit.Content=host?"Conectar":"Crear respuesta";
        OutputHeading.Text=host?"1. Envía la invitación":"2. Devuelve la respuesta";
        OutputHelp.Text=(host?"El otro equipo debe abrir Directo y usar esta invitación.":"El primer equipo debe introducir esta respuesta.")+
            " Muestra el QR o copia el código completo. Contiene direcciones de red. Compártelo en privado.";
        Share.Visibility=host?Visibility.Visible:Visibility.Collapsed;
        ScreenHelp.Text=host?
            "Elige una ventana para solo vista. Para permitir el control, elige la pantalla completa con un único monitor y confirma el permiso. Mientras compartas, los archivos estarán bloqueados.":
            "Quien creó la invitación decide si comparte su pantalla. Cuando llegue la solicitud podrás aceptarla o salir.";
        Loaded+=async (_,_)=>{
            if(loaded)return;
            loaded=true;
            try{
                await LocalRtc.Open(Surface,LocalRtc.Data,()=>ended,Receive,
                    ()=>Finish("Se interrumpió la conexión. Vuelve a crear la invitación."));
            }catch(Exception){Finish("No se pudo abrir WebView2. Comprueba que WebView2 Runtime esté actualizado.");}
        };
        Closing+=(_,_)=>Finish("Conexión cerrada.");
        timer.Tick+=(_,_)=>Tick();
        timer.Start();
    }
    void QuickChanged(){
        if(ended || quick==null)return;
        if(quick.Closed){Finish("La llamada terminó antes de conectar.");return;}
        if(!initialized || submitted || quick.Take() is not {} code)return;
        submitted=true;
        try{
            if(host)Post(new{type="answer",code});
            else Begin(code);
        }catch(Exception){Finish("No se pudo intercambiar la invitación.");}
    }
    void RememberClick(object sender,RoutedEventArgs e){
        if(quick==null || !ready || Locked || history==null)return;
        try{
            DeviceStore.Change(history.Id,d=>d with{Favorite=true});
            history=history with{Favorite=true};
            if(screen!=null)screen.HistoryId=history.Id;
            Remember.Visibility=Visibility.Collapsed;
            Feedback.Text="Equipo guardado. Podrás volver a llamarlo desde Equipos.";
        }catch(Exception){Feedback.Text="No se pudo guardar. Revisa el límite de 30 equipos.";}
    }
    void RegisterDevice(){
        if(quick?.Temporary==true)return;
        try{
            history=DeviceStore.Add(host,quick);
            if(quick!=null && !history.Favorite)Remember.Visibility=Visibility.Visible;
        }catch(Exception){Feedback.Text="Sesión verificada. No se pudo guardar el historial local.";}
    }
    void RevokeTrust(object sender,RoutedEventArgs e){
        if(ended || quick?.PermissionId is not {} id)return;
        string result="Se retiró la confianza y se cerró la sesión.";
        try{DeviceStore.Change(id,d=>d with{Permission=null});}
        catch(Exception){result="Sesión terminada. No se pudo retirar la confianza. Desmárcala en Mis equipos antes de volver a activar el número.";}
        Finish(result);
    }
    void StopClick(object sender,RoutedEventArgs e)=>Close();
    void Finish(string result){
        if(ended)return;
        ended=true;ready=false;timer.Stop();lifetime.Cancel();files.Dispose();
        CloseFileNotice();
        if(quick!=null){quick.Changed-=QuickChanged;quick.Cancel();}
        var window=screen;screen=null;
        if(window?.IsVisible==true)window.Close();
        if(initialized)try{Post(new{type="end"});}catch(Exception){}
        Surface.Dispose();Surface.Visibility=Visibility.Collapsed;
        ResetCodes();Check.Text="";
        AutomaticBanner.Visibility=Actions.Visibility=Compare.Visibility=Visibility.Collapsed;
        Filename.Text=TimeLeft.Text=FileState.Text="";
        Stop.Content="Cerrar";Feedback.Text=result;Stop.Focus();
        lifetime.Dispose();
    }
    void Tick(){
        if(ended)return;
        if(ready && files.Stalled){
            try{files.Cancel("Transferencia detenida tras dos minutos sin avances.");RenderFile();}
            catch(Exception){Finish("La conexión se interrumpió.");}
        }
        if(expires==0)return;
        if(Expired){
            Finish("La invitación venció. Crea otra para volver a intentarlo.");
            return;
        }
        long left=Math.Min(expires-Now,(deadline-Environment.TickCount64+999)/1000);
        TimeLeft.Text=(ready?"Sesión":"Invitación")+$" · {left/60:00}:{left%60:00} restantes";
    }
    void SetExpiry(long timestamp,int limit){
        long left=timestamp-Now;
        if(left<=0 || left>limit)throw new InvalidDataException();
        expires=timestamp;deadline=Environment.TickCount64+left*1000;
        Tick();
    }
    void ResetCodes(){
        code=null;Code.Clear();Qr.Source=null;
        Output.Visibility=Entry.Visibility=Visibility.Collapsed;
        if(copied!=null){
            try{if(Clipboard.IsCurrent(copied))Clipboard.Clear();}catch(Exception){}
            copied=null;
        }
    }
    void PresentCode(string value){
        if(value.Length>24576 || !value.StartsWith(host?"K1O.":"K1A.",StringComparison.Ordinal))
            throw new InvalidDataException();
        code=value;
        try{
            using var qr=QRCodeGenerator.GenerateQrCode(value,QRCodeGenerator.ECCLevel.L);
            using var render=new PngByteQRCode(qr);
            using var png=new MemoryStream(render.GetGraphic(6));
            var image=new BitmapImage();image.BeginInit();image.CacheOption=BitmapCacheOption.OnLoad;
            image.StreamSource=png;image.EndInit();image.Freeze();
            Qr.Source=image;
        }catch(Exception){
            Qr.Visibility=CopyImage.Visibility=Visibility.Collapsed;
            QrHelp.Text="Esta invitación no cabe en un QR. Copia el código completo.";
            QrHelp.Visibility=Visibility.Visible;
        }
        Output.Visibility=Visibility.Visible;
        if(host)Entry.Visibility=Visibility.Visible;
        Feedback.Text=host?"Esperando la respuesta del otro equipo.":"Esperando que el primer equipo use tu respuesta.";
        Copy.Focus();
    }
    void CopyClick(object sender,RoutedEventArgs e){
        if(ended || code==null || Expired)return;
        try{
            var data=new DataObject();
            if(sender==CopyImage && Qr.Source is BitmapSource image)data.SetImage(image);
            else data.SetText(code);
            data.SetData("ExcludeClipboardContentFromMonitorProcessing",new MemoryStream([1,0,0,0]));
            Clipboard.SetDataObject(data,false);copied=data;
            Feedback.Text="Copiado. Pégalo en un canal privado antes de que venza.";
        }catch(Exception){Feedback.Text="Windows no pudo copiar. Vuelve a intentarlo.";}
    }
    void PasteClick(object sender,RoutedEventArgs e){
        if(ended || submitted || selecting)return;
        try{FillCode(Clipboard.GetText());}catch(Exception){Feedback.Text="No se pudo pegar. Usa Ctrl + V en el campo del código.";}
    }
    bool FillCode(string input){
        string value=input.Trim();
        if(value.Length>24576 || !value.StartsWith(host?"K1A.":"K1O.",StringComparison.Ordinal)){
            Feedback.Text=host?"Introduce la respuesta completa K1A del otro dispositivo.":"Usa una invitación completa de Directo que empiece con K1O.";
            return false;
        }
        Code.Password=value;
        Feedback.Text="Código listo. Comprueba con quién conectar antes de continuar.";
        Submit.Focus();return true;
    }
    static string DecodeImage(string path){
        using var input=File.OpenRead(path);
        if(input.Length is <=0 or >4194304)throw new InvalidDataException();
        Span<byte> signature=stackalloc byte[8];input.ReadExactly(signature);input.Position=0;
        const BitmapCreateOptions options=BitmapCreateOptions.IgnoreColorProfile;
        const BitmapCacheOption cache=BitmapCacheOption.None;
        BitmapDecoder decoder=signature switch{
            [137,80,78,71,13,10,26,10]=>new PngBitmapDecoder(input,options,cache),
            [255,216,255,..]=>new JpegBitmapDecoder(input,options,cache),
            _=>throw new InvalidDataException()
        };
        if(decoder.Frames.Count!=1)throw new InvalidDataException();
        var frame=decoder.Frames[0];
        int width=frame.PixelWidth,height=frame.PixelHeight;
        var pixels=new byte[DirectQr.BufferSize(width,height)];
        var bitmap=new FormatConvertedBitmap(frame,PixelFormats.Bgra32,null,0);
        bitmap.CopyPixels(pixels,width*4,0);
        return DirectQr.Decode(pixels,width,height);
    }
    async void ImageClick(object sender,RoutedEventArgs e){
        if(ended || submitted || selecting)return;
        selecting=true;
        try{
            var picker=new OpenFileDialog{Title="Elegir QR de Kiwy",Filter="Imagen PNG o JPEG|*.png;*.jpg;*.jpeg",CheckFileExists=true};
            if(picker.ShowDialog(this)!=true || ended || submitted)return;
            string path=picker.FileName;
            Code.IsEnabled=ReadImage.IsEnabled=Submit.IsEnabled=false;
            Feedback.Text="Leyendo el QR en esta PC…";
            string text=await Task.Run(()=>DecodeImage(path));
            if(!ended && !submitted)FillCode(text);
        }catch(Exception){
            if(!ended)Feedback.Text="Elige un PNG o JPEG con un solo QR de Directo. Máximo 4 MiB, 4096 píxeles por lado y 8 megapíxeles. También puedes pegar el código.";
        }finally{
            selecting=false;
            if(!ended){Code.IsEnabled=ReadImage.IsEnabled=Submit.IsEnabled=true;Submit.Focus();}
        }
    }
    void CodeKey(object sender,KeyEventArgs e){
        if(e.Key==Key.Enter){e.Handled=true;SubmitClick(sender,e);}
    }
    void SubmitClick(object sender,RoutedEventArgs e){
        if(ended || Expired || !initialized || submitted || selecting || !FillCode(Code.Password))return;
        submitted=true;
        string incoming=Code.Password;
        ResetCodes();
        Feedback.Text="Buscando una ruta directa entre los equipos…";
        try{
            if(host)Post(new{type="answer",code=incoming});
            else Begin(incoming);
        }
        catch(Exception){Finish("No fue posible abrir el enlace.");}
    }
    void Begin(string? invitation=null){
        if(localIPv4==null)Post(new{type="start",ice,code=invitation});
        else Post(new{type="start",ice,code=invitation,localIPv4});
    }
    void ConfirmClick(object sender,RoutedEventArgs e){
        if(!opened || approved || ended || Expired)return;
        approved=true;Confirm.IsEnabled=false;
        Feedback.Text="Esperando la confirmación de la otra persona.";
        try{Post(new{type="approve"});}catch(Exception){Finish("Se perdió el enlace al verificar.");}
    }
    void Post(object data)=>Surface.CoreWebView2.PostWebMessageAsJson(JsonSerializer.Serialize(data));
    void Send(object packet){
        if(!ready || ended || Expired)throw new OperationCanceledException();
        Post(new{type="send",packet});
    }
    async void Receive(string raw){
        if(ended)return;
        try{
            if(Expired){Tick();return;}
            using var document=JsonDocument.Parse(raw,new JsonDocumentOptions{MaxDepth=8});
            var msg=document.RootElement;
            switch(msg.GetProperty("type").GetString()){
                case "loaded" when !initialized:
                    initialized=true;
                    if(host)Begin();
                    else if(quick!=null)QuickChanged();
                    else{
                        Entry.Visibility=Visibility.Visible;Code.Focus();
                        Feedback.Text="Pega la invitación que recibiste por un canal privado.";
                    }
                    break;
                case "code" when initialized && expires==0:
                    SetExpiry(msg.GetProperty("expires").GetInt64(),360);
                    string localCode=msg.GetProperty("code").GetString()!;
                    if(quick!=null)await quick.Local(localCode);else PresentCode(localCode);
                    break;
                case "open" when submitted && !opened:
                    string value=msg.GetProperty("check").GetString()!;
                    if(value.Length!=20 || !value.All(char.IsAsciiHexDigitUpper))throw new InvalidDataException();
                    opened=true;ResetCodes();
                    if(quick!=null){
                        if(quick.PermissionId!=null && !quick.StillAuthorized(DeviceStore.Load())){
                            Finish("Se retiró la confianza antes de completar la llamada.");return;
                        }
                        quick.Established();approved=true;Post(new{type="approve"});
                        Feedback.Text="Esperando al equipo que aceptó la llamada.";
                        break;
                    }
                    Compare.Visibility=Visibility.Visible;
                    Check.Text=string.Join(" ",value.Chunk(4).Select(group=>new string(group)));
                    Feedback.Text="Aún no hay acceso. Comparen los códigos por otro medio.";
                    Stop.Focus();break;
                case "ready" when approved && !ready:
                    ready=true;expires=deadline=0;TimeLeft.Text="Sesión activa · Sin límite de tiempo";
                    files.Version2=msg.GetProperty("v").GetInt32()==2;
                    FileHelp.Text="Hasta "+FileLimit+" por archivo. La otra persona debe aceptar y elegir un destino.";
                    Compare.Visibility=Visibility.Collapsed;Actions.Visibility=Visibility.Visible;
                    Feedback.Text=quick?.PermissionId==null?"Ambos confirmaron. La pantalla sigue privada.":
                        "Conexión automática activa. La pantalla sigue privada.";
                    RegisterDevice();
                    RenderFile();SendFile.Focus();break;
                case "packet" when ready:
                    var packet=msg.GetProperty("packet");
                    if(packet.GetProperty("t").GetString() is "offer" or "answer")MediaPacket(packet);
                    else{await files.ReceiveAsync(packet,Locked || screen!=null);RenderFile();}
                    break;
                case "end":
                    Finish(msg.TryGetProperty("reason",out var reason)?reason.GetString() switch{
                        "expired"=>"El tiempo de conexión terminó. Crea otra invitación.",
                        "invalid"=>"Código o conexión inválidos. Revisa el código, la hora y la red. Vuelve a empezar.",
                        _=>"El otro equipo salió o se perdió el enlace directo."
                    }:"Sesión terminada.");
                    break;
                default:throw new InvalidDataException();
            }
        }catch(Exception){Finish("No fue posible validar la conexión. Cierra esta sesión y vuelve a intentarlo.");}
    }

    void CloseFileNotice(){
        if(fileNotice?.IsVisible==true)fileNotice.Close();
        fileNotice=null;
    }
    void UpdateFileNotice(){
        var offer=files.Pending?files.Current:null;
        // An expired or dismissed notice must not return on the next UI refresh.
        if(ReferenceEquals(announced,offer))return;
        CloseFileNotice();
        announced=offer;
        if(offer==null || Locked || screen!=null || Expired)return;
        bool StillPending()=>!Locked && screen==null && !Expired && files.IsPending(offer);
        void Review(){
            if(!StillPending())return;
            if(WindowState==WindowState.Minimized)WindowState=WindowState.Normal;
            Activate();
            Transfer.Focus();
            Transfer.BringIntoView();
        }
        void RejectOffer(){
            if(StillPending())CancelTransfer();
        }
        try{
            fileNotice=new FileOfferNotice(offer.Size,Review,RejectOffer);
            fileNotice.Show();
        }catch(Exception){
            // An unavailable notice must not interrupt consent in the session.
            CloseFileNotice();
        }
    }
    void RenderFile(){
        if(ended)return;
        UpdateFileNotice();
        if(files.ActiveId!=null && files.Progress<100 && lastNotice==files.Notice && Environment.TickCount64-lastRender<125)return;
        lastNotice=files.Notice;lastRender=Environment.TickCount64;
        Remember.IsEnabled=!Locked;
        SendFile.IsEnabled=!Locked && !files.Busy && screen==null;
        View.IsEnabled=!Locked && !files.Busy;
        Share.IsEnabled=!Locked && !files.Busy;
        Save.Visibility=files.Pending?Visibility.Visible:Visibility.Collapsed;
        Save.IsEnabled=!Locked;
        Reject.Content=files.Pending?"Rechazar":"Cancelar envío o recepción";
        Transfer.Visibility=files.Busy?Visibility.Visible:Visibility.Collapsed;
        Filename.Text=files.Current is not {} f?"Preparando…":files.Pending?$"{f.Name} · {f.Size:N0} bytes":
            $"{f.Name} · {files.Completed:N0} de {f.Size:N0} bytes · {files.Progress}%";
        Progress.Visibility=files.Pending?Visibility.Collapsed:Visibility.Visible;
        Progress.Value=files.Progress;
        FileState.Text=screen!=null?"Para proteger tus archivos, el envío y la recepción están bloqueados durante la asistencia de pantalla.":files.Notice;
    }
    async void SendClick(object sender,RoutedEventArgs e){
        if(Locked || files.Busy || screen!=null || Expired)return;
        selecting=true;
        try{
            var picker=new OpenFileDialog{Title="Enviar un archivo de hasta "+FileLimit,Multiselect=false,CheckFileExists=true,DereferenceLinks=false};
            if(picker.ShowDialog(this)!=true || ended || Expired)return;
            selecting=false;
            var operation=files.SendAsync(picker.FileName);
            RenderFile();await operation;
        }catch(OperationCanceledException){}
        catch(Exception){if(!ended)files.Cancel("Elige un archivo local de 1 byte a "+FileLimit+" con nombre válido.");}
        finally{selecting=false;RenderFile();}
    }
    void AcceptClick(object sender,RoutedEventArgs e){
        if(Locked || !files.Pending || files.Current is not {} offer || Expired)return;
        selecting=true;
        CloseFileNotice();
        try{
            var picker=new SaveFileDialog{Title="Guardar como archivo nuevo",FileName=offer.Name,OverwritePrompt=false,
                AddExtension=false,CheckPathExists=true,ValidateNames=true,DereferenceLinks=false};
            picker.FileOk+=(_,args)=>{
                if(File.Exists(picker.FileName) || Directory.Exists(picker.FileName)){
                    args.Cancel=true;
                    MessageBox.Show(this,"Elige un nombre nuevo. Kiwy conserva los archivos que ya existen.",
                        "Ya existe un archivo",MessageBoxButton.OK,MessageBoxImage.Information);
                }
            };
            bool chosen=picker.ShowDialog(this)==true;
            if(ended || Expired || !ReferenceEquals(files.Current,offer))return;
            if(chosen)files.Accept(offer,picker.FileName);else files.Cancel("Se rechazó el archivo.");
        }catch(Exception){
            if(!ended && ReferenceEquals(files.Current,offer))CancelTransfer();
            if(!ended)Feedback.Text="Comprueba el espacio disponible y elige un nombre nuevo en una unidad local.";
        }finally{selecting=false;RenderFile();}
    }
    void CancelFile(object sender,RoutedEventArgs e)=>CancelTransfer();
    void CancelTransfer(){
        try{files.Cancel();RenderFile();}catch(Exception){Finish("Enlace interrumpido durante la transferencia.");}
    }
    static bool ValidMedia(string sdp)=>PairingClient.ValidVideo(sdp) &&
        sdp.Contains("a=candidate:",StringComparison.Ordinal) &&
        !sdp.Contains(" typ relay",StringComparison.OrdinalIgnoreCase);
    void ShareClick(object sender,RoutedEventArgs e){
        if(!host || Locked || files.Busy || Expired)return;
        room=new("ready",quick?.Peer.Description??"el equipo verificado","",expires,"",true,"",ice);
        OpenScreen();
    }
    void ViewClick(object sender,RoutedEventArgs e){
        if(host || Locked || files.Busy || Expired || screen!=null || room==null)return;
        OpenScreen();
    }
    void OpenScreen(){
        try{
            var window=screen=new AssistanceWindow(host,room!,Signal,lifetime.Token,localIPv4,direct:true){Owner=this,HistoryId=history?.Favorite==true?history.Id:null};
            window.Closed+=(_,_)=>{if(!ended)Finish(window.Result+" Se cerró el enlace directo.");};
            View.Visibility=Decline.Visibility=Share.Visibility=Visibility.Collapsed;
            ScreenHelp.Text="Al terminar la asistencia se cierra el enlace directo y cualquier transferencia en curso.";
            Feedback.Text="Asistencia abierta. Puedes terminar la sesión en cualquier momento.";
            RenderFile();
            window.Show();
            if(!host)window.UpdateRoom(room!);
        }catch(Exception){Finish("No se pudo iniciar la asistencia.");}
    }
    Task Signal(bool source,string sdp,CancellationToken ct){
        ct.ThrowIfCancellationRequested();
        if(source!=host || screen==null || !ValidMedia(sdp))throw new InvalidDataException();
        if(host)Send(new{t="offer",sdp,control=sdp.Contains("m=application ",StringComparison.Ordinal),platform="windows"});
        else Send(new{t="answer",sdp});
        return Task.CompletedTask;
    }
    void MediaPacket(JsonElement packet){
        string sdp=packet.GetProperty("sdp").GetString()!;
        if(!ValidMedia(sdp))throw new InvalidDataException();
        if(host){
            if(screen==null || room==null || room.Sdp!="" || packet.GetProperty("t").GetString()!="answer")
                throw new InvalidDataException();
            room=room with{Sdp=sdp};screen.UpdateRoom(room);
        }else{
            if(room!=null || packet.GetProperty("t").GetString()!="offer")throw new InvalidDataException();
            bool control=packet.GetProperty("control").GetBoolean();
            string platform=packet.TryGetProperty("platform",out var os)?os.GetString()??"":"";
            room=new("ready",quick?.Peer.Description??"el equipo verificado","",expires,platform,control,sdp,ice);
            ScreenHelp.Text=control?"Te ofrecen una pantalla con control temporal. Pulsa F8 para salir del visor.":
                "Te ofrecen una pantalla en solo vista.";
            Feedback.Text="El equipo verificado quiere compartir su pantalla. Tú decides si abrir el visor.";
            View.Visibility=Decline.Visibility=Visibility.Visible;RenderFile();
        }
    }
}
