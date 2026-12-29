using System.Runtime.InteropServices;
using System.Text;

namespace KiwyRemote;

// An opt-in for receiving calls, never a peer permission. Only the last explicitly
// enabled server may resume on a normal launch. Disabling it never picks a fallback.
internal sealed record QuickBackground(string Origin,string LocalTag,string Name,bool Resume=true)
{
    internal bool Matches(string origin,string tag)=>Origin==origin && LocalTag==tag &&
        QuickProtocol.Hex(tag,64) && PairingClient.ParseOrigin(origin).GetLeftPart(UriPartial.Authority)==origin &&
        RecentDevice.Clean(Name,48)==Name;

    internal static List<QuickBackground> Update(IEnumerable<QuickBackground> profiles,string origin,QuickBackground? enable){
        var next=profiles.Where(p=>p.Origin!=origin).ToList();
        if(enable==null)return next;
        if(!enable.Matches(origin,enable.LocalTag) || next.Count>=30)throw new InvalidOperationException();
        return [enable with{Resume=true},..next.Select(p=>p with{Resume=false})];
    }

    internal static bool CanAccept(bool foreground,bool optedIn,bool interactive)=>
        interactive && (foreground || optedIn);
}

// Read-only checks. Never attach to, switch or interact with a secure desktop.
internal static class QuickDesktop
{
    [DllImport("user32.dll")] static extern IntPtr OpenInputDesktop(uint flags,bool inherit,uint access);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern bool GetUserObjectInformation(
        IntPtr obj,int index,StringBuilder name,int bytes,out int needed);
    [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr desktop);
    [DllImport("wtsapi32.dll",CharSet=CharSet.Unicode)] static extern bool WTSQuerySessionInformation(
        IntPtr server,int session,int kind,out IntPtr buffer,out int bytes);
    [DllImport("wtsapi32.dll")] static extern void WTSFreeMemory(IntPtr buffer);

    internal static bool Interactive(){
        if(!OperatingSystem.IsWindows())return false;
        try{
            // WTS_CURRENT_SESSION, WTSConnectState, WTSActive
            if(!WTSQuerySessionInformation(IntPtr.Zero,-1,8,out var state,out var size))return false;
            try{if(state==IntPtr.Zero || size<4 || Marshal.ReadInt32(state)!=0)return false;}
            finally{WTSFreeMemory(state);}
            var desktop=OpenInputDesktop(0,false,1); // DESKTOP_READOBJECTS
            if(desktop==IntPtr.Zero)return false;
            try{
                var name=new StringBuilder(128);
                return GetUserObjectInformation(desktop,2,name,name.Capacity*2,out _) &&
                    name.ToString().Equals("Default",StringComparison.OrdinalIgnoreCase);
            }finally{CloseDesktop(desktop);}
        }catch(Exception){return false;}
    }
}
