using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.UI.Dispatching;
using Windows.Graphics;

namespace Eevee;

internal sealed class Orb
{
    private delegate nint Proc(nint window, uint message, nint a, nint b);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct Class { public uint Size, Style; public nint Proc; public int A, B; public nint Instance, Icon, Cursor, Brush; public string? Menu; public string Name; public nint Small; }
    [StructLayout(LayoutKind.Sequential)] private struct Message { public nint Window; public uint What; public nint A, B; public uint Time; public PointInt32 At; public uint More; }
    [StructLayout(LayoutKind.Sequential)] private struct Track { public uint Size, How; public nint Window; public uint Wait; }
    [StructLayout(LayoutKind.Sequential)] private struct Screen { public uint Size; public Eyes.Box All, Work; public uint Flags; }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern ushort RegisterClassExW(ref Class c);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern nint CreateWindowExW(uint ex, string name, string? title, uint style, int x, int y, int w, int h, nint parent, nint menu, nint instance, nint more);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool DestroyWindow(nint window);
    [DllImport("user32.dll")] private static extern nint DefWindowProcW(nint window, uint message, nint a, nint b);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool ShowWindow(nint window, int how);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool SetWindowPos(nint window, nint after, int x, int y, int w, int h, uint how);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)][return: MarshalAs(UnmanagedType.Bool)] private static extern bool SetWindowTextW(nint window, string text);
    [DllImport("user32.dll")] private static extern nint SetCapture(nint window);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool ReleaseCapture();
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool TrackMouseEvent(ref Track track);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool GetCursorPos(out PointInt32 at);
    [DllImport("user32.dll")] private static extern nint LoadCursorW(nint instance, nint name);
    [DllImport("user32.dll")] private static extern nint MonitorFromPoint(PointInt32 at, uint how);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool GetMonitorInfoW(nint monitor, ref Screen about);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool UpdateLayeredWindow(nint window, nint screen, ref PointInt32 to, ref SizeInt32 size, nint from, ref PointInt32 at, uint key, ref uint blend, uint how);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool PeekMessageW(out Message m, nint window, uint from, uint to, uint how);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool TranslateMessage(ref Message m);
    [DllImport("user32.dll")] private static extern nint DispatchMessageW(ref Message m);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool PostMessageW(nint window, uint message, nint a, nint b);
    [DllImport("user32.dll")] private static extern void PostQuitMessage(int code);
    [DllImport("user32.dll")] private static extern uint MsgWaitForMultipleObjectsEx(uint count, nint[] what, uint wait, uint wake, uint how);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern nint GetModuleHandleW(string? name);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern nint CreateWaitableTimerExW(nint rights, string? name, uint how, uint access);
    [DllImport("kernel32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool SetWaitableTimer(nint timer, ref long due, int again, nint then, nint more, [MarshalAs(UnmanagedType.Bool)] bool wakes);
    [DllImport("kernel32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool CloseHandle(nint what);
    [DllImport("gdi32.dll")] private static extern nint CreateCompatibleDC(nint dc);
    [DllImport("gdi32.dll")] private static extern nint CreateDIBSection(nint dc, int[] about, uint how, out nint bits, nint section, uint offset);
    [DllImport("gdi32.dll")] private static extern nint SelectObject(nint dc, nint thing);
    [DllImport("gdi32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool DeleteObject(nint thing);
    [DllImport("gdi32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool DeleteDC(nint dc);
    [DllImport("UIAutomationCore.dll")] private static extern nint UiaReturnRawElementProvider(nint window, nint a, nint b, [MarshalAs(UnmanagedType.Interface)] IRawElementProviderSimple? provider);
    [DllImport("UIAutomationCore.dll")] private static extern int UiaHostProviderFromHwnd(nint window, [MarshalAs(UnmanagedType.Interface)] out IRawElementProviderSimple provider);

    private sealed record Wish(bool Shown, PointInt32 At, double Scale, Phase Phase, Feeling? Feels, Shape Shape, int Colour, string Name);

    public const double Body = 76, Room = 96;
    private const uint Wished = 0x8001, Ends = 0x8002;
    private const string Kind = "EeveeOrb";
    private static readonly Proc Shared = Heard;
    private static readonly Dictionary<nint, Orb> Living = [];
    private readonly DispatcherQueue main;
    private readonly Lock door = new();
    private readonly ManualResetEventSlim made = new();
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly Mover mover = new();
    private Wish wish, now = new(false, default, 0, Phase.Asleep, null, Shape.Flower, 0, "");
    private volatile bool fails;
    private nint window, timer, dc, map, bits, before;
    private (double X, double Y)[] outline = [];
    private Pane? pane;
    private (Pose, Shape, int, int)? drawn;
    private PointInt32? pressed;
    private PointInt32 held, place;
    private bool moved, over, visible, ticks;
    private int telling;

    public event Action? Pressed, Dropped, Redo, Failed;
    public event Action<PointInt32>? Dragged;
    public event Action<bool>? Hovered;
    public nint Handle => window;
    public bool Works => window != 0 && !fails;

    public Orb(DispatcherQueue main)
    {
        this.main = main;
        wish = now with { Shape = Eevee.Body.Shape, Colour = Eevee.Body.Colour, Name = "Talk to Eevee", Scale = 1 };
        var life = new Thread(Live) { IsBackground = true, Name = "Eevee’s character" };
        life.SetApartmentState(ApartmentState.STA);
        life.Start();
        made.Wait(TimeSpan.FromSeconds(3));
        Eevee.Body.Changed += Dress;
    }

    private void Want(Func<Wish, Wish> change)
    {
        lock (door) { var next = change(wish); if (next == wish) return; wish = next; }
        if (window != 0) PostMessageW(window, Wished, 0, 0);
    }

    private void Dress() => Want(w => w with { Shape = Eevee.Body.Shape, Colour = Eevee.Body.Colour });
    public void Be(Phase phase, Feeling? feels, string name) => Want(w => w with { Phase = phase, Feels = feels, Name = name });
    public void At(PointInt32 middle, double scale) => Want(w => w with { At = middle, Scale = scale });
    public void Show(bool on) => Want(w => w with { Shown = on });
    public void Quit() { Eevee.Body.Changed -= Dress; if (window != 0) PostMessageW(window, Ends, 0, 0); }

    private void Tell(Action? what) { if (what is not null) main.TryEnqueue(() => what()); }

    private void Live()
    {
        try
        {
            var c = new Class { Size = (uint)Marshal.SizeOf<Class>(), Proc = Marshal.GetFunctionPointerForDelegate(Shared), Instance = GetModuleHandleW(null), Cursor = LoadCursorW(0, 32512), Name = Kind };
            RegisterClassExW(ref c);
            window = CreateWindowExW(0x00080000 | 0x00000008 | 0x00000080 | 0x08000000, Kind, "Talk to Eevee", 0x80000000, 0, 0, 0, 0, 0, 0, GetModuleHandleW(null), 0);
            if (window == 0) return;
            lock (Living) Living[window] = this;
            timer = CreateWaitableTimerExW(0, null, 2, 0x1F0003);
            dc = CreateCompatibleDC(0);
        }
        finally { made.Set(); }
        nint[] waits = [timer];
        while (true)
        {
            var rings = MsgWaitForMultipleObjectsEx(ticks && timer != 0 ? 1u : 0, waits, ticks && timer == 0 ? pause : uint.MaxValue, 0x04FF, 4);
            if (ticks && (timer != 0 ? rings == 0 : rings == 258)) Step();
            while (PeekMessageW(out var m, 0, 0, 0, 1))
            {
                if (m.What == 0x0012) { End(); return; }
                TranslateMessage(ref m);
                DispatchMessageW(ref m);
            }
        }
    }

    private uint pause;

    private void End()
    {
        if (map != 0) { SelectObject(dc, before); DeleteObject(map); }
        if (dc != 0) DeleteDC(dc);
        if (timer != 0) CloseHandle(timer);
    }

    private void Next(int wait)
    {
        ticks = wait > 0;
        if (!ticks) return;
        pause = (uint)wait;
        var due = -10_000L * wait;
        if (timer != 0) SetWaitableTimer(timer, ref due, 0, 0, 0, false);
    }

    private void Take()
    {
        Wish next;
        lock (door) next = wish;
        var was = now;
        if (next == was) return;
        now = next;
        if (was.Shape != next.Shape || outline.Length == 0) outline = Figure.Outline(next.Shape);
        if (was.Name != next.Name) SetWindowTextW(window, next.Name);
        if (!next.Shown)
        {
            if (!visible) return;
            (visible, ticks, over, pressed) = (false, false, false, null);
            ShowWindow(window, 0);
            Tell(() => Hovered?.Invoke(false));
            return;
        }
        if (!visible) drawn = null;
        if (pressed is null || !moved) Move(next.At);
        Step();
        if (visible || fails) return;
        visible = true;
        SetWindowPos(window, -1, 0, 0, 0, 0, 0x1 | 0x2 | 0x10);
        ShowWindow(window, 8);
    }

    private void Move(PointInt32 middle)
    {
        var size = Side;
        var to = new PointInt32(middle.X - size / 2, middle.Y - size / 2);
        if (to.X == place.X && to.Y == place.Y) return;
        place = to;
        if (visible) SetWindowPos(window, 0, to.X, to.Y, 0, 0, 0x1 | 0x4 | 0x10);
    }

    private int Side => (int)Math.Ceiling(Room * now.Scale / 2) * 2;

    private void Step()
    {
        if (!now.Shown) { ticks = false; return; }
        var (time, turns) = (clock.Elapsed.TotalSeconds, Figure.Turns(now.Shape));
        mover.Be(now.Phase, now.Feels, time);
        var (pose, wait) = Flower.Still ? (Mover.Still(now.Phase, now.Feels), 0) : mover.Step(time, turns);
        if (!turns) pose = pose with { Turn = 0 };
        pose = pose with { Think = Math.Round(pose.Think, 2), X = Math.Round(pose.X, 3), Y = Math.Round(pose.Y, 3), Tilt = Math.Round(pose.Tilt, 1), Turn = Math.Round(pose.Turn, 1) };
        Draw(pose);
        Next(fails ? 0 : wait);
    }

    private void Draw(Pose pose)
    {
        var size = Side;
        if (drawn == (pose, now.Shape, now.Colour, size)) return;
        if (pane?.Size != size && !Canvas(size)) { Fail(); return; }
        pane!.Draw(outline, pose, Eevee.Body.Colours[now.Colour].Of, now.Colour == 0 ? 0xFFF7F3F0 : 0xFF000000);
        unsafe { fixed (uint* from = pane.Bits) Buffer.MemoryCopy(from, (void*)bits, size * size * 4L, size * size * 4L); }
        var (to, whole, zero, blend) = (place, new SizeInt32(size, size), new PointInt32(0, 0), 255u << 16 | 1u << 24);
        if (!UpdateLayeredWindow(window, 0, ref to, ref whole, dc, ref zero, 0, ref blend, 2)) { Fail(); return; }
        drawn = (pose, now.Shape, now.Colour, size);
    }

    private bool Canvas(int size)
    {
        if (map != 0) { SelectObject(dc, before); DeleteObject(map); map = 0; }
        map = CreateDIBSection(dc, [40, size, -size, 1 | 32 << 16, 0, 0, 0, 0, 0, 0], 0, out bits, 0, 0);
        if (map == 0 || bits == 0) return false;
        before = SelectObject(dc, map);
        pane = new Pane(size, Body * now.Scale);
        return true;
    }

    private void Fail()
    {
        if (fails) return;
        fails = true;
        ShowWindow(window, 0);
        Tell(() => Failed?.Invoke());
    }

    private void Drag()
    {
        if (pressed is not { } from || !GetCursorPos(out var at)) return;
        if (!moved && Math.Abs(at.X - from.X) + Math.Abs(at.Y - from.Y) < 6 * now.Scale) return;
        moved = true;
        var about = new Screen { Size = (uint)Marshal.SizeOf<Screen>() };
        if (GetMonitorInfoW(MonitorFromPoint(at, 2), ref about))
        {
            var half = (int)(58 * now.Scale);
            Move(new PointInt32(Math.Clamp(at.X, about.Work.Left + half, Math.Max(about.Work.Left + half, about.Work.Right - half)), Math.Clamp(at.Y, about.Work.Top + half, Math.Max(about.Work.Top + half, about.Work.Bottom - half))));
        }
        lock (door) held = at;
        if (Interlocked.Exchange(ref telling, 1) == 0) Tell(() => { Interlocked.Exchange(ref telling, 0); PointInt32 to; lock (door) to = held; Dragged?.Invoke(to); });
    }

    private static nint Heard(nint w, uint message, nint a, nint b)
    {
        Orb? it;
        lock (Living) Living.TryGetValue(w, out it);
        return it is null ? DefWindowProcW(w, message, a, b) : it.Hear(w, message, a, b);
    }

    private nint Hear(nint w, uint message, nint a, nint b)
    {
        switch (message)
        {
            case Wished: Take(); return 0;
            case Ends: DestroyWindow(w); return 0;
            case 0x0002:
                UiaReturnRawElementProvider(w, 0, 0, null);
                lock (Living) Living.Remove(w);
                window = 0;
                PostQuitMessage(0);
                return 0;
            case 0x003D when (int)b == -25: return UiaReturnRawElementProvider(w, a, b, face ??= new Door(this));
            case 0x0021: return 3;
            case 0x02E0 or 0x007E: drawn = null; if (visible) Step(); Tell(() => Redo?.Invoke()); return 0;
            case 0x0201:
                if (!GetCursorPos(out var at)) return 0;
                (pressed, moved) = (at, false);
                SetCapture(w);
                return 0;
            case 0x0200:
                if (!over)
                {
                    var track = new Track { Size = (uint)Marshal.SizeOf<Track>(), How = 2, Window = w };
                    over = TrackMouseEvent(ref track);
                    Tell(() => Hovered?.Invoke(true));
                }
                Drag();
                return 0;
            case 0x02A3: over = false; Tell(() => Hovered?.Invoke(false)); return 0;
            case 0x0202 when pressed is not null:
                var far = moved;
                pressed = null;
                ReleaseCapture();
                Tell(() => { if (far) Dropped?.Invoke(); else Pressed?.Invoke(); });
                return 0;
            case 0x0215 when pressed is not null: pressed = null; if (moved) Tell(() => Dropped?.Invoke()); return 0;
            default: return DefWindowProcW(w, message, a, b);
        }
    }

    private Door? face;

    [ComImport, Guid("d6dd68d1-86fd-4332-8666-9abedea2d24c"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IRawElementProviderSimple
    {
        int ProviderOptions { get; }
        [return: MarshalAs(UnmanagedType.IUnknown)] object? GetPatternProvider(int pattern);
        [return: MarshalAs(UnmanagedType.Struct)] object? GetPropertyValue(int property);
        IRawElementProviderSimple? HostRawElementProvider { get; }
    }

    [ComImport, Guid("54fcb24b-e18e-47a2-b4d3-eccbe77599a2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IInvokeProvider { void Invoke(); }

    [ComVisible(true), ClassInterface(ClassInterfaceType.None)]
    internal sealed class Door(Orb orb) : IRawElementProviderSimple, IInvokeProvider
    {
        public int ProviderOptions => 0x22;
        public object? GetPatternProvider(int pattern) => pattern == 10000 ? this : null;
        public object? GetPropertyValue(int property) => property switch { 30003 => 50000, 30005 => orb.now.Name, 30009 => false, 30011 => "Eevee", 30016 or 30017 => true, _ => null };
        public IRawElementProviderSimple? HostRawElementProvider => UiaHostProviderFromHwnd(orb.window, out var host) == 0 ? host : null;
        public void Invoke() => orb.Tell(() => orb.Pressed?.Invoke());
    }
}
