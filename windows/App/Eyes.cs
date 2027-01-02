using System.Runtime.InteropServices;
using Windows.Graphics;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

namespace Eevee;

internal sealed record Shot(int Id, string Image, int Width, int Height, RectInt32 Screen, RectInt32 Area, bool Circled = false)
{
    public PointInt32? Place(int x, int y) => x < 0 || y < 0 || x > Width || y > Height ? null : new PointInt32(Area.X + (int)Math.Round(x * Area.Width / (double)Width), Area.Y + (int)Math.Round(y * Area.Height / (double)Height));
}

internal static class Eyes
{
    private delegate bool Each(nint window, nint more);
    [StructLayout(LayoutKind.Sequential)] public struct Box { public int Left, Top, Right, Bottom; }

    [DllImport("user32.dll")] private static extern nint GetDC(nint window);
    [DllImport("user32.dll")] private static extern int ReleaseDC(nint window, nint dc);
    [DllImport("gdi32.dll")] private static extern nint CreateCompatibleDC(nint dc);
    [DllImport("gdi32.dll")] private static extern nint CreateCompatibleBitmap(nint dc, int w, int h);
    [DllImport("gdi32.dll")] private static extern nint SelectObject(nint dc, nint what);
    [DllImport("gdi32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool BitBlt(nint to, int x, int y, int w, int h, nint from, int fx, int fy, uint how);
    [DllImport("gdi32.dll")] private static extern int GetDIBits(nint dc, nint bitmap, uint first, uint lines, byte[] bits, int[] header, uint use);
    [DllImport("gdi32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool DeleteObject(nint what);
    [DllImport("gdi32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool DeleteDC(nint dc);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool PrintWindow(nint window, nint dc, uint how);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool EnumWindows(Each each, nint more);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool IsWindowVisible(nint window);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool IsIconic(nint window);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] public static extern bool GetWindowRect(nint window, out Box box);
    [DllImport("dwmapi.dll")] private static extern int DwmGetWindowAttribute(nint window, int what, out int value, int size);
    [DllImport("dwmapi.dll", EntryPoint = "DwmGetWindowAttribute")] private static extern int DwmGetBounds(nint window, int what, out Box value, int size);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool SetWindowDisplayAffinity(nint window, uint how);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool GetCursorPos(out PointInt32 at);

    private static int count;
    public static readonly HashSet<nint> Mine = [];

    public static List<nint> Windows(Func<nint, bool> which)
    {
        var all = new List<nint>();
        EnumWindows((w, _) => { if (IsWindowVisible(w) && !IsIconic(w) && (DwmGetWindowAttribute(w, 14, out var cloaked, 4) != 0 || cloaked == 0) && which(w)) all.Add(w); return true; }, 0);
        return all;
    }

    public static Box Bounds(nint w) => DwmGetBounds(w, 9, out var b, Marshal.SizeOf<Box>()) == 0 ? b : GetWindowRect(w, out b) ? b : default;

    [DllImport("user32.dll")] private static extern nint MonitorFromPoint(PointInt32 at, uint how);
    [DllImport("shcore.dll")] private static extern int GetDpiForMonitor(nint monitor, int kind, out uint x, out uint y);
    public static double Zoom(RectInt32 screen) => GetDpiForMonitor(MonitorFromPoint(new PointInt32(screen.X + screen.Width / 2, screen.Y + screen.Height / 2), 2), 0, out var x, out _) == 0 ? x / 96.0 : 1;
    public static RectInt32 Monitor(PointInt32 at) => Microsoft.UI.Windowing.DisplayArea.GetFromPoint(at, Microsoft.UI.Windowing.DisplayAreaFallback.Nearest).OuterBounds;

    public static async Task<Shot> Whole(RectInt32? circled = null)
    {
        GetCursorPos(out var at);
        if (circled is { } c) at = new PointInt32(c.X + c.Width / 2, c.Y + c.Height / 2);
        var screen = Monitor(at);
        var area = circled is { } part ? Within(part, screen) : screen;
        foreach (var w in Mine) SetWindowDisplayAffinity(w, 0x11);
        await Task.Delay(Mine.Count > 0 ? 60 : 0);
        try
        {
            var bits = await Task.Run(() => Drawn(area, (dc, x, y) => { var from = GetDC(0); BitBlt(dc, 0, 0, area.Width, area.Height, from, x, y, 0x00CC0020 | 0x40000000); _ = ReleaseDC(0, from); }, out _));
            return new(++count, await Jpeg(bits, area, out var wide, out var high), wide, high, screen, area, circled is not null);
        }
        finally { foreach (var w in Mine) SetWindowDisplayAffinity(w, 0); }
    }

    public static async Task<Shot> Only(Func<nint, bool> its, RectInt32? part = null, RectInt32? on = null)
    {
        var all = Windows(its);
        if (all.Count == 0) throw new SignInProblem("That app has no window open.");
        var largest = Bounds(all.MaxBy(w => { var b = Bounds(w); return (long)(b.Right - b.Left) * (b.Bottom - b.Top); }));
        var screen = on ?? Monitor(new PointInt32((largest.Left + largest.Right) / 2, (largest.Top + largest.Bottom) / 2));
        var area = part is { } p ? Within(p, screen) : screen;
        if (area.Width < 4 || area.Height < 4) throw new SignInProblem("That isn't a place on the screen.");
        all.Reverse();
        var bits = await Task.Run(() => Drawn(area, (dc, x, y) => { foreach (var w in all) Put(w, dc, x, y); }, out _));
        return new(++count, await Jpeg(bits, area, out var w1, out var h1), w1, h1, screen, area);
    }

    private static RectInt32 Within(RectInt32 a, RectInt32 b)
    {
        var (x, y) = (Math.Max(a.X, b.X), Math.Max(a.Y, b.Y));
        return new RectInt32(x, y, Math.Max(0, Math.Min(a.X + a.Width, b.X + b.Width) - x), Math.Max(0, Math.Min(a.Y + a.Height, b.Y + b.Height) - y));
    }

    private static void Put(nint window, nint to, int x, int y)
    {
        if (!GetWindowRect(window, out var box)) return;
        var (w, h) = (box.Right - box.Left, box.Bottom - box.Top);
        if (w <= 0 || h <= 0 || w > 20_000 || h > 20_000) return;
        var seen = Bounds(window);
        var screen = GetDC(0);
        var (dc, bitmap) = (CreateCompatibleDC(screen), CreateCompatibleBitmap(screen, w, h));
        var old = SelectObject(dc, bitmap);
        if (PrintWindow(window, dc, 2)) BitBlt(to, seen.Left - x, seen.Top - y, seen.Right - seen.Left, seen.Bottom - seen.Top, dc, seen.Left - box.Left, seen.Top - box.Top, 0x00CC0020);
        SelectObject(dc, old);
        DeleteObject(bitmap);
        DeleteDC(dc);
        _ = ReleaseDC(0, screen);
    }

    private static byte[] Drawn(RectInt32 area, Action<nint, int, int> draw, out bool ok)
    {
        var screen = GetDC(0);
        var (dc, bitmap) = (CreateCompatibleDC(screen), CreateCompatibleBitmap(screen, area.Width, area.Height));
        var old = SelectObject(dc, bitmap);
        draw(dc, area.X, area.Y);
        SelectObject(dc, old);
        var bits = new byte[area.Width * area.Height * 4];
        ok = GetDIBits(dc, bitmap, 0, (uint)area.Height, bits, [40, area.Width, -area.Height, 1 | 32 << 16, 0, 0, 0, 0, 0, 0], 0) > 0;
        DeleteObject(bitmap);
        DeleteDC(dc);
        _ = ReleaseDC(0, screen);
        return bits;
    }

    private static Task<string> Jpeg(byte[] bits, RectInt32 area, out int w, out int h)
    {
        var scale = Math.Min(1, 1568.0 / Math.Max(area.Width, area.Height));
        (w, h) = (Math.Max(1, (int)(area.Width * scale)), Math.Max(1, (int)(area.Height * scale)));
        return Made(bits, area, (uint)w, (uint)h);
    }

    private static async Task<string> Made(byte[] bits, RectInt32 area, uint w, uint h)
    {
        using var to = new InMemoryRandomAccessStream();
        var made = await BitmapEncoder.CreateAsync(BitmapEncoder.JpegEncoderId, to, new BitmapPropertySet { ["ImageQuality"] = new BitmapTypedValue(0.8, global::Windows.Foundation.PropertyType.Single) });
        made.SetPixelData(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore, (uint)area.Width, (uint)area.Height, 96, 96, bits);
        (made.BitmapTransform.ScaledWidth, made.BitmapTransform.ScaledHeight, made.BitmapTransform.InterpolationMode) = (w, h, BitmapInterpolationMode.Fant);
        await made.FlushAsync();
        to.Seek(0);
        using var all = new MemoryStream();
        await to.AsStreamForRead().CopyToAsync(all);
        return Convert.ToBase64String(all.ToArray());
    }
}
