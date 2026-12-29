using System.Threading;
using Microsoft.Win32;
using System.Windows.Media;
using System.Windows;

namespace KiwyRemote;

public partial class App : Application
{
    readonly Mutex instance=new(false,@"Local\KiwyRemote.Desktop.043");
    readonly Dictionary<string,object> defaults=new();
    void UpdateContrast(){
        void Set(string key,object brush){
            defaults.TryAdd(key,Resources[key]);
            Resources[key]=brush;
        }
        foreach(var (key,brush) in defaults)Resources[key]=brush;
        if(SystemParameters.HighContrast){
            foreach(var key in new[]{"Page","Light","Panel","Danger","Footer","ButtonFill","Primary","Accent"})
                Set(key,SystemColors.WindowBrush);
            foreach(var key in new[]{"Ink","StatusInk","DangerInk","OnPrimary","PrimaryInk","PanelInk","Hint","Line","ButtonText","Brand","HeroInk","AccentInk"})
                Set(key,SystemColors.WindowTextBrush);
            return;
        }
        bool dark;
        try{dark=Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize","AppsUseLightTheme",1) is 0;}
        catch(Exception){return;}
        if(!dark)return;
        void Colorize(byte r,byte g,byte b,params string[] names){
            var brush=new SolidColorBrush(Color.FromRgb(r,g,b));brush.Freeze();
            foreach(string name in names)Set(name,brush);
        }
        Colorize(16,17,20,"Page","ButtonText","OnPrimary","AccentInk");
        Colorize(28,29,33,"Light","Panel","Footer","Danger");
        Colorize(102,255,0,"Primary","Accent","PrimaryInk","ButtonFill","Brand","StatusInk");
        Colorize(255,255,255,"Ink","HeroInk","DangerInk");
        Colorize(212,213,216,"Hint","PanelInk");
        Colorize(93,95,102,"Line");
    }
    protected override void OnStartup(StartupEventArgs e){
        bool acquired;
        try{acquired=instance.WaitOne(0);}
        catch(AbandonedMutexException){acquired=true;}
        if(!acquired){
            if(!e.Args.Contains("--startup"))MessageBox.Show("Kiwy Remote ya está abierto. Busca su ventana en la barra de tareas.","Kiwy Remote");
            Shutdown();return;
        }
        UpdateContrast();
        SystemEvents.UserPreferenceChanged+=(_,_)=>Dispatcher.InvokeAsync(UpdateContrast);
        SystemParameters.StaticPropertyChanged+=(_,change)=>{
            if(change.PropertyName==nameof(SystemParameters.HighContrast))UpdateContrast();
        };
        base.OnStartup(e);
    }
}
