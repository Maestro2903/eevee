using System.Runtime.InteropServices;
using System.Text;

namespace Eevee;

internal sealed class Tray : IDisposable
{
    private delegate nint Proc(nint window, uint message, nint a, nint b);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct Class { public uint Size, Style; public nint Proc; public int A, B; public nint Instance, Icon, Cursor, Brush; public string? Menu; public string Name; public nint Small; }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct Data
    {
        public uint Size; public nint Window; public uint Id, Flags, Callback; public nint Icon;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Tip;
        public uint State, Mask;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string Info;
        public uint Version;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string Title;
        public uint InfoFlags; public Guid Item; public nint Balloon;
    }

    [StructLayout(LayoutKind.Sequential)] private struct Spot { public int X, Y; }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern ushort RegisterClassExW(ref Class c);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern nint CreateWindowExW(uint ex, string name, string? title, uint style, int x, int y, int w, int h, nint parent, nint menu, nint instance, nint more);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool DestroyWindow(nint window);
    [DllImport("user32.dll")] private static extern nint DefWindowProcW(nint window, uint message, nint a, nint b);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern uint RegisterWindowMessageW(string name);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool RegisterHotKey(nint window, int id, uint with, uint key);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool UnregisterHotKey(nint window, int id);
    [DllImport("user32.dll")] private static extern nint CreatePopupMenu();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)][return: MarshalAs(UnmanagedType.Bool)] private static extern bool AppendMenuW(nint menu, uint flags, nuint id, string? text);
    [DllImport("user32.dll")] private static extern int TrackPopupMenuEx(nint menu, uint flags, int x, int y, nint window, nint more);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool DestroyMenu(nint menu);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool GetCursorPos(out Spot at);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool SetForegroundWindow(nint window);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern nint LoadImageW(nint instance, string name, uint type, int w, int h, uint flags);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool DestroyIcon(nint icon);
    [DllImport("user32.dll")] private static extern int GetSystemMetrics(int which);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)][return: MarshalAs(UnmanagedType.Bool)] private static extern bool Shell_NotifyIconW(uint what, ref Data data);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern nint GetModuleHandleW(string? name);

    private const uint Callback = 0x8001;
    private readonly Proc proc;
    private readonly nint window, icon;
    private readonly uint again;
    private readonly Func<IReadOnlyList<(string Name, bool On, Action Act)?>> menu;
    private readonly Action open;
    private readonly Dictionary<int, Action> keys = [];
    private string tip = "Eevee";

    public Tray(Action open, Func<IReadOnlyList<(string Name, bool On, Action Act)?>> menu)
    {
        (this.open, this.menu, proc) = (open, menu, Heard);
        var name = "Eevee.Tray." + Environment.ProcessId;
        var c = new Class { Size = (uint)Marshal.SizeOf<Class>(), Proc = Marshal.GetFunctionPointerForDelegate(proc), Instance = GetModuleHandleW(null), Name = name };
        RegisterClassExW(ref c);
        window = CreateWindowExW(0, name, null, 0, 0, 0, 0, 0, 0, 0, c.Instance, 0);
        icon = LoadImageW(0, Path.Combine(AppContext.BaseDirectory, "Eevee.ico"), 1, GetSystemMetrics(49), GetSystemMetrics(50), 0x10);
        again = RegisterWindowMessageW("TaskbarCreated");
        Put(0);
    }

    public void Tell(string title, string text)
    {
        var d = new Data { Size = (uint)Marshal.SizeOf<Data>(), Window = window, Id = 1, Flags = 0x10, Callback = Callback, Icon = icon, Tip = tip, Title = Short(title, 60), Info = Short(text, 250), InfoFlags = 4 | 0x20, Balloon = icon };
        Shell_NotifyIconW(1, ref d);
    }

    private static string Short(string text, int most) => text.Length <= most ? text : text[..(char.IsHighSurrogate(text[most - 2]) ? most - 2 : most - 1)] + "…";

    private void Put(uint what)
    {
        var d = new Data { Size = (uint)Marshal.SizeOf<Data>(), Window = window, Id = 1, Flags = 1 | 2 | 4 | 0x80, Callback = Callback, Icon = icon, Tip = tip, Info = "", Title = "", Version = 4 };
        Shell_NotifyIconW(what, ref d);
        if (what == 0) Shell_NotifyIconW(4, ref d);
    }

    public event Action<bool>? Slept;
    public void Tip(string now) { if (now == tip) return; tip = now; Put(1); }

    public static readonly IReadOnlyList<(string Name, uint With, uint Key)> Shortcuts = [("Ctrl + Alt + Space", 3, 0x20), ("Win + Alt + E", 9, 0x45), ("Ctrl + Shift + Space", 6, 0x20), ("Win + Shift + E", 12, 0x45)];

    public static readonly IReadOnlyList<(string Name, uint With, uint Key)> Circling = [("Ctrl + Alt + D", 3, 0x44), ("Win + Alt + D", 9, 0x44), ("Ctrl + Alt + C", 3, 0x43), ("Ctrl + Shift + F7", 6, 0x76)];
    public static readonly IReadOnlyList<(string Name, uint With, uint Key)> Writing = [("Ctrl + Alt + W", 3, 0x57), ("Win + Alt + W", 9, 0x57), ("Ctrl + Alt + Y", 3, 0x59), ("Ctrl + Shift + F9", 6, 0x78)];
    public static readonly IReadOnlyList<(string Name, uint With, uint Key)> Selecting = [("Ctrl + Alt + S", 3, 0x53), ("Win + Alt + S", 9, 0x53), ("Ctrl + Alt + X", 3, 0x58), ("Ctrl + Shift + F8", 6, 0x77)];

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int ToUnicodeEx(uint key, uint scan, byte[] state, StringBuilder to, int most, uint how, nint layout);
    [DllImport("user32.dll")] private static extern nint GetKeyboardLayout(uint thread);

    private static bool Types(uint with, uint key)
    {
        if (with != 3) return false;
        var state = new byte[256];
        (state[0x11], state[0x12]) = (0x80, 0x80);
        return ToUnicodeEx(key, 0, state, new StringBuilder(8), 8, 4, GetKeyboardLayout(0)) != 0 && key != 0x20;
    }

    public bool Key(int id, uint with, uint key, Action act)
    {
        NoKey(id);
        if (!RegisterHotKey(window, id, with | 0x4000, key)) return false;
        keys[id] = act;
        return true;
    }

    public (string Name, uint Key)? Key(int id, IReadOnlyList<(string Name, uint With, uint Key)> from, string wanted, Action act)
    {
        foreach (var (name, with, key) in from.OrderByDescending(s => s.Name == wanted))
            if ((name == wanted || !Types(with, key)) && Key(id, with, key, act)) return (name, key);
        return null;
    }

    public string? Key(int id, string wanted, Action act)
    {
        if (keys.Remove(id)) UnregisterHotKey(window, id);
        foreach (var (name, with, key) in Shortcuts.OrderByDescending(s => s.Name == wanted))
            if (RegisterHotKey(window, id, with | 0x4000, key)) { keys[id] = act; return name; }
        return null;
    }

    public void NoKey(int id) { if (keys.Remove(id)) UnregisterHotKey(window, id); }

    private nint Heard(nint w, uint message, nint a, nint b)
    {
        if (message == again && again != 0) Put(0);
        else if (message == 0x0312 && keys.TryGetValue((int)a, out var act)) act();
        else if (message == 0x0218) { if (a == 4) Slept?.Invoke(true); else if (a is 7 or 0x12) Slept?.Invoke(false); return 1; }
        else if (message == 0x0016 && a != 0) Lid.Back();
        else if (message == Callback) switch ((uint)(b & 0xFFFF)) { case 0x0400 or 0x0401 or 0x0405: open(); break; case 0x007B: Menu(); break; }
        else return DefWindowProcW(w, message, a, b);
        return 0;
    }

    private void Menu()
    {
        var all = menu();
        var made = CreatePopupMenu();
        for (var i = 0; i < all.Count; i++) if (all[i] is { } item) AppendMenuW(made, item.On ? 8u : 0u, (nuint)(i + 1), item.Name.Replace("&", "&&")); else AppendMenuW(made, 0x800, 0, null);
        GetCursorPos(out var at);
        SetForegroundWindow(window);
        var picked = TrackPopupMenuEx(made, 0x100 | 0x80, at.X, at.Y, window, 0);
        DestroyMenu(made);
        if (picked > 0 && all[picked - 1] is { } chosen) chosen.Act();
    }

    public void Dispose()
    {
        foreach (var id in keys.Keys) UnregisterHotKey(window, id);
        Put(2);
        DestroyWindow(window);
        if (icon != 0) DestroyIcon(icon);
    }
}
