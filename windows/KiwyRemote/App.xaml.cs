using System.Threading;
using System.Windows;

namespace KiwyRemote;

public partial class App : Application
{
    readonly Mutex instance=new(false,@"Local\KiwyRemote.Desktop.043");
    protected override void OnStartup(StartupEventArgs e){
        bool acquired;
        try{acquired=instance.WaitOne(0);}
        catch(AbandonedMutexException){acquired=true;}
        if(!acquired){
            if(!e.Args.Contains("--startup"))MessageBox.Show("Kiwy Remote ya está abierto. Busca su ventana en la barra de tareas.","Kiwy Remote");
            Shutdown();return;
        }
        base.OnStartup(e);
    }
}
