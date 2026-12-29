using System.Runtime.InteropServices;
using System.Text.Json;
using System.Windows.Interop;

namespace KiwyRemote;

// User-session only. Never elevate, inject into the Kiwy UI or retain a grant.
internal sealed class SessionInput : IDisposable
{
    [StructLayout(LayoutKind.Sequential)] struct Mouse {public int x,y;public uint data,flags,time;public UIntPtr extra;}
    [StructLayout(LayoutKind.Sequential)] struct Keyboard {public ushort key,scan;public uint flags,time;public UIntPtr extra;}
    [StructLayout(LayoutKind.Explicit)] struct Body {
        [FieldOffset(0)]public Mouse mouse;
        [FieldOffset(0)]public Keyboard keyboard;
    }
    [StructLayout(LayoutKind.Sequential)] struct Event {public uint kind;public Body body;}
    [StructLayout(LayoutKind.Sequential)] struct Point {public int x,y;}
    [DllImport("user32.dll")] static extern uint SendInput(uint count,Event[] data,int size);
    [DllImport("user32.dll")] static extern int GetSystemMetrics(int metric);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Point p);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr hwnd,uint flags);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd,out uint pid);
    [DllImport("user32.dll")] static extern bool RegisterHotKey(IntPtr hwnd,int id,uint modifiers,uint key);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr hwnd,int id);
    readonly HashSet<int> keys=[];
    readonly HashSet<int> buttons=[];
    IntPtr handle;
    HwndSource? source;
    Action? stop;
    int width,height,count;
    long bucket;
    public bool Allowed=>handle!=IntPtr.Zero;
    public static bool SingleMonitor()=>GetSystemMetrics(80)==1;
    public bool CanContinue()=>Allowed && SingleMonitor() && GetSystemMetrics(0)==width && GetSystemMetrics(1)==height;
    public bool Enable(IntPtr window,Action stopNow){
        if(!SingleMonitor() || Allowed || window==IntPtr.Zero)return false;
        source=HwndSource.FromHwnd(window);
        if(source==null || !RegisterHotKey(window,1,0x4003,0x77))return false;
        handle=window;stop=stopNow;
        width=GetSystemMetrics(0);height=GetSystemMetrics(1);
        source.AddHook(Hook);
        return true;
    }
    IntPtr Hook(IntPtr hwnd,int msg,IntPtr w,IntPtr l,ref bool handled){
        if(msg==0x0312 && w.ToInt32()==1 && Allowed){
            handled=true;
            var action=stop;
            var scheduler=source!.Dispatcher;
            Dispose();
            if(action!=null)scheduler.InvokeAsync(action);
        }
        return IntPtr.Zero;
    }
    static bool OtherWindow(IntPtr target){
        if(target==IntPtr.Zero)return false;
        GetWindowThreadProcessId(GetAncestor(target,2),out uint owner);
        return owner!=0 && owner!=Environment.ProcessId;
    }
    static bool Send(Event e)=>SendInput(1,[e],Marshal.SizeOf<Event>())==1;
    static bool MouseEvent(uint flags,int x=0,int y=0,int data=0)=>Send(new Event{
        kind=0,body=new Body{mouse=new Mouse{x=x,y=y,flags=flags,data=unchecked((uint)data)}}});
    static bool KeyEvent(int key,bool down,bool text=false)=>Send(new Event{
        kind=1,body=new Body{keyboard=new Keyboard{key=(ushort)(text?0:key),scan=(ushort)(text?key:0),
        flags=(down?0u:2u)|(text?4u:key is >=33 and <=46?1u:0u)}}});
    static uint Button(int button)=>button switch{0=>2u,1=>32u,2=>8u,_=>0u};
    static int VirtualKey(string code)=>code switch{
        ['K','e','y',var letter] when char.IsAsciiLetterUpper(letter)=>letter,
        ['D','i','g','i','t',var digit] when char.IsAsciiDigit(digit)=>digit,
        "Space"=>32,"Enter"=>13,"Tab"=>9,"Backspace"=>8,"Delete"=>46,"Escape"=>27,
        "ShiftLeft" or "ShiftRight"=>16,"ControlLeft" or "ControlRight"=>17,
        "AltLeft" or "AltRight"=>18,"ArrowLeft"=>37,"ArrowRight"=>39,"ArrowDown"=>40,"ArrowUp"=>38,
        "Home"=>36,"End"=>35,"PageUp"=>33,"PageDown"=>34,"Insert"=>45,
        "Comma"=>188,"Period"=>190,"Slash"=>191,"Minus"=>189,"Equal"=>187,"Semicolon"=>186,
        "Quote"=>222,"Backquote"=>192,"BracketLeft"=>219,"BracketRight"=>221,"Backslash"=>220,
        _=>0
    };
    public bool Accept(JsonElement msg){
        if(!CanContinue())return false;
        long now=Environment.TickCount64/1000;
        if(now!=bucket){bucket=now;count=0;}
        if(++count>600)return false;
        InputPacket p;
        try{p=InputPacket.Parse(msg);}catch(Exception){return false;}
        if(p.Tag==0){Release();return true;}
        if(p.Tag<=4){
            if(p.Tag==3){
                if(buttons.Remove(p.Button))return MouseEvent(Button(p.Button)*2);
                return true;
            }
            var target=WindowFromPoint(new Point{x=(int)(p.X*(width-1L)/65535),y=(int)(p.Y*(height-1L)/65535)});
            if(!OtherWindow(target)){Release();return true;}
            if(!MouseEvent(0x8001,p.X,p.Y))return false;
            if(p.Tag==2 && buttons.Add(p.Button))return MouseEvent(Button(p.Button));
            if(p.Tag==4){
                if(p.Dy!=0 && !MouseEvent(0x0800,data:-(int)p.Dy))return false;
                if(p.Dx!=0 && !MouseEvent(0x1000,data:(int)p.Dx))return false;
            }
            return true;
        }
        if(!OtherWindow(GetForegroundWindow())){Release();return true;}
        if(p.Tag==7){
            foreach(char c in p.Text)if(!KeyEvent(c,true,true) || !KeyEvent(c,false,true))return false;
            return true;
        }
        int key=VirtualKey(p.Text);
        if(key==0)return true;
        if(p.Tag==5){keys.Add(key);return KeyEvent(key,true);}
        return !keys.Remove(key) || KeyEvent(key,false);
    }
    void Release(){
        foreach(var key in keys)KeyEvent(key,false);
        foreach(var button in buttons)MouseEvent(Button(button)*2);
        keys.Clear();buttons.Clear();
    }
    public void Dispose(){
        if(!Allowed)return;
        var old=handle;
        handle=IntPtr.Zero;stop=null;
        Release();
        UnregisterHotKey(old,1);
        source?.RemoveHook(Hook);source=null;
    }
}
