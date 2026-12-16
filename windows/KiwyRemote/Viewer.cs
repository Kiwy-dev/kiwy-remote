using System.IO;
using System.Windows;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;

namespace KiwyRemote;

internal sealed class Viewer : Window
{
    readonly WebView2 view=new();
    bool closed;
    public Viewer(Uri origin,string folder)
    {
        Title="Kiwy Remote   ·   "+origin.Host;
        Width=1220; Height=800; MinWidth=480; MinHeight=320;
        Content=view;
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
                core.NewWindowRequested+=(_,e)=>e.Handled=true;
                core.PermissionRequested+=(_,e)=>{
                    if(e.PermissionKind is CoreWebView2PermissionKind.Camera or CoreWebView2PermissionKind.Microphone or CoreWebView2PermissionKind.Geolocation)
                        e.State=CoreWebView2PermissionState.Deny;
                };
                core.Navigate(new Uri(origin,"equipos").AbsoluteUri);
            }catch(Exception){
                if(closed)return;
                MessageBox.Show(this,"Revisa que Microsoft Edge WebView2 Runtime esté instalado.","No se pudo abrir el visor");
                Close();
            }
        };
    }
}
