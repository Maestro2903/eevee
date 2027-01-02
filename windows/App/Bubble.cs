using System.Runtime.InteropServices;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.Foundation;
using Windows.Graphics;

namespace Eevee;

internal sealed partial class Bubble : Window
{
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool GetCursorPos(out PointInt32 at);
    [DllImport("user32.dll")] private static extern uint GetDpiForWindow(nint window);
    [DllImport("user32.dll")] private static extern nint GetWindowLongPtrW(nint window, int which);
    [DllImport("user32.dll")] private static extern nint SetWindowLongPtrW(nint window, int which, nint to);

    private readonly FrameworkElement inside;
    private readonly double wide;
    private readonly bool near;
    private readonly PointInt32 mouse;
    private readonly RectInt32 area;

    public Bubble(string title, FrameworkElement inside, double wide, bool near, ElementTheme theme)
    {
        (this.inside, this.wide, this.near) = (inside, wide, near);
        Title = title;
        SystemBackdrop = new DesktopAcrylicBackdrop();
        var p = OverlappedPresenter.Create();
        p.SetBorderAndTitleBar(true, false);
        (p.IsAlwaysOnTop, p.IsResizable, p.IsMaximizable, p.IsMinimizable) = (true, false, false, false);
        AppWindow.SetPresenter(p);
        AppWindow.IsShownInSwitchers = false;
        Clear.Rounded(Handle);
        inside.Width = wide;
        Content = new Grid { Children = { inside }, RequestedTheme = theme };
        area = (GetCursorPos(out mouse) ? DisplayArea.GetFromPoint(mouse, DisplayAreaFallback.Nearest) : DisplayArea.Primary).WorkArea;
        if (!near) SetWindowLongPtrW(Handle, -20, GetWindowLongPtrW(Handle, -20) | 0x08000000);
        Eyes.Mine.Add(Handle);
        Closed += (_, _) => Eyes.Mine.Remove(Handle);
        inside.SizeChanged += (_, _) => Fit();
    }

    public nint Handle => WinRT.Interop.WindowNative.GetWindowHandle(this);

    public void Appear()
    {
        Fit();
        if (near) Activate(); else AppWindow.Show(false);
        Fit();
    }

    private void Fit()
    {
        var scale = GetDpiForWindow(Handle) / 96.0;
        inside.Measure(new Size(wide, double.PositiveInfinity));
        var w = (int)Math.Ceiling(wide * scale) + AppWindow.Size.Width - AppWindow.ClientSize.Width;
        var h = (int)Math.Ceiling(inside.DesiredSize.Height * scale) + AppWindow.Size.Height - AppWindow.ClientSize.Height;
        var gap = (int)(14 * scale);
        var (x, y) = near ? (mouse.X - (int)(40 * scale), mouse.Y + (int)(18 * scale)) : (area.X + (area.Width - w) / 2, area.Y + area.Height - h - gap);
        if (near && y + h > area.Y + area.Height - gap) y = mouse.Y - h - gap;
        AppWindow.MoveAndResize(new RectInt32(Math.Clamp(x, area.X + gap, Math.Max(area.X + gap, area.X + area.Width - w - gap)), Math.Clamp(y, area.Y + gap, Math.Max(area.Y + gap, area.Y + area.Height - h - gap)), w, h));
    }
}

internal sealed partial class Bars : UserControl
{
    private readonly Rectangle[] bars = [.. Enumerable.Range(0, 5).Select(_ => new Rectangle { Width = 3, Height = 4, RadiusX = 1.5, RadiusY = 1.5, VerticalAlignment = VerticalAlignment.Center, Style = Look.Style("Bar") })];
    private readonly DispatcherTimer beat = new() { Interval = TimeSpan.FromMilliseconds(40) };
    private double at, now;

    public Bars(Func<double> level)
    {
        var wave = Look.Side(3, [.. bars]);
        (wave.Height, wave.Width, wave.VerticalAlignment) = (20, 27, VerticalAlignment.Center);
        Content = wave;
        beat.Tick += (_, _) =>
        {
            at += 0.04;
            var loud = Math.Sqrt(Math.Clamp(level(), 0, 1));
            now += (loud - now) * (loud > now ? 0.5 : 0.2);
            double[] share = [0.45, 0.8, 1, 0.8, 0.45];
            for (var i = 0; i < bars.Length; i++) bars[i].Height = 3 + 16 * now * share[i] * (0.8 + 0.2 * Math.Sin(at * 9 + i * 1.7));
        };
        Loaded += (_, _) => beat.Start();
        Unloaded += (_, _) => beat.Stop();
    }
}
