using System.IO;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;

namespace KiwyRemote;

// Exact local origins, embedded resources only. Never expose native objects,
// arbitrary navigation, persistent site storage or unprompted screen access.
internal static class LocalRtc
{
    internal const string Screen="https://kiwy-assistance.invalid/";
    internal const string Data="https://kiwy-direct.invalid/";
    static Stream? Resource(string prefix,string? asset){
        var assembly=typeof(LocalRtc).Assembly;
        if(asset==null)return null;
        if(asset=="html")return assembly.GetManifestResourceStream(prefix+asset);
        using var common=assembly.GetManifestResourceStream("Kiwy.LocalCandidates.js");
        using var script=assembly.GetManifestResourceStream(prefix+asset);
        if(common==null || script==null)return null;
        var bytes=new MemoryStream();
        common.CopyTo(bytes);bytes.WriteByte(10);script.CopyTo(bytes);
        bytes.Position=0;
        return bytes;
    }
    internal static async Task Open(WebView2 surface,string origin,Func<bool> closed,
        Action<string> receive,Action failure,Func<bool>? allowPicker=null){
        string prefix=origin switch{Screen=>"Kiwy.Assistance.",Data=>"Kiwy.Direct.",_=>throw new ArgumentException()};
        var env=await CoreWebView2Environment.CreateAsync(null,Path.Combine(Profile.Folder,"Assistance"));
        if(closed())return;
        var options=env.CreateCoreWebView2ControllerOptions();options.IsInPrivateModeEnabled=true;
        await surface.EnsureCoreWebView2Async(env,options);
        if(closed())return;
        var core=surface.CoreWebView2;
        core.Settings.AreHostObjectsAllowed=false;
        core.Settings.IsWebMessageEnabled=true;
        core.Settings.IsPasswordAutosaveEnabled=false;
        core.Settings.IsGeneralAutofillEnabled=false;
        core.Settings.AreDevToolsEnabled=false;
        core.Settings.AreDefaultContextMenusEnabled=false;
        core.Settings.AreBrowserAcceleratorKeysEnabled=false;
        core.Settings.IsStatusBarEnabled=false;
        core.Settings.IsZoomControlEnabled=false;
        bool navigated=false;
        core.NavigationStarting+=(_,e)=>{
            e.Cancel=navigated || e.Uri!=origin;
            if(!e.Cancel)navigated=true;
        };
        core.NewWindowRequested+=(_,e)=>e.Handled=true;
        core.PermissionRequested+=(_,e)=>e.State=CoreWebView2PermissionState.Deny;
        core.DownloadStarting+=(_,e)=>e.Cancel=true;
        core.ScreenCaptureStarting+=(_,e)=>{
            if(origin!=Screen || closed() || core.Source!=origin || allowPicker?.Invoke()!=true)e.Cancel=true;
        };
        core.AddWebResourceRequestedFilter("*",CoreWebView2WebResourceContext.All);
        core.WebResourceRequested+=(_,e)=>{
            string? asset=e.Request.Uri==origin?"html":e.Request.Uri==origin+"session.js"?"js":null;
            var bytes=Resource(prefix,asset);
            var mime=asset=="js"?"text/javascript":"text/html";
            e.Response=env.CreateWebResourceResponse(bytes,bytes==null?403:200,bytes==null?"Denied":"OK",
                "Content-Type: "+mime+"; charset=utf-8\r\nCache-Control: no-store\r\n"+
                "Content-Security-Policy: default-src 'none'; script-src 'self'; style-src 'unsafe-inline'; media-src blob:; base-uri 'none'; frame-ancestors 'none'");
        };
        int queued=0;bool overflow=false;
        core.WebMessageReceived+=(_,e)=>{
            if(overflow || closed() || core.Source!=origin || e.Source!=origin)return;
            if(origin==Data && queued>=64){
                overflow=true;_=surface.Dispatcher.InvokeAsync(failure);return;
            }
            var raw=e.WebMessageAsJson;
            if(raw.Length>135000){_=surface.Dispatcher.InvokeAsync(failure);return;}
            // WebView callbacks must return before any native consent dialogs.
            queued++;
            _=surface.Dispatcher.InvokeAsync(()=>{
                queued--;
                if(!closed() && core.Source==origin)receive(raw);
            });
        };
        core.ProcessFailed+=(_,_)=>surface.Dispatcher.InvokeAsync(failure);
        core.Navigate(origin);
    }
}
