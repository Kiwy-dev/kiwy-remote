using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text.Json;
using System.Windows;
using System.Text.RegularExpressions;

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
    static async Task<bool> Verified(string file,string digest,CancellationToken token){
        if(!File.Exists(file))return false;
        await using var stream=File.OpenRead(file);
        var hash=await SHA256.HashDataAsync(stream,token);
        return string.Equals("sha256:"+Convert.ToHexString(hash),digest,StringComparison.OrdinalIgnoreCase);
    }
    async void ApplyUpdate(object sender,RoutedEventArgs e){
        if(updating || pendingFile is not string file || pendingHash is not string digest)return;
        if(engine!=null || OwnedWindows.Count>0 || resumePending){
            Status.Text="Deja de compartir y cierra los visores antes de instalar.";return;
        }
        if(!Confirm("¿Cerrar Kiwy y abrir el instalador verificado?"))return;
        updating=true;
        try{
            if(!await Verified(file,digest,updateStop.Token))throw new InvalidDataException();
            if(closing || engine!=null || OwnedWindows.Count>0 || resumePending)return;
            Process.Start(new ProcessStartInfo(file){UseShellExecute=true});
            Close();
        }catch(Exception){Status.Text="No se pudo abrir la actualización. Vuelve a buscarla en Ajustes.";}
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
            foreach(var r in releases.RootElement.EnumerateArray()){
                var tag=Field(r,"tag_name");
                var match=Regex.Match(tag,@"\A(?:windows-)?v(\d+\.\d+\.\d+)(?:-preview\.\d+)?\z");
                if(!match.Success || !Version.TryParse(match.Groups[1].Value,out var v) || v<=typeof(MainWindow).Assembly.GetName().Version)continue;
                foreach(var a in r.GetProperty("assets").EnumerateArray()){
                    const string name="KiwyRemote-Setup-x64.exe";
                    if(Field(a,"name")!=name)continue;
                    var url="https://github.com/Kiwy-dev/kiwy-remote/releases/download/"+Uri.EscapeDataString(tag)+"/"+name;
                    if(Field(a,"browser_download_url")!=url || closing)continue;
                    var digest=Field(a,"digest");
                    if(!Regex.IsMatch(digest,@"\Asha256:[0-9a-fA-F]{64}\z"))continue;
                    var folder=Directory.CreateDirectory(Path.Combine(Folder,"Updates")).FullName;
                    var file=Path.Combine(folder,digest[7..]+".exe");
                    if(!await Verified(file,digest,token)){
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
            }
            pendingFile=null;pendingHash=null;InstallUpdate.Visibility=Visibility.Collapsed;
            UpdateStatus.Text=$"Estás al día. Última revisión a las {DateTime.Now:HH:mm}.";
        }catch(Exception){if(!closing)UpdateStatus.Text="No se pudo verificar la actualización. Reintentaremos automáticamente.";}
        finally{updating=false;}
    }
}
