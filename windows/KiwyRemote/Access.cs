using System.Diagnostics;
using System.IO;
using System.Windows;
using Microsoft.Win32;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;

namespace KiwyRemote;

public partial class MainWindow
{
    bool Confirm(string message)=>MessageBox.Show(this,message,"Kiwy Remote",MessageBoxButton.YesNo,
        MessageBoxImage.Question,MessageBoxResult.No)==MessageBoxResult.Yes;

    static string WindowsIdentity(){
        try{
            const string path=@"HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Terminal Server";
            if(Registry.GetValue(path,"fDenyTSConnections",null) is not 0 ||
               Registry.GetValue(path+@"\WinStations\RDP-Tcp","UserAuthentication",null) is not 1)return "-";
            using var store=new X509Store("Remote Desktop",StoreLocation.LocalMachine);
            store.Open(OpenFlags.ReadOnly|OpenFlags.OpenExistingOnly);
            var current=store.Certificates.Cast<X509Certificate2>().Where(c=>c.NotBefore<=DateTime.Now && DateTime.Now<c.NotAfter).ToArray();
            return current.Length==1?current[0].GetCertHashString(HashAlgorithmName.SHA256):"-";
        }catch(CryptographicException){return "-";}
        catch(System.Security.SecurityException){return "-";}
    }
    void ReadSettings(){
        try{
            Startup.IsEnabled=Profile.Installed;
            Startup.IsChecked=Profile.Startup;
            if(!Profile.Installed)StartupHint.Text="Instala la aplicación para activar el inicio automático.";
            const string path=@"HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Terminal Server";
            bool enabled=Registry.GetValue(path,"fDenyTSConnections",null) is 0;
            bool nla=Registry.GetValue(path+@"\WinStations\RDP-Tcp","UserAuthentication",null) is 1;
            var id=WindowsIdentity();
            NativeIdentity.Text=id=="-"?"Identidad pendiente. Activa Escritorio remoto con NLA y vuelve a compartir.":"Código de esta PC para Kiwy   "+id[..12];
            string edition=Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion","EditionID",null) as string ?? "";
            bool home=edition.StartsWith("Core",StringComparison.OrdinalIgnoreCase);
            RdpButton.IsEnabled=!home;
            NativeIdentity.Visibility=home?Visibility.Collapsed:Visibility.Visible;
            RdpStatus.Text=home
                ?"Windows Home puede conectarse a otra PC, pero no recibir conexiones de Escritorio remoto."
                :!enabled?"Escritorio remoto desactivado":!nla?"Revisa la autenticación de nivel de red":
                "Escritorio remoto habilitado con autenticación de nivel de red";
        }catch(Exception){RdpStatus.Text="Comprueba la configuración en Windows.";}
    }
    void ChangeStartup(object sender,RoutedEventArgs e){
        try{
            bool requested=Startup.IsChecked==true;
            if(requested && !grants.Any(g=>g.Remember)){
                StartupNotice.Text="Primero autoriza un equipo durante 30 días.";return;
            }
            if(requested && !Confirm("Al entrar a Windows, Kiwy Remote se abrirá minimizado y compartirá el escritorio con los equipos recordados. ¿Activar?"))return;
            Profile.Startup=requested;
            StartupNotice.Text=requested?"Inicio automático activado.":"Inicio automático desactivado.";
        }catch(Exception){StartupNotice.Text="No se pudo cambiar el inicio automático.";}
        finally{ReadSettings();}
    }
    void RdpSettings(object sender,RoutedEventArgs e){
        try{Process.Start(new ProcessStartInfo("ms-settings:remotedesktop"){UseShellExecute=true});}
        catch(Exception){RdpStatus.Text="Abre Configuración → Sistema → Escritorio remoto.";}
    }
    void OpenRdp(object sender,RoutedEventArgs e){
        try{
            var host=AddressPolicy.Parse(Address.Text).IdnHost;
            if(!Confirm($"¿Abrir Escritorio remoto de Microsoft para {host}?\n\nRequiere una PC compatible con RDP habilitado, conexión por Tailscale y una cuenta de Windows autorizada. Puede bloquear la pantalla local. Dejar de compartir en Kiwy no cierra la sesión de Windows.\n\nSi cancelas, tu asistencia actual seguirá igual."))return;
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
