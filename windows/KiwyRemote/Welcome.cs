using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;

namespace KiwyRemote;

public partial class MainWindow {
    Process? watch;
    static string Config=>Path.Combine(Folder,"exchange.txt");
    void SetupExchange(){
        try{
            Directory.CreateDirectory(Folder);
            var path=File.Exists(Config)?File.ReadAllText(Config):Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),"Kiwy Remote");
            if(!File.Exists(Config))Directory.CreateDirectory(path);
            ExchangePath.Text=path;
        }catch(Exception){Status.Text="Elige una carpeta en Ajustes.";}
    }
    void OpenExchange(object sender,RoutedEventArgs e){
        if(Directory.Exists(ExchangePath.Text))Process.Start(new ProcessStartInfo(ExchangePath.Text){UseShellExecute=true});
    }
    void ChooseExchange(object sender,RoutedEventArgs e){
        if(engine!=null || grants.Any(g=>g.FilesOnly)){Status.Text="Primero deja de compartir para cambiar la carpeta.";return;}
        var picker=new OpenFolderDialog{Title="Elige una carpeta dedicada al intercambio"};
        if(picker.ShowDialog(this)!=true)return;
        try{
            var path=picker.FolderName;
            if(path.StartsWith(@"\\") || Directory.GetParent(path)==null ||
               new DriveInfo(path).DriveType!=DriveType.Fixed || File.GetAttributes(path).HasFlag(FileAttributes.ReparsePoint))
                throw new IOException();
            if(!Confirm($"Los equipos con permiso de carpeta podrán leer y agregar archivos en {path}. ¿Usar esta carpeta?"))return;
            File.WriteAllText(Config,path);ExchangePath.Text=path;
        }catch(Exception){Status.Text="Elige una carpeta local sin enlaces.";}
    }
    void Guide(object sender,RoutedEventArgs e){
        var body=new StackPanel{Margin=new Thickness(26)};
        var dialog=new Window{Owner=this,Title="Primeros pasos",Content=body,Width=510,SizeToContent=SizeToContent.Height,
            WindowStartupLocation=WindowStartupLocation.CenterOwner,ResizeMode=ResizeMode.NoResize,Background=Background};
        void Text(string text,int size)=>body.Children.Add(new TextBlock{Text=text,FontSize=size,
            TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,6,0,6),Foreground=Foreground});
        Text("Conecta tus dos equipos",25);
        Text("1   Abre Tailscale en ambos",18);
        Text("Conéctalos a la misma red privada. Pueden estar en casas distintas. Abre Kiwy Remote en los dos.",15);
        Text("2   Elige qué compartir",18);
        Text("En la computadora que tiene tus archivos, abre Compartir, elige el otro dispositivo y pulsa Solo carpeta o comparte el escritorio completo.",15);
        Text("3   Entra desde el otro equipo",18);
        Text("En Mis equipos aparecerán automáticamente las computadoras de Tailscale. Elige la computadora o pega su enlace y pulsa Conectar. En el teléfono escanea el QR.",15);
        var actions=new WrapPanel();body.Children.Add(actions);
        foreach(var (label,index) in new[]{("Conectarme",0),("Compartir esta PC",1),("Elegir carpeta",2)}){
            var b=new Button{Content=label,Margin=new Thickness(2,14,2,0)};
            b.Click+=(_,_)=>{Sections.SelectedIndex=index;dialog.DialogResult=true;};actions.Children.Add(b);
        }
        if(dialog.ShowDialog()==true)try{File.WriteAllText(Path.Combine(Folder,"welcome-v1"),"1");}catch(IOException){}
    }
    void BindPeers(ComboBox box,IEnumerable<Peer> rows){
        var values=rows.ToArray();
        if(box.Items.Cast<Peer>().SequenceEqual(values))return;
        var old=box.SelectedItem as Peer;
        box.ItemsSource=values;
        box.SelectedItem=values.FirstOrDefault(p=>p.Id==old?.Id);
    }
    async void WatchNetwork(){
        timer.Tick+=(_,_)=>Refresh(timer,new RoutedEventArgs());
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
            Top=SystemParameters.WorkArea.Bottom-80,Background=Background,
            Content=new TextBlock{Text="Kiwy Remote · "+text,Margin=new Thickness(14,18,0,0)}};
        toast.Show();
        var hide=new System.Windows.Threading.DispatcherTimer{Interval=TimeSpan.FromSeconds(4)};
        hide.Tick+=(_,_)=>{hide.Stop();toast.Close();if(Status.Text==text)Status.Text="Tailscale conectado";};hide.Start();
    }
}
