using System.IO;
using System.Security.Cryptography;
using System.Text.Json;
using System.Windows.Media.Imaging;

namespace KiwyRemote;

// Separate current-user DPAPI records. History never contains signaling codes or keys.
internal static class DeviceStore
{
    static string HistoryPath=>Path.Combine(Profile.Folder,"recent-v2.dat");
    static string BackgroundPath=>Path.Combine(Profile.Folder,"quick-background-v1.dat");
    static byte[] Purpose(string purpose)=>System.Text.Encoding.UTF8.GetBytes("Kiwy Remote v2 "+purpose);
    static byte[] Read(string path,string purpose,int max){
        if(new FileInfo(path).Length>max)throw new InvalidDataException();
        return ProtectedData.Unprotect(File.ReadAllBytes(path),Purpose(purpose),DataProtectionScope.CurrentUser);
    }
    static void Write(string path,string purpose,byte[] data,bool overwrite=true){
        Directory.CreateDirectory(Profile.Folder);
        string temp=path+"."+Guid.NewGuid().ToString("N")+".tmp";
        try{
            File.WriteAllBytes(temp,ProtectedData.Protect(data,Purpose(purpose),DataProtectionScope.CurrentUser));
            File.Move(temp,path,overwrite);
        }finally{File.Delete(temp);}
    }
    static string KeyPath(string origin)=>Path.Combine(Profile.Folder,
        "quick-"+Convert.ToHexStringLower(SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(origin)))+".dat");
    // Showing an inactive number must never register a device or create a new credential.
    internal static string ExistingNumber(string origin){
        string path=KeyPath(origin);
        return File.Exists(path)?QuickProtocol.FromTag(QuickProtocol.Tag(ReadKey(path,origin))):"";
    }
    internal static string Key(string origin){
        string path=KeyPath(origin);
        if(!File.Exists(path)){
            byte[] fresh=RandomNumberGenerator.GetBytes(32);
            try{Write(path,origin,fresh,false);}
            catch(IOException) when(File.Exists(path)){}
            finally{CryptographicOperations.ZeroMemory(fresh);}
        }
        return ReadKey(path,origin);
    }
    static string ReadKey(string path,string origin){
        var key=Read(path,origin,4096);
        try{
            if(key.Length!=32)throw new InvalidDataException();
            return Convert.ToHexStringLower(key);
        }finally{CryptographicOperations.ZeroMemory(key);}
    }
    static List<QuickBackground> BackgroundProfiles()=>File.Exists(BackgroundPath)
        ? JsonSerializer.Deserialize<List<QuickBackground>>(Read(BackgroundPath,"background",65536))??[]
        : [];
    internal static QuickBackground? Background(string? origin=null){
        var profile=BackgroundProfiles().SingleOrDefault(p=>origin==null?p.Resume:p.Origin==origin);
        if(profile==null)return null;
        var path=KeyPath(profile.Origin);
        return File.Exists(path) && profile.Matches(profile.Origin,QuickProtocol.Tag(ReadKey(path,profile.Origin)))
            ? profile:null;
    }
    internal static void SetBackground(string origin,QuickBackground? enable){
        var profiles=QuickBackground.Update(BackgroundProfiles(),origin,enable);
        Write(BackgroundPath,"background",JsonSerializer.SerializeToUtf8Bytes(profiles));
    }
    internal static string ResumeKey(QuickBackground profile){
        // Automatic registration never creates a replacement key.
        var key=ReadKey(KeyPath(profile.Origin),profile.Origin);
        if(!profile.Matches(profile.Origin,QuickProtocol.Tag(key)) || Background(profile.Origin)!=profile)
            throw new InvalidOperationException();
        return key;
    }
    public static List<RecentDevice> Load(){
        if(!File.Exists(HistoryPath))return [];
        var items=JsonSerializer.Deserialize<List<RecentDevice>>(Read(HistoryPath,"devices",6_000_000))??[];
        if(items.Count>RecentDevices.Capacity || items.Count(d=>d.Favorite)>RecentDevices.MaxSaved)
            throw new InvalidDataException();
        return items;
    }
    static void Save(List<RecentDevice> items)=>Write(HistoryPath,"devices",JsonSerializer.SerializeToUtf8Bytes(items));
    public static RecentDevice Add(bool host,QuickCall? call){
        var items=Load();
        var device=RecentDevices.Record(items,host,call?.Origin??"",call?.Peer,DateTimeOffset.UtcNow.ToUnixTimeSeconds());
        Save(items);return device;
    }
    public static void Change(string id,Func<RecentDevice,RecentDevice?> update){
        var items=Load();
        int index=items.FindIndex(d=>d.Id==id);
        if(index<0)throw new InvalidDataException();
        var replacement=update(items[index]);
        if(replacement==null)items.RemoveAt(index);
        else items[index]=replacement;
        if(items.Count(d=>d.Favorite)>RecentDevices.MaxSaved)throw new InvalidOperationException();
        Save(items);
    }
    public static void ClearRecent()=>Save(Load().Where(d=>d.Favorite).ToList());
    public static BitmapSource? Preview(byte[]? jpeg){
        if(jpeg==null)return null;
        if(jpeg.Length is 0 or >49152)throw new InvalidDataException();
        using var input=new MemoryStream(jpeg);
        var frames=new JpegBitmapDecoder(input,BitmapCreateOptions.IgnoreColorProfile,BitmapCacheOption.OnLoad).Frames;
        if(frames.Count!=1 || frames[0].PixelWidth!=192 || frames[0].PixelHeight!=108)throw new InvalidDataException();
        var result=frames[0];result.Freeze();return result;
    }
}
