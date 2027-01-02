using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.UI.Xaml;
using Windows.Graphics;

namespace Eevee;

internal sealed record Lesson(int Step, string Text, bool Finished, bool Looking = false);

internal sealed class Board
{
    private delegate nint Proc(nint window, uint message, nint a, nint b);
    private delegate nint Hook(int code, nint what, nint data);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct Class { public uint Size, Style; public nint Proc; public int A, B; public nint Instance, Icon, Cursor, Brush; public string? Menu; public string Name; public nint Small; }
    [StructLayout(LayoutKind.Sequential)] private struct Box { public int Left, Top, Right, Bottom; }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern ushort RegisterClassExW(ref Class c);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern nint CreateWindowExW(uint ex, string name, string? title, uint style, int x, int y, int w, int h, nint parent, nint menu, nint instance, nint more);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool DestroyWindow(nint window);
    [DllImport("user32.dll")] private static extern nint DefWindowProcW(nint window, uint message, nint a, nint b);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool ShowWindow(nint window, int how);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool IsWindowVisible(nint window);
    [DllImport("user32.dll")] private static extern nint SetCapture(nint window);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool ReleaseCapture();
    [DllImport("user32.dll")] private static extern nint LoadCursorW(nint instance, nint name);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool UpdateLayeredWindow(nint window, nint screen, ref PointInt32 to, ref SizeInt32 size, nint from, ref PointInt32 at, uint key, ref uint blend, uint how);
    [DllImport("user32.dll")] private static extern nint GetDC(nint window);
    [DllImport("user32.dll")] private static extern int ReleaseDC(nint window, nint dc);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool GetCursorPos(out PointInt32 at);
    [DllImport("user32.dll")] private static extern nint SetWindowsHookExW(int which, Hook hook, nint module, uint thread);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool UnhookWindowsHookEx(nint hook);
    [DllImport("user32.dll")] private static extern nint CallNextHookEx(nint hook, int code, nint what, nint data);
    [DllImport("user32.dll")] private static extern nint WindowFromPoint(PointInt32 at);
    [DllImport("user32.dll")] private static extern nint GetAncestor(nint window, uint which);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int DrawTextW(nint dc, string text, int length, ref Box box, uint how);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern nint GetModuleHandleW(string? name);
    [DllImport("gdi32.dll")] private static extern nint CreateCompatibleDC(nint dc);
    [DllImport("gdi32.dll")] private static extern nint CreateDIBSection(nint dc, int[] about, uint how, out nint bits, nint section, uint offset);
    [DllImport("gdi32.dll")] private static extern nint SelectObject(nint dc, nint thing);
    [DllImport("gdi32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool DeleteObject(nint thing);
    [DllImport("gdi32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool DeleteDC(nint dc);
    [DllImport("gdi32.dll")] private static extern uint SetTextColor(nint dc, uint colour);
    [DllImport("gdi32.dll")] private static extern int SetBkMode(nint dc, int mode);
    [DllImport("gdi32.dll", CharSet = CharSet.Unicode)] private static extern nint CreateFontW(int high, int wide, int a, int b, int weight, uint italic, uint under, uint strike, uint set, uint o, uint clip, uint quality, uint pitch, string face);

    private const uint Lavender = 0xFFCDB4F2, Dark = 0xFF1A1326, Halo = 0x8C14111A;
    private static readonly Proc Shared = Heard;
    private static Board? only;
    private readonly Assistant it;
    private readonly Tray tray;
    private readonly DispatcherTimer beat = new() { Interval = TimeSpan.FromMilliseconds(16) };
    private nint window, hook;
    private Hook? hears;
    private IReadOnlyList<Mark> marks = [];
    private RectInt32 place;
    private double scale = 1;
    private readonly Stopwatch clock = new();
    private double leaves = double.MaxValue;
    private bool drawing, pressed;
    private readonly List<(double X, double Y)> ink = [];
    private Canvas? slate;

    public event Action? Changed;
    public Lesson? Lesson { get; private set; }
    public RectInt32? Circled { get; private set; }

    public Board(Assistant it, Tray tray)
    {
        (this.it, this.tray, only) = (it, tray, this);
        var c = new Class { Size = (uint)Marshal.SizeOf<Class>(), Proc = Marshal.GetFunctionPointerForDelegate(Shared), Instance = GetModuleHandleW(null), Cursor = LoadCursorW(0, 32515), Name = "EeveeBoard" };
        RegisterClassExW(ref c);
        beat.Tick += (_, _) => Beat();
        it.Changed += p => { if (p.HasFlag(Part.Voice) && !it.Talking && Circled is not null && !drawing) { Circled = null; Wipe(); } };
    }

    private void Open(RectInt32 at, bool through)
    {
        Close();
        place = at;
        window = CreateWindowExW(0x00080000 | 0x00000008 | 0x00000080 | 0x08000000 | (through ? 0x20u : 0), "EeveeBoard", "Eevee’s marks", 0x80000000, at.X, at.Y, at.Width, at.Height, 0, 0, GetModuleHandleW(null), 0);
        if (window == 0) return;
        Eyes.Mine.Add(window);
        ShowWindow(window, 8);
    }

    private void Close()
    {
        beat.Stop();
        if (window == 0) return;
        Eyes.Mine.Remove(window);
        DestroyWindow(window);
        window = 0;
        slate = null;
    }

    public async Task<int> Show(IReadOnlyList<Mark> all, double zoom, Lesson? lesson = null)
    {
        if (drawing) return 0;
        (Lesson, scale) = (lesson, zoom);
        Changed?.Invoke();
        if (all.Count == 0) { Close(); marks = []; Leave(); return 0; }
        marks = all;
        var screen = Eyes.Monitor(new PointInt32((int)((all[0].X1 + all[0].X2) / 2 * zoom), (int)((all[0].Y1 + all[0].Y2) / 2 * zoom)));
        var (l, t, r, b) = (int.MaxValue, int.MaxValue, int.MinValue, int.MinValue);
        foreach (var m in all)
        {
            foreach (var (x, y) in m.Strokes().SelectMany(s => s)) (l, t, r, b) = (Math.Min(l, (int)(x * zoom)), Math.Min(t, (int)(y * zoom)), Math.Max(r, (int)(x * zoom)), Math.Max(b, (int)(y * zoom)));
        }
        var edge = (int)(70 * zoom);
        (l, t, r, b) = (Math.Max(screen.X, l - edge), Math.Max(screen.Y, t - edge), Math.Min(screen.X + screen.Width, r + edge + (int)(360 * zoom)), Math.Min(screen.Y + screen.Height, b + edge));
        if (r - l < 8 || b - t < 8) return 0;
        Open(new RectInt32(l, t, r - l, b - t), true);
        if (window == 0) return 0;
        slate = new Canvas(place.Width, place.Height);
        clock.Restart();
        (leaves, settled) = (double.MaxValue, false);
        Watch();
        Beat();
        beat.Start();
        Leave();
        await Task.Delay(200);
        return window != 0 && IsWindowVisible(window) ? all.Count : 0;
    }

    private void Leave() { if (Lesson is null) leaves = 30; else if (Lesson.Finished) { leaves = 5; clock.Restart(); if (!beat.IsEnabled) beat.Start(); } }

    private void Beat()
    {
        var t = clock.Elapsed.TotalSeconds;
        if (t > leaves + 0.3) { if (it.Phase == Phase.Speaking) { leaves = t + 1.5; return; } Lesson = null; Wipe(); return; }
        if (slate is null || window == 0) return;
        var whole = marks.Count * 0.28 + 0.1;
        if (t < whole || !settled) { settled = t >= whole; Draw(t); }
        Lay(slate, t > leaves ? Math.Max(0, 1 - (t - leaves) / 0.3) : 1);
        if (t >= whole && t < leaves) beat.Interval = TimeSpan.FromMilliseconds(200); else beat.Interval = TimeSpan.FromMilliseconds(16);
    }

    private bool settled;

    private void Draw(double t)
    {
        slate!.Clear();
        for (var i = 0; i < marks.Count; i++)
        {
            var share = Math.Clamp((t - i * 0.28) / 0.28, 0, 1);
            if (share <= 0) continue;
            var m = marks[i];
            foreach (var s in m.Strokes())
            {
                var line = Canvas.Part([.. s.Select(p => (p.X * scale - place.X, p.Y * scale - place.Y))], share);
                slate.Stroke(line, 7 * scale, Halo);
                slate.Stroke(line, 4 * scale, Lavender);
            }
            if (share < 1) continue;
            var (x, y) = (m.Left * scale - place.X, (m.Top + m.High) * scale - place.Y + 14 * scale);
            if (m.Number > 0) { var side = 26 * scale; slate.Pill(x - side / 2, m.Top * scale - place.Y - side / 2, side, side, side / 2, Lavender); Text(m.Number.ToString(System.Globalization.CultureInfo.InvariantCulture), x - side / 2, m.Top * scale - place.Y - side / 2, side, side, true); }
            if (m.Label.Length == 0) continue;
            var (w, h) = (Measure(m.Label) + 22 * scale, 30 * scale);
            if (y + h > slate.High) y = Math.Max(0, m.Top * scale - place.Y - 14 * scale - h);
            x = Math.Clamp(x, 0, Math.Max(0, slate.Wide - w));
            slate.Pill(x, y, w, h, h / 2, Lavender);
            Text(m.Label, x, y, w, h, true);
        }
    }

    private nint Font() => CreateFontW(-(int)Math.Round(14 * scale), 0, 0, 0, 600, 0, 0, 0, 1, 0, 0, 4, 0, "Segoe UI Variable Text");

    private double Measure(string text)
    {
        var dc = CreateCompatibleDC(0);
        var font = Font();
        var old = SelectObject(dc, font);
        var box = new Box();
        _ = DrawTextW(dc, text, text.Length, ref box, 0x400 | 0x20 | 0x800);
        SelectObject(dc, old);
        DeleteObject(font);
        DeleteDC(dc);
        return box.Right - box.Left;
    }

    private void Text(string text, double l, double t, double w, double h, bool middle)
    {
        var (x, y, wide, high) = ((int)l, (int)t, (int)Math.Ceiling(w), (int)Math.Ceiling(h));
        var dc = CreateCompatibleDC(0);
        var map = CreateDIBSection(dc, [40, wide, -high, 1 | 32 << 16, 0, 0, 0, 0, 0, 0], 0, out var bits, 0, 0);
        var (font, old) = (Font(), SelectObject(dc, map));
        var was = SelectObject(dc, font);
        _ = SetBkMode(dc, 1);
        _ = SetTextColor(dc, 0xFFFFFF);
        var box = new Box { Right = wide, Bottom = high };
        _ = DrawTextW(dc, text, text.Length, ref box, 0x20 | 0x4 | 0x800 | 0x8000 | (middle ? 1u : 0));
        var ink = new byte[wide * high * 4];
        Marshal.Copy(bits, ink, 0, ink.Length);
        for (var j = 0; j < high; j++)
            for (var i = 0; i < wide; i++)
            {
                var (px, py, cover) = (x + i, y + j, ink[(j * wide + i) * 4 + 1] / 255.0);
                if (cover > 0 && px >= 0 && py >= 0 && px < slate!.Wide && py < slate.High) slate.Dot(px, py, cover, Dark);
            }
        SelectObject(dc, was);
        SelectObject(dc, old);
        DeleteObject(font);
        DeleteObject(map);
        DeleteDC(dc);
    }

    private void Lay(Canvas from, double alpha)
    {
        if (window == 0) return;
        var screen = GetDC(0);
        var dc = CreateCompatibleDC(screen);
        var map = CreateDIBSection(dc, [40, from.Wide, -from.High, 1 | 32 << 16, 0, 0, 0, 0, 0, 0], 0, out var bits, 0, 0);
        if (map != 0)
        {
            Marshal.Copy(from.Bits, 0, bits, from.Bits.Length);
            var old = SelectObject(dc, map);
            var (to, size, zero, blend) = (new PointInt32(place.X, place.Y), new SizeInt32(from.Wide, from.High), new PointInt32(0, 0), (uint)Math.Round(alpha * 255) << 16 | 1u << 24);
            UpdateLayeredWindow(window, screen, ref to, ref size, dc, ref zero, 0, ref blend, 2);
            SelectObject(dc, old);
            DeleteObject(map);
        }
        DeleteDC(dc);
        _ = ReleaseDC(0, screen);
    }

    private void Watch()
    {
        if (hook != 0) return;
        hears = (code, what, data) =>
        {
            if (code >= 0 && what == 0x0202 && !drawing && GetCursorPos(out var at) && !Eyes.Mine.Contains(GetAncestor(WindowFromPoint(at), 2)))
            {
                if (Lesson is not null) Next(); else if (marks.Count > 0 && clock.Elapsed.TotalSeconds is > 4 and var t) leaves = Math.Min(leaves, t + 0.4);
            }
            return CallNextHookEx(0, code, what, data);
        };
        hook = SetWindowsHookExW(14, hears, GetModuleHandleW(null), 0);
    }

    public void Next()
    {
        if (Lesson is not { Finished: false, Looking: false } now) return;
        Lesson = now with { Looking = true };
        marks = [];
        Close();
        Changed?.Invoke();
        it.Signal("lesson_did");
    }

    public void Stop() { if (Lesson is { Finished: false }) it.Signal("lesson_stop"); Lesson = null; Wipe(); }
    public void Over() { if (Lesson is { Finished: false }) { Lesson = null; Wipe(); } }

    private void Wipe()
    {
        marks = [];
        Lesson = null;
        Close();
        if (hook != 0) UnhookWindowsHookEx(hook);
        hook = 0;
        Changed?.Invoke();
    }

    public void Shortcut(Prefs prefs)
    {
        var wanted = prefs.Text("circleKeys", Tray.Circling[0].Name);
        if (wanted.Length == 0) { tray.NoKey(6); return; }
        if (tray.Key(6, Tray.Circling, wanted, Begin) is { } got && got.Name != wanted && prefs.Has("circleKeys")) it.Report($"Another app uses {wanted}, so it’s {got.Name} now.");
    }

    public void Begin() { if (it.Setup == Setup.Ready) Ink(); }

    public void Ink()
    {
        if (drawing) { NoInk(); return; }
        Stop();
        GetCursorPos(out var at);
        var screen = Eyes.Monitor(at);
        scale = Eyes.Zoom(screen);
        (drawing, pressed, Circled) = (true, false, null);
        ink.Clear();
        Open(screen, false);
        if (window == 0) { drawing = false; return; }
        slate = new Canvas(screen.Width, screen.Height);
        slate.Clear(40);
        Lay(slate, 1);
        tray.Key(5, 0, 0x1B, NoInk);
    }

    private void NoInk() { drawing = false; tray.NoKey(5); Close(); }

    private void Inked()
    {
        var found = Mark.Area([.. ink.Select(p => (p.X / scale, p.Y / scale))], place.Width / scale, place.Height / scale);
        var at = place;
        NoInk();
        if (found is not { } a) return;
        Circled = new RectInt32(at.X + (int)(a.X * scale), at.Y + (int)(a.Y * scale), (int)(a.W * scale), (int)(a.H * scale));
        it.Signal("circled");
        if (!it.Talking) it.Speak(Call.No);
    }

    private static nint Heard(nint w, uint message, nint a, nint b)
    {
        if (only is not { drawing: true } it || w != it.window) return DefWindowProcW(w, message, a, b);
        var (x, y) = ((short)(b & 0xFFFF), (short)(b >> 16 & 0xFFFF));
        switch (message)
        {
            case 0x0201: it.pressed = true; SetCapture(w); it.ink.Add((x, y)); return 0;
            case 0x0200 when it.pressed:
                it.ink.Add((x, y));
                it.slate!.Stroke([it.ink[^2], it.ink[^1]], 5 * it.scale, Lavender);
                it.Lay(it.slate, 1);
                return 0;
            case 0x0202 when it.pressed: it.pressed = false; ReleaseCapture(); it.Inked(); return 0;
            default: return DefWindowProcW(w, message, a, b);
        }
    }

    public void Quit() => Wipe();
}
