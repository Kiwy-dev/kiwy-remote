using System.ComponentModel;
using System.IO;
using System.Net.Http;
using System.Windows;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Media.Imaging;
using QRCoder;

namespace KiwyRemote;

public partial class PairingPanel : UserControl
{
    PairingClient? client;
    CancellationTokenSource? lifetime;
    Task closing=Task.CompletedTask;
    bool approved,host;
    AssistanceWindow? session;
    string? verifiedPeer,verifiedPlatform;
    bool verifiedControl;
    bool polling,approving;
    string? comparison;
    readonly System.Windows.Threading.DispatcherTimer timer=new(){Interval=TimeSpan.FromSeconds(2)};

    internal event Action<bool>? RoomVisibilityChanged;
    internal bool InUse=>client!=null || !closing.IsCompleted;
    public PairingPanel(){
        InitializeComponent();
        timer.Tick+=async (_,_)=>await RefreshRoom();
        DependencyPropertyDescriptor.FromProperty(TextBlock.TextProperty,typeof(TextBlock))
            .AddValueChanged(Feedback,(_,_)=>{
                if(Feedback.IsLoaded && AutomationPeer.ListenerExists(AutomationEvents.LiveRegionChanged))
                    UIElementAutomationPeer.CreatePeerForElement(Feedback)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
            });
    }

    async void CreateRoom(object sender,RoutedEventArgs e)=>await Start(null);
    async void JoinRoom(object sender,RoutedEventArgs e)=>await Start(Invitation.Password);
    async Task Start(string? code){
        if(client!=null || !closing.IsCompleted)return;
        PairingClient? active=null;
        try{
            var origin=PairingClient.ParseOrigin(Server.Text);
            if(code!=null)code=PairingClient.ParseCode(origin,code);
            if(MessageBox.Show(Window.GetWindow(this),$"¿Usar {origin.Authority} como servidor de vinculación? Verifica el dominio con la otra persona antes de continuar.",
                "Confirmar servidor",MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No)!=MessageBoxResult.Yes)return;
            host=code==null;
            active=client=new PairingClient(origin.AbsoluteUri);
            lifetime=new CancellationTokenSource();
            Entry.Visibility=Visibility.Collapsed;
            InRoom.Visibility=Visibility.Visible;
            RoomVisibilityChanged?.Invoke(true);
            Cancel.IsEnabled=true;Cancel.Focus();
            Invitation.Clear();Feedback.Text="Contactando al servidor…";
            var invite=await active.Begin(Alias.Text,code,lifetime.Token);
            if(active!=client)return;
            if(invite!=null){
                using var data=QRCodeGenerator.GenerateQrCode(invite.Link,QRCodeGenerator.ECCLevel.M);
                using var render=new PngByteQRCode(data);
                using var bytes=new MemoryStream(render.GetGraphic(8));
                var image=new BitmapImage();image.BeginInit();image.CacheOption=BitmapCacheOption.OnLoad;
                image.StreamSource=bytes;image.EndInit();
                Qr.Source=image;Code.Text=invite.Code;PresentCode.Visibility=Visibility.Visible;
            }
            timer.Start();
            await RefreshRoom();
        }catch(FormatException ex){if(active==client)await Fail(ex.Message);}
        catch(Exception ex){if(active==client)await Fail(Message(ex));}
    }
    static string Message(Exception ex)=>ex switch{
        HttpRequestException {StatusCode:not null} h=>h.Message,
        OperationCanceledException=>"El servidor tardó demasiado. Vuelve a intentarlo.",
        HttpRequestException=>"No se pudo contactar al servidor por HTTPS.",
        _=>"La vinculación venció o la respuesta no es compatible."
    };
    async Task RefreshRoom(){
        if(client is not {} active || polling || lifetime==null)return;
        polling=true;
        try{
            var room=await active.State(lifetime.Token,session?.Received==true);
            if(client!=active)return;
            string platform=room.Platform switch{"android"=>"Android","macos"=>"macOS","windows"=>"Windows",_=>"Otro equipo"};
            string peer=string.IsNullOrEmpty(room.Peer)?"":$"{room.Peer} ({platform}) · ";
            Details.Text=room.Status=="ready"?$"{peer}{active.Origin.Authority} · Sesión activa":$"{peer}{active.Origin.Authority} · Vence {DateTimeOffset.FromUnixTimeSeconds(room.Expires).ToLocalTime():g}";
            if(comparison!=null && (room.Check!=comparison || room.Peer!=verifiedPeer ||
                room.Platform!=verifiedPlatform || verifiedControl!=room.Control))throw new InvalidOperationException();
            if(room.Status!="waiting"){
                PresentCode.Visibility=Visibility.Collapsed;Code.Clear();Qr.Source=null;
            }
            if(room.Status=="waiting"){
                if(comparison!=null)throw new InvalidOperationException();
                Feedback.Text="Esperando al otro equipo…";
            }else if(room.Status=="verify"){
                if(comparison!=null && comparison!=room.Check)throw new InvalidOperationException();
                comparison=room.Check;
                verifiedPeer=room.Peer;verifiedPlatform=room.Platform;verifiedControl=room.Control;
                Check.Text=string.Join(" ",room.Check.ToCharArray());
                Compare.Visibility=Visibility.Visible;
                Approve.IsEnabled=!approved && !approving;
                Feedback.Text=approved?"Esperando confirmación del otro equipo.":"Compara el código antes de confirmar.";
            }else{
                if(!approved)throw new InvalidOperationException();
                Compare.Visibility=Visibility.Collapsed;
                if(session==null){
                    if(!IsVisible || Window.GetWindow(this) is not {IsActive:true} owner){
                        Feedback.Text="Confirmación completa. Vuelve a esta pestaña para abrir la asistencia.";
                        return;
                    }
                    var window=new AssistanceWindow(host,room,active,lifetime.Token){Owner=owner};
                    session=window;
                    window.Closed+=async (_,_)=>{
                        if(session==window)await Fail(window.Result);
                    };
                    window.Show();
                    Feedback.Text=host?"Selecciona qué compartir en la ventana de asistencia.":"El visor se abrió en otra ventana.";
                }
                session?.UpdateRoom(room);
            }
        }catch(Exception ex){if(client==active)await Fail(Message(ex));}
        finally{polling=false;}
    }
    async void ApproveRoom(object sender,RoutedEventArgs e){
        if(client is not {} active || approved || approving || comparison==null || lifetime==null)return;
        approving=true;
        timer.Stop();Approve.IsEnabled=false;
        try{
            // Confirm the still-current challenge before sending approval.
            var latest=await active.State(lifetime.Token);
            if(active!=client)return;
            if(latest.Status!="verify" || latest.Check!=comparison || latest.Peer!=verifiedPeer ||
                latest.Platform!=verifiedPlatform || latest.Control!=verifiedControl)throw new InvalidOperationException();
            await active.Approve(lifetime.Token);
            if(active!=client)return;
            approved=true;
            Feedback.Text="Confirmación enviada.";
            timer.Start();
            await RefreshRoom();
        }catch(Exception ex){if(client==active)await Fail(Message(ex));}
        finally{if(client==active)approving=false;}
    }
    async void CancelRoom(object sender,RoutedEventArgs e)=>await Fail("Vinculación cerrada.");
    async Task Fail(string message){
        Feedback.Text=message;
        await CloseRoomAsync();
        if(IsVisible)Server.Focus();
    }
    public Task CloseRoomAsync(){
        if(client is not {} active)return closing;
        client=null;timer.Stop();
        var window=session;session=null;window?.Close();
        verifiedPeer=verifiedPlatform=null;verifiedControl=false;
        lifetime?.Cancel();lifetime?.Dispose();lifetime=null;
        comparison=null;approved=approving=false;
        Check.Text="";Code.Clear();Qr.Source=null;Details.Text="";
        Compare.Visibility=PresentCode.Visibility=Visibility.Collapsed;
        Cancel.IsEnabled=false;
        return closing=Release(active);
    }
    async Task Release(PairingClient active){
        try{await active.Close();}
        catch(Exception){Feedback.Text="Cierre local completado. No se confirmó el cierre en el servidor.";}
        finally{
            active.Dispose();
            Entry.Visibility=Visibility.Visible;
            InRoom.Visibility=Visibility.Collapsed;
            RoomVisibilityChanged?.Invoke(false);
        }
    }
}
