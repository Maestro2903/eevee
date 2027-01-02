using System.Runtime.InteropServices;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Windows.Graphics;

namespace Eevee;

internal sealed partial class Clear : SystemBackdrop
{
    private delegate nint Proc(nint window, uint message, nint a, nint b, nuint id, nuint data);
    [StructLayout(LayoutKind.Sequential)] private struct Margins { public int Left, Right, Top, Bottom; }
    [StructLayout(LayoutKind.Sequential)] private struct Blur { public uint Flags; public int On; public nint Region; public int Maximized; }
    [StructLayout(LayoutKind.Sequential)] private struct Box { public int Left, Top, Right, Bottom; }

    [DllImport("dwmapi.dll")] private static extern int DwmExtendFrameIntoClientArea(nint window, ref Margins margins);
    [DllImport("dwmapi.dll")] private static extern int DwmEnableBlurBehindWindow(nint window, ref Blur blur);
    [DllImport("dwmapi.dll")] private static extern int DwmSetWindowAttribute(nint window, int which, ref int value, int size);
    [DllImport("comctl32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool SetWindowSubclass(nint window, Proc proc, nuint id, nuint data);
    [DllImport("comctl32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool RemoveWindowSubclass(nint window, Proc proc, nuint id);
    [DllImport("comctl32.dll")] private static extern nint DefSubclassProc(nint window, uint message, nint a, nint b);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool GetClientRect(nint window, out Box box);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool GetWindowRect(nint window, out Box box);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool ClientToScreen(nint window, ref PointInt32 at);
    [DllImport("user32.dll")] private static extern int FillRect(nint dc, ref Box box, nint brush);
    [DllImport("user32.dll")] private static extern int SetWindowRgn(nint window, nint region, [MarshalAs(UnmanagedType.Bool)] bool draw);
    [DllImport("gdi32.dll")] private static extern nint GetStockObject(int which);
    [DllImport("gdi32.dll")] private static extern nint CreateRectRgn(int a, int b, int c, int d);
    [DllImport("gdi32.dll")] private static extern nint CreateRoundRectRgn(int a, int b, int c, int d, int w, int h);
    [DllImport("gdi32.dll")] private static extern int CombineRgn(nint into, nint a, nint b, int how);
    [DllImport("gdi32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool DeleteObject(nint thing);

    private static readonly Proc Shared = Heard;
    private static Windows.UI.Composition.Compositor? draws;
    private nint window;

    protected override void OnTargetConnected(ICompositionSupportsSystemBackdrop target, XamlRoot root)
    {
        base.OnTargetConnected(target, root);
        window = (nint)root.ContentIslandEnvironment.AppWindowId.Value;
        SetWindowSubclass(window, Shared, 1, 0);
        Glass(window);
        Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread().EnsureSystemDispatcherQueue();
        target.SystemBackdrop = (draws ??= new Windows.UI.Composition.Compositor()).CreateColorBrush(Look.Of(0));
    }

    protected override void OnTargetDisconnected(ICompositionSupportsSystemBackdrop target)
    {
        base.OnTargetDisconnected(target);
        var old = target.SystemBackdrop;
        target.SystemBackdrop = null;
        old?.Dispose();
        if (window != 0) RemoveWindowSubclass(window, Shared, 1);
        window = 0;
    }

    private static void Glass(nint window)
    {
        var none = new Margins();
        _ = DwmExtendFrameIntoClientArea(window, ref none);
        var nowhere = CreateRectRgn(-2, -2, -1, -1);
        var blur = new Blur { Flags = 3, On = 1, Region = nowhere };
        _ = DwmEnableBlurBehindWindow(window, ref blur);
        DeleteObject(nowhere);
        var (square, bare) = (1, unchecked((int)0xFFFFFFFE));
        _ = DwmSetWindowAttribute(window, 33, ref square, 4);
        _ = DwmSetWindowAttribute(window, 34, ref bare, 4);
    }

    private static nint Heard(nint window, uint message, nint a, nint b, nuint id, nuint data)
    {
        if (message == 0x0014 && GetClientRect(window, out var box)) { FillRect(a, ref box, GetStockObject(4)); return 1; }
        if (message == 0x031E) { Glass(window); return 0; }
        return DefSubclassProc(window, message, a, b);
    }

    public static void Rounded(nint window)
    {
        var round = 2;
        _ = DwmSetWindowAttribute(window, 33, ref round, 4);
    }

    public static void Only(nint window, IEnumerable<(RectInt32 At, int Round)> parts)
    {
        var at = new PointInt32();
        if (!GetWindowRect(window, out var whole) || !GetClientRect(window, out var inside) || !ClientToScreen(window, ref at)) return;
        var (x, y) = (at.X - whole.Left, at.Y - whole.Top);
        var all = CreateRectRgn(0, 0, 0, 0);
        foreach (var (r, round) in parts)
        {
            var one = CreateRoundRectRgn(r.X + x, r.Y + y, r.X + x + r.Width + 1, r.Y + y + r.Height + 1, round * 2, round * 2);
            _ = CombineRgn(all, all, one, 2);
            DeleteObject(one);
        }
        var seen = CreateRectRgn(x, y, x + inside.Right, y + inside.Bottom);
        _ = CombineRgn(all, all, seen, 1);
        DeleteObject(seen);
        if (SetWindowRgn(window, all, true) == 0) DeleteObject(all);
    }
}
