using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;

namespace KiwyRemote;

public partial class MainWindow {
    Process? watch;
    long nextScan;
    static string Config=>Path.Combine(Folder,"exchange.txt");
    void SetupExchange(){
        try{
            Directory.CreateDirectory(Folder);
            var path=File.Exists(Config)?File.ReadAllText(Config):Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),"Kiwy Remote");
            if(!File.Exists(Config))Directory.CreateDirectory(path);
            ExchangePath.Text=path;
        }catch(Exception){ExchangeNotice.Text="Elige una carpeta en Ajustes.";}
    }
    void OpenExchange(object sender,RoutedEventArgs e){
        if(Directory.Exists(ExchangePath.Text))Process.Start(new ProcessStartInfo(ExchangePath.Text){UseShellExecute=true});
    }
    void ChooseExchange(object sender,RoutedEventArgs e){
        if(engine!=null || grants.Any(g=>g.FilesOnly)){ExchangeNotice.Text="Primero deja de compartir para cambiar la carpeta.";return;}
        var picker=new OpenFolderDialog{Title="Elige una carpeta dedicada al intercambio"};
        if(picker.ShowDialog(this)!=true)return;
        try{
            var path=picker.FolderName;
            if(path.StartsWith(@"\\") || Directory.GetParent(path)==null ||
               new DriveInfo(path).DriveType!=DriveType.Fixed || File.GetAttributes(path).HasFlag(FileAttributes.ReparsePoint))
                throw new IOException();
            if(!Confirm($"Los equipos con permiso de carpeta podrán leer y agregar archivos en {path}. ¿Usar esta carpeta?"))return;
            File.WriteAllText(Config,path);ExchangePath.Text=path;ExchangeNotice.Text="Carpeta actualizada.";
        }catch(Exception){ExchangeNotice.Text="Elige una carpeta local sin enlaces.";}
    }
    void BindPeers(ComboBox box,IEnumerable<Peer> rows){
        var values=rows.ToArray();
        if(box.Items.Cast<Peer>().SequenceEqual(values))return;
        var old=box.SelectedItem as Peer;
        box.ItemsSource=values;
        box.SelectedItem=values.FirstOrDefault(p=>p.Id==old?.Id);
    }
    async void WatchNetwork(){
        nextScan=Environment.TickCount64+15000;
        timer.Tick+=(_,_)=>{
            if(Environment.TickCount64<nextScan)return;
            nextScan=Environment.TickCount64+15000;
            Refresh(timer,new RoutedEventArgs());
        };
        try{
            using var proc=Process.Start(new ProcessStartInfo(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),"Tailscale","tailscale.exe"),"debug watch-ipn"){
                UseShellExecute=false,RedirectStandardOutput=true,CreateNoWindow=true
            })!;
            watch=proc;
            long next=0;
            while(!closing && await proc.StandardOutput.ReadLineAsync() is string line){
                if(line.Length==0 || Environment.TickCount64<next)continue;
                next=Environment.TickCount64+1000;
                Refresh(timer,new RoutedEventArgs());
            }
        }catch(Exception){}finally{watch=null;}
    }
    void TransferNotice(bool sending){
        var text=sending?"Enviando archivo…":"Recibiendo archivo…";
        Status.Text=text;
        var toast=new Window{ShowActivated=false,ShowInTaskbar=false,Topmost=true,WindowStyle=WindowStyle.None,
            ResizeMode=ResizeMode.NoResize,Width=250,Height=60,Left=SystemParameters.WorkArea.Right-270,
            Top=SystemParameters.WorkArea.Bottom-80,Background=Background,Foreground=Foreground,
            Content=new TextBlock{Text="Kiwy Remote · "+text,Margin=new Thickness(14,18,0,0)}};
        toast.Show();
        var hide=new System.Windows.Threading.DispatcherTimer{Interval=TimeSpan.FromSeconds(4)};
        hide.Tick+=(_,_)=>{hide.Stop();toast.Close();if(Status.Text==text)Status.Text="Tailscale conectado";};hide.Start();
    }
}
