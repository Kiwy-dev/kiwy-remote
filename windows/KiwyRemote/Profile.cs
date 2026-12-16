using System.IO;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.Win32;

namespace KiwyRemote;

internal static class Profile
{
    public static readonly string Folder=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"KiwyRemote");
    static readonly string FileName=Path.Combine(Folder,"devices.dat");
    static readonly byte[] Purpose="Kiwy Remote v1"u8.ToArray();
    const string Run=@"Software\Microsoft\Windows\CurrentVersion\Run";
    const string Entry="Kiwy Remote";
    static string Command=>$"\"{Environment.ProcessPath}\" --startup";
    public static bool Installed=>string.Equals(Path.TrimEndingDirectorySeparator(AppContext.BaseDirectory),
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Programs","Kiwy Remote"),
        StringComparison.OrdinalIgnoreCase);
    public static bool Startup {
        get {
            using var key=Registry.CurrentUser.OpenSubKey(Run);
            return Installed && key?.GetValue(Entry) is string s && s==Command;
        }
        set {
            if(!Installed)throw new InvalidOperationException();
            using var key=Registry.CurrentUser.CreateSubKey(Run);
            if(value)key.SetValue(Entry,Command);
            else key.DeleteValue(Entry,false);
        }
    }
    public static List<Grant> Load() {
        if(!File.Exists(FileName))return new();
        var data=ProtectedData.Unprotect(File.ReadAllBytes(FileName),Purpose,DataProtectionScope.CurrentUser);
        return JsonSerializer.Deserialize<List<Grant>>(data)??new();
    }
    public static void Save(IEnumerable<Grant> items) {
        Directory.CreateDirectory(Folder);
        var saved=items.Where(g=>g.Remember).ToArray();
        var data=JsonSerializer.SerializeToUtf8Bytes(saved);
        File.WriteAllBytes(FileName+".tmp",ProtectedData.Protect(data,Purpose,DataProtectionScope.CurrentUser));
        File.Move(FileName+".tmp",FileName,true);
        foreach(var file in Directory.EnumerateFiles(Folder,"session-*.bin")){
            if(!saved.Any(g=>Path.GetFileName(file)=="session-"+g.Generation+".bin"))
                try{File.Delete(file);}catch(IOException){}catch(UnauthorizedAccessException){}
        }
    }
}
