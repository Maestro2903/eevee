using System.Runtime.InteropServices;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.Graphics;

namespace Eevee;

internal partial class Slab : Window
{
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] protected static extern bool GetCursorPos(out PointInt32 at);
    [DllImport("user32.dll")] private static extern nint GetWindowLongPtrW(nint window, int which);
    [DllImport("user32.dll")] private static extern nint SetWindowLongPtrW(nint window, int which, nint to);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool SetWindowPos(nint window, nint after, int x, int y, int w, int h, uint how);

    private readonly Border room = Look.Boxed("Pane", new Grid());
    private bool up;
    private int frames;
    private DispatcherTimer? late;
    public static int Moves { get; private set; }

    public Slab(string title, bool takes = true)
    {
        Title = title;
        var p = OverlappedPresenter.Create();
        p.SetBorderAndTitleBar(true, false);
        (p.IsAlwaysOnTop, p.IsResizable, p.IsMaximizable, p.IsMinimizable) = (true, false, false, false);
        AppWindow.SetPresenter(p);
        AppWindow.IsShownInSwitchers = false;
        Clear.Rounded(Handle);
        if (!takes) SetWindowLongPtrW(Handle, -20, GetWindowLongPtrW(Handle, -20) | 0x08000000);
        Content = room;
        Eyes.Mine.Add(Handle);
        Closed += (_, _) => { late?.Stop(); CompositionTarget.Rendered -= Drawn; Eyes.Mine.Remove(Handle); };
    }

    public nint Handle => WinRT.Interop.WindowNative.GetWindowHandle(this);
    public void Fill(FrameworkElement inside) => room.Child = inside;
    public void Dress(ElementTheme which) => room.RequestedTheme = which;
    public bool IsUp => up;

    public bool Lay(RectInt32 inside)
    {
        var (wider, higher) = (AppWindow.Size.Width - AppWindow.ClientSize.Width, AppWindow.Size.Height - AppWindow.ClientSize.Height);
        var (now, size) = (AppWindow.Position, AppWindow.Size);
        var to = new RectInt32(inside.X - wider / 2, inside.Y, inside.Width + wider, inside.Height + higher);
        if (now.X == to.X && now.Y == to.Y && size.Width == to.Width && size.Height == to.Height) return false;
        Moves++;
        if (size.Width == to.Width && size.Height == to.Height) AppWindow.Move(new PointInt32(to.X, to.Y)); else AppWindow.MoveAndResize(to);
        return true;
    }

    public void Up()
    {
        if (up) return;
        (up, frames) = (true, 0);
        Clear.Cloaked(Handle, true);
        AppWindow.Show(false);
        SetWindowPos(Handle, -1, 0, 0, 0, 0, 0x1 | 0x2 | 0x10);
        CompositionTarget.Rendered += Drawn;
        if (late is null) { late = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(250) }; late.Tick += (_, _) => Uncover(); }
        late.Start();
    }

    private void Drawn(object? _, RenderedEventArgs __) { if (++frames >= 2) Uncover(); }

    private void Uncover()
    {
        CompositionTarget.Rendered -= Drawn;
        late?.Stop();
        if (up) Clear.Cloaked(Handle, false);
    }

    public void Down()
    {
        if (!up) return;
        up = false;
        Uncover();
        AppWindow.Hide();
    }
}
