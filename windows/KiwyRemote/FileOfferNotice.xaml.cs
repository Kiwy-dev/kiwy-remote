using System.Windows;
using System.Windows.Interop;
using System.Windows.Threading;

namespace KiwyRemote;

internal partial class FileOfferNotice : Window
{
    readonly DispatcherTimer hide=new(){Interval=TimeSpan.FromSeconds(12)};
    readonly Action review,reject;

    public FileOfferNotice(long bytes,Action review,Action reject){
        InitializeComponent();
        this.review=review;this.reject=reject;
        // Keep filenames and peer details inside the verified session.
        Summary.Text=$"Archivo entrante · {bytes:N0} bytes";
        var area=SystemParameters.WorkArea;
        Left=Math.Max(area.Left,area.Right-Width-16);
        Top=Math.Max(area.Top,area.Bottom-Height-16);
        SourceInitialized+=(_,_)=>HwndSource.FromHwnd(new WindowInteropHelper(this).Handle)?.AddHook(NoActivate);
        hide.Tick+=(_,_)=>Close();
        Loaded+=(_,_)=>hide.Start();
        Closed+=(_,_)=>hide.Stop();
    }
    // ShowActivated covers display. Keep mouse clicks from taking focus too.
    static IntPtr NoActivate(IntPtr hwnd,int message,IntPtr wParam,IntPtr lParam,ref bool handled){
        const int WM_MOUSEACTIVATE=0x21,MA_NOACTIVATE=3;
        if(message!=WM_MOUSEACTIVATE)return IntPtr.Zero;
        handled=true;
        return new IntPtr(MA_NOACTIVATE);
    }
    void DismissClick(object sender,RoutedEventArgs e)=>Close();
    void ReviewClick(object sender,RoutedEventArgs e){Close();review();}
    void RejectClick(object sender,RoutedEventArgs e){Close();reject();}
}
