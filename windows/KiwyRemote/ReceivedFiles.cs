using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;

namespace KiwyRemote;

public partial class MainWindow
{
    sealed record InboxRow(string Label,string Path);
    int scan;
    async void RefreshInbox(object? sender,RoutedEventArgs e){
        var previous=(Inboxes.SelectedItem as InboxRow)?.Path;
        int current=++scan;
        InboxStatus.Text="Buscando archivos recibidos…";
        try{
            var result=await Task.Run(()=>{
                var downloads=DeviceInbox.Downloads();
                return (downloads,paths:DeviceInbox.List(downloads));
            });
            if(closing || current!=scan)return;
            var names=new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
            foreach(var grant in grants)names[DeviceInbox.FolderName(grant.Node)]=grant.Label;
            foreach(var peer in Peers.Items.OfType<Peer>()){
                try{names[DeviceInbox.FolderName(peer.Id)]=peer.Description;}
                catch(FormatException){}
            }
            var rows=result.paths.Select(path=>{
                string folder=Path.GetFileName(path);
                return new InboxRow(names.GetValueOrDefault(folder,folder),path);
            }).ToArray();
            Inboxes.ItemsSource=rows;
            Inboxes.SelectedItem=rows.FirstOrDefault(r=>r.Path==previous) ?? rows.FirstOrDefault();
            if(rows.Length==0)InboxPath.Text=Path.Combine(result.downloads,DeviceInbox.RootName);
            InboxStatus.Text=rows.Length==0?"Aún no hay carpetas. Se crearán cuando recibas archivos.":
                rows.Length==1?"Un equipo tiene una carpeta en esta PC.":$"{rows.Length} equipos tienen carpetas en esta PC.";
        }catch(Exception){
            if(current!=scan)return;
            Inboxes.ItemsSource=null;
            InboxPath.Clear();
            InboxStatus.Text="No se pudo consultar Descargas. Revisa el acceso a la carpeta en el Explorador.";
        }
    }
    void SelectInbox(object sender,SelectionChangedEventArgs e){
        InboxPath.Text=(Inboxes.SelectedItem as InboxRow)?.Path ?? "";
        OpenInboxButton.IsEnabled=Inboxes.SelectedItem!=null;
    }
    void InboxKey(object sender,KeyEventArgs e){
        if(e.Key==Key.Enter){e.Handled=true;OpenInbox(sender,e);}
    }
    void OpenInbox(object sender,RoutedEventArgs e){
        if(Inboxes.SelectedItem is not InboxRow selected)return;
        try{DeviceInbox.Open(selected.Path);}
        catch(Exception){InboxStatus.Text="No se pudo abrir la carpeta. Actualiza la lista y comprueba su ubicación.";}
    }
    void OpenDownloads(object sender,RoutedEventArgs e){
        try{DeviceInbox.Open(DeviceInbox.Downloads());}
        catch(Exception){InboxStatus.Text="Abre Descargas desde el Explorador de archivos.";}
    }
    void ShowFiles(object sender,RoutedEventArgs e){FilesTab.IsSelected=true;FilesTab.Focus();}
    void ShowShare(object sender,RoutedEventArgs e){ShareTab.IsSelected=true;ShareTab.Focus();}
    void ShowSettings(object sender,RoutedEventArgs e){SettingsTab.IsSelected=true;SettingsTab.Focus();}
    void ShowPairing(object sender,RoutedEventArgs e){PairTab.IsSelected=true;PairTab.Focus();}
}
