using System.Diagnostics;
using System.IO;
using System.Windows;
using Microsoft.Win32;

namespace KiwyRemote;

public partial class MainWindow
{
    bool Confirm(string message)=>MessageBox.Show(this,message,"Kiwy Remote",MessageBoxButton.YesNo,
        MessageBoxImage.Question,MessageBoxResult.No)==MessageBoxResult.Yes;

    void ReadSettings(){
        try{
            Startup.IsEnabled=Profile.Installed;
            Startup.IsChecked=Profile.Startup;
            if(!Profile.Installed)StartupHint.Text="Instala la aplicación para activar el inicio automático.";
            const string path=@"HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Terminal Server";
            bool enabled=Registry.GetValue(path,"fDenyTSConnections",null) is 0;
            bool nla=Registry.GetValue(path+@"\WinStations\RDP-Tcp","UserAuthentication",null) is 1;
            RdpStatus.Text=!enabled?"Escritorio remoto desactivado":!nla?"Revisa la autenticación de nivel de red":
                "Escritorio remoto habilitado con autenticación de nivel de red";
        }catch(Exception){RdpStatus.Text="Comprueba la configuración en Windows.";}
    }
    void ChangeStartup(object sender,RoutedEventArgs e){
        try{
            bool requested=Startup.IsChecked==true;
            if(requested && !grants.Any(g=>g.Remember)){
                Status.Text="Primero autoriza un equipo durante 30 días.";return;
            }
            if(requested && !Confirm("Al entrar a Windows, Kiwy Remote se abrirá minimizado y compartirá el escritorio con los equipos recordados. ¿Activar?"))return;
            Profile.Startup=requested;
            Status.Text=requested?"Inicio automático activado.":"Inicio automático desactivado.";
        }catch(Exception){Status.Text="No se pudo cambiar el inicio automático.";}
        finally{ReadSettings();}
    }
    void RdpSettings(object sender,RoutedEventArgs e){
        try{Process.Start(new ProcessStartInfo("ms-settings:remotedesktop"){UseShellExecute=true});}
        catch(Exception){Status.Text="Abre Configuración → Sistema → Escritorio remoto.";}
    }
    void OpenRdp(object sender,RoutedEventArgs e){
        try{
            var host=AddressPolicy.Parse(Address.Text).IdnHost;
            if(!Confirm($"¿Abrir Escritorio remoto de Microsoft para {host}? Necesitas autorización de Windows. Puede interrumpir la sesión local."))return;
            var start=new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,"mstsc.exe")){UseShellExecute=false};
            start.ArgumentList.Add("/v:"+host);
            start.ArgumentList.Add("/prompt");
            Process.Start(start);
        }catch(FormatException ex){Status.Text=ex.Message;}
        catch(Exception){Status.Text="No se pudo abrir Escritorio remoto de Microsoft.";}
    }
    void CopyLink(object sender,RoutedEventArgs e){
        try{Clipboard.SetText(Link.Text);Status.Text="Enlace copiado. Solo funciona para los equipos autorizados.";}
        catch(Exception){Status.Text="Selecciona el enlace para copiarlo.";}
    }
}
