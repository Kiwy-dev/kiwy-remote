using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

namespace KiwyRemote;

internal static class DeviceInbox
{
    public const string RootName="Kiwy Remote";
    // Same encoding as KiwyPair::inboxName in the Windows host.
    public static string FolderName(string node){
        if(node.Length is <1 or >96 || !node.All(c=>char.IsAsciiLetterOrDigit(c) || c=='_' || c=='-'))
            throw new FormatException("Identificador de equipo inválido.");
        var text=new StringBuilder("Equipo-");
        foreach(var c in node){
            if(char.IsAsciiLetterUpper(c))text.Append('~');
            text.Append(c);
        }
        return text.ToString();
    }
    [DllImport("shell32.dll", ExactSpelling=true)]
    static extern int SHGetKnownFolderPath(in Guid id,uint flags,IntPtr token,out IntPtr value);

    public static string Downloads(){
        var id=new Guid("374DE290-123F-4565-9164-39C4925E467B");
        int status=SHGetKnownFolderPath(in id,0,IntPtr.Zero,out IntPtr value);
        try{
            Marshal.ThrowExceptionForHR(status);
            return Marshal.PtrToStringUni(value) ?? throw new DirectoryNotFoundException();
        }finally{Marshal.FreeCoTaskMem(value);}
    }
    static bool OrdinaryFolder(string folder)=>Directory.Exists(folder) &&
        (File.GetAttributes(folder)&FileAttributes.ReparsePoint)==0;

    public static string[] List(string downloads){
        var root=Path.Combine(downloads,RootName);
        if(!OrdinaryFolder(root))return [];
        return Directory.EnumerateDirectories(root,"Equipo-*",SearchOption.TopDirectoryOnly)
            .Where(OrdinaryFolder).Order(StringComparer.OrdinalIgnoreCase).ToArray();
    }

    public static void Open(string folder){
        var downloads=Downloads();
        var root=Path.Combine(downloads,RootName);
        if(!folder.Equals(downloads,StringComparison.OrdinalIgnoreCase) &&
            (!OrdinaryFolder(root) || !OrdinaryFolder(folder) ||
             !string.Equals(Path.GetDirectoryName(folder),root,StringComparison.OrdinalIgnoreCase)))
            throw new DirectoryNotFoundException();
        var explorer=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),"explorer.exe");
        Process.Start(new ProcessStartInfo(explorer){UseShellExecute=false,ArgumentList={folder}});
    }
}
