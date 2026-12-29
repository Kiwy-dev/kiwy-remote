using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text.Json;
using System.Windows;

namespace KiwyRemote;
public partial class MainWindow {
    bool updating;
    readonly System.Windows.Threading.DispatcherTimer updateTimer=new(){Interval=TimeSpan.FromHours(6)};
    readonly CancellationTokenSource updateStop=new();
    string? pendingFile,pendingHash;
    void StartUpdates(){
        updateTimer.Tick+=(_,_)=>CheckUpdate(null,new RoutedEventArgs());
        updateTimer.Start();CheckUpdate(null,new RoutedEventArgs());
    }
    void StopUpdates(){updateTimer.Stop();updateStop.Cancel();}
    bool UpdateBlocked(){
        if(!closing && engine==null && OwnedWindows.Count==0 && !Pending && !Pairing.InUse && !Quick.InUse)return false;
        if(!closing)MessageBox.Show(this,"Termina la asistencia y las llamadas, desconecta tu número y cierra los visores antes de instalar.",
            "Hay una conexión en curso",MessageBoxButton.OK,MessageBoxImage.Information);
        return true;
    }
    async void ApplyUpdate(object sender,RoutedEventArgs e){
        if(updating || pendingFile is not string file || pendingHash is not string digest)return;
        if(UpdateBlocked())return;
        if(!Confirm("¿Cerrar Kiwy y abrir el instalador verificado?"))return;
        updating=true;
        try{
            if(!await WindowsUpdate.Verified(file,digest,updateStop.Token))throw new InvalidDataException();
            if(UpdateBlocked())return;
            Process.Start(new ProcessStartInfo(file){UseShellExecute=true});
            Close();
        }catch(Exception){if(!closing)MessageBox.Show(this,"Vuelve a buscar la actualización en Ajustes.",
            "No se pudo abrir el instalador",MessageBoxButton.OK,MessageBoxImage.Warning);}
        finally{updating=false;}
    }
    async void CheckUpdate(object? sender,RoutedEventArgs e){
        if(updating || closing)return;
        updating=true;
        var token=updateStop.Token;
        UpdateStatus.Text="Consultando versiones de Windows…";
        try{
            using var http=new HttpClient{Timeout=TimeSpan.FromMinutes(4),MaxResponseContentBufferSize=180*1024*1024};
            http.DefaultRequestHeaders.UserAgent.ParseAdd("KiwyRemote/Windows");
            using var releases=JsonDocument.Parse(await http.GetStringAsync("https://api.github.com/repos/Kiwy-dev/kiwy-remote/releases?per_page=100",token));
            if(WindowsUpdate.Latest(releases.RootElement,typeof(MainWindow).Assembly.GetName().Version!) is {} update){
                if(closing)return;
                var (v,url,digest)=update;
                var folder=Directory.CreateDirectory(Path.Combine(Folder,"Updates")).FullName;
                var file=Path.Combine(folder,digest[7..]+".exe");
                if(!await WindowsUpdate.Verified(file,digest,token)){
                    UpdateStatus.Text=$"Descargando Windows {v}…";
                    var data=await http.GetByteArrayAsync(url,token);
                    if(!string.Equals("sha256:"+Convert.ToHexString(SHA256.HashData(data)),digest,StringComparison.OrdinalIgnoreCase))throw new InvalidDataException();
                    var tmp=file+"."+Guid.NewGuid().ToString("N")+".tmp";
                    try{
                        await File.WriteAllBytesAsync(tmp,data,token);
                        File.Move(tmp,file,true);
                    }finally{File.Delete(tmp);}
                }
                if(closing)return;
                pendingFile=file;pendingHash=digest;
                InstallUpdate.Visibility=Visibility.Visible;InstallUpdate.Content="Instalar "+v;
                UpdateStatus.Text="Descarga verificada. Instálala cuando termines de compartir.";
                return;
            }
            pendingFile=null;pendingHash=null;InstallUpdate.Visibility=Visibility.Collapsed;
            UpdateStatus.Text=$"Estás al día. Última revisión a las {DateTime.Now:HH:mm}.";
        }catch(Exception){if(!closing)UpdateStatus.Text="No se pudo verificar la actualización. Reintentaremos automáticamente.";}
        finally{updating=false;}
    }
}
