using System.IO;
using System.Windows;
using System.Windows.Automation;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;

namespace KiwyRemote;

internal sealed class Viewer : Window
{
    readonly WebView2 view=new();
    bool closed;
    public Viewer(Uri origin,string folder,Uri? display=null)
    {
        Title="Kiwy Remote   ·   "+origin.Host;
        Width=1220; Height=800; MinWidth=480; MinHeight=320;
        AutomationProperties.SetName(view,"Escritorio remoto de "+origin.Host);
        AutomationProperties.SetHelpText(view,"Usa la tecla de salida configurada en el visor para volver a la barra. Por defecto es F8.");
        SetResourceReference(BackgroundProperty,"Page");
        var panel=new System.Windows.Controls.DockPanel();
        var shot=new System.Windows.Controls.Button{Content="Guardar captura…",IsEnabled=false,HorizontalAlignment=HorizontalAlignment.Right};
        System.Windows.Controls.DockPanel.SetDock(shot,System.Windows.Controls.Dock.Top);
        panel.Children.Add(shot);panel.Children.Add(view);Content=panel;
        shot.Click+=async (_,_)=>{
            var save=new Microsoft.Win32.SaveFileDialog{FileName=$"Kiwy-{DateTime.Now:yyyyMMdd-HHmmss}.png",Filter="PNG|*.png"};
            if(save.ShowDialog(this)!=true)return;
            try{
                using var png=new MemoryStream();
                await view.CoreWebView2.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Png,png);
                await File.WriteAllBytesAsync(save.FileName,png.ToArray());
            }catch(Exception){MessageBox.Show("No se pudo guardar la captura.");}
        };
        Closed+=(_,_)=>{closed=true;view.Dispose();};
        Loaded+=async (_,_)=>{
            try{
                var env=await CoreWebView2Environment.CreateAsync(null,Path.Combine(folder,"Viewer"));
                if(closed)return;
                await view.EnsureCoreWebView2Async(env);
                if(closed)return;
                var core=view.CoreWebView2;
                core.Settings.AreHostObjectsAllowed=false;
                core.Settings.IsWebMessageEnabled=false;
                core.Settings.IsPasswordAutosaveEnabled=false;
                core.Settings.IsGeneralAutofillEnabled=false;
                core.Settings.AreDevToolsEnabled=false;
                core.NavigationStarting+=(_,e)=>e.Cancel=!AddressPolicy.SameHost(origin,e.Uri);
                core.NewWindowRequested+=(_,e)=>{
                    e.Handled=true;
                    if(!e.IsUserInitiated)return;
                    var request=e.Uri;
                    // Never show a modal dialog from a WebView2 event callback.
                    Dispatcher.InvokeAsync(()=>OpenWindow(origin,folder,request));
                };
                core.PermissionRequested+=(_,e)=>{
                    if(e.PermissionKind is CoreWebView2PermissionKind.Camera or CoreWebView2PermissionKind.Microphone or CoreWebView2PermissionKind.Geolocation)
                        e.State=CoreWebView2PermissionState.Deny;
                };
                core.NavigationCompleted+=(_,e)=>{
                    if(closed)return;
                    shot.IsEnabled=e.IsSuccess;
                    if(e.IsSuccess){
                        if(IsActive)view.Focus();
                        return;
                    }
                    if(e.WebErrorStatus==CoreWebView2WebErrorStatus.OperationCanceled)return;
                    Dispatcher.InvokeAsync(()=>{
                        if(!closed && MessageBox.Show(this,"Comprueba la VPN y que el equipo esté compartiendo. ¿Reintentar la conexión?",
                            "Sin conexión",MessageBoxButton.YesNo,MessageBoxImage.Warning,MessageBoxResult.No)==MessageBoxResult.Yes)
                            core.Reload();
                    });
                };
                core.Navigate((display ?? new Uri(origin,"equipos")).AbsoluteUri);
            }catch(Exception){
                if(closed)return;
                MessageBox.Show(this,"Revisa que Microsoft Edge WebView2 Runtime esté instalado.","No se pudo abrir el visor");
                Close();
            }
        };
    }

    void OpenWindow(Uri origin,string folder,string request){
        if(closed)return;
        if(!AddressPolicy.TryWindow(origin,request,out var target,out var display)){
            MessageBox.Show(this,"Este enlace no corresponde a una pantalla del equipo actual ni a otro anfitrión privado de Kiwy.",
                "Enlace no compatible",MessageBoxButton.OK,MessageBoxImage.Information);
            return;
        }
        if(target!=origin && MessageBox.Show(this,$"¿Abrir {target.IdnHost} en otro visor? Verifica el equipo antes de iniciar sesión.",
            "Cambiar de equipo",MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No)!=MessageBoxResult.Yes)return;
        var next=new Viewer(target,folder,display){Owner=Owner ?? this};
        next.Closed+=(_,_)=>{if(!closed && IsActive)view.Focus();};
        next.Show();
    }
}
