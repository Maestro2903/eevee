using System.Runtime.InteropServices;

namespace Eevee;

internal sealed class Clip
{
    public enum End { Taken, Left, Lost }
    private delegate nint Proc(nint window, uint message, nint a, nint b);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct Class { public uint Size, Style; public nint Proc; public int A, B; public nint Instance, Icon, Cursor, Brush; public string? Menu; public string Name; public nint Small; }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern ushort RegisterClassExW(ref Class c);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern nint CreateWindowExW(uint ex, string name, string? title, uint style, int x, int y, int w, int h, nint parent, nint menu, nint instance, nint more);
    [DllImport("user32.dll")] private static extern nint DefWindowProcW(nint window, uint message, nint a, nint b);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool OpenClipboard(nint window);
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool CloseClipboard();
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool EmptyClipboard();
    [DllImport("user32.dll")] private static extern nint SetClipboardData(uint format, nint data);
    [DllImport("user32.dll")] private static extern nint GetClipboardData(uint format);
    [DllImport("user32.dll")] private static extern uint EnumClipboardFormats(uint after);
    [DllImport("user32.dll")] private static extern uint GetClipboardSequenceNumber();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern uint RegisterClipboardFormatW(string name);
    [DllImport("kernel32.dll")] private static extern nint GlobalAlloc(uint how, nuint size);
    [DllImport("kernel32.dll")] private static extern nint GlobalLock(nint held);
    [DllImport("kernel32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool GlobalUnlock(nint held);
    [DllImport("kernel32.dll")] private static extern nuint GlobalSize(nint held);
    [DllImport("kernel32.dll")] private static extern nint GlobalFree(nint held);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern nint GetModuleHandleW(string? name);

    private const uint Text = 13;
    private static Clip? only;
    private static readonly SemaphoreSlim Turn = new(1, 1);
    private readonly Proc proc;
    private readonly nint window;
    private string? promised;
    private int reads;
    private bool lost, mine;

    private Clip()
    {
        proc = Heard;
        var c = new Class { Size = (uint)Marshal.SizeOf<Class>(), Proc = Marshal.GetFunctionPointerForDelegate(proc), Instance = GetModuleHandleW(null), Name = "EeveeClip" };
        RegisterClassExW(ref c);
        window = CreateWindowExW(0, "EeveeClip", null, 0, 0, 0, 0, 0, -3, 0, c.Instance, 0);
    }

    private static Clip Its => only ??= new Clip();

    private nint Heard(nint w, uint message, nint a, nint b)
    {
        switch (message)
        {
            case 0x0305: if ((uint)a == Text && promised is { } text) { reads++; Give(Text, Bytes(text)); } return 0;
            case 0x0306: if (promised is { } all && OpenClipboard(window)) { Give(Text, Bytes(all)); CloseClipboard(); } return 0;
            case 0x0307: if (!mine) lost = true; return 0;
            default: return DefWindowProcW(w, message, a, b);
        }
    }

    private static byte[] Bytes(string text) => System.Text.Encoding.Unicode.GetBytes(text.Replace("\r\n", "\n").Replace("\n", "\r\n") + "\0");

    private static void Give(uint format, byte[] data)
    {
        var held = GlobalAlloc(2, (nuint)Math.Max(1, data.Length));
        if (held == 0) return;
        Marshal.Copy(data, 0, GlobalLock(held), data.Length);
        GlobalUnlock(held);
        if (SetClipboardData(format, held) == 0) GlobalFree(held);
    }

    private async Task<bool> Opened()
    {
        for (var i = 0; i < 25; i++) { if (OpenClipboard(window)) return true; await Task.Delay(20); }
        return false;
    }

    private async Task Back(List<(uint Format, byte[] Data)> kept, uint was)
    {
        for (var i = 0; i < 30; i++)
        {
            await Task.Delay(300);
            if (GetClipboardSequenceNumber() != was) return;
            if (!OpenClipboard(window)) continue;
            promised = null;
            Empty();
            foreach (var (format, data) in kept) Give(format, data);
            CloseClipboard();
            return;
        }
    }

    private static List<(uint Format, byte[] Data)> Copies()
    {
        var all = new List<(uint, byte[])>();
        long size = 0;
        for (var f = EnumClipboardFormats(0); f != 0; f = EnumClipboardFormats(f))
        {
            if (f is 2 or 3 or 9 or 14 or 0x80 or 0x82 or 0x83 or 0x8E or (>= 0x200 and <= 0x3FF)) continue;
            var held = GetClipboardData(f);
            if (held == 0) continue;
            var (at, n) = (GlobalLock(held), (long)GlobalSize(held));
            if (at == 0) continue;
            if ((size += n) <= 200_000_000) { var data = new byte[n]; Marshal.Copy(at, data, 0, data.Length); all.Add((f, data)); }
            GlobalUnlock(held);
        }
        return all;
    }

    private static void Quietly()
    {
        Give(RegisterClipboardFormatW("ExcludeClipboardContentFromMonitorProcessing"), [0]);
        Give(RegisterClipboardFormatW("CanIncludeInClipboardHistory"), [0, 0, 0, 0]);
        Give(RegisterClipboardFormatW("CanUploadToCloudClipboard"), [0, 0, 0, 0]);
    }

    private void Empty() { mine = true; EmptyClipboard(); mine = false; }

    private void Offer(string text)
    {
        Empty();
        (promised, reads, lost) = (text, 0, false);
        SetClipboardData(Text, 0);
        Quietly();
    }

    public static async Task<bool> Put(string text)
    {
        var it = Its;
        if (!await it.Opened()) return false;
        it.promised = null;
        it.Empty();
        Give(Text, Bytes(text));
        CloseClipboard();
        return true;
    }

    public static async Task<End> Paste(string text, Func<bool> press)
    {
        await Turn.WaitAsync();
        try { return await Its.Pasted(text, press); } finally { Turn.Release(); }
    }

    private async Task<End> Pasted(string text, Func<bool> press)
    {
        if (!await Opened()) return End.Lost;
        var kept = Copies();
        Offer(text);
        CloseClipboard();
        await Task.Delay(40);
        if (lost) { promised = null; return End.Lost; }
        if (reads > 0 && await Opened()) { Offer(text); CloseClipboard(); }
        var before = reads;
        var pressed = press();
        for (var i = 0; i < 100 && pressed && !lost && reads == before; i++) await Task.Delay(20);
        var taken = pressed && reads > before;
        if (taken) await Task.Delay(250);
        if (lost) { promised = null; return End.Lost; }
        if (!await Opened()) { if (taken) _ = Back(kept, GetClipboardSequenceNumber()); return taken ? End.Taken : End.Left; }
        promised = null;
        Empty();
        if (!taken) Give(Text, Bytes(text)); else foreach (var (format, data) in kept) Give(format, data);
        CloseClipboard();
        return taken ? End.Taken : End.Left;
    }

    public static async Task<string> Copied(Func<bool> press)
    {
        await Turn.WaitAsync();
        try
        {
            var it = Its;
            if (!await it.Opened()) return "";
            var kept = Copies();
            it.promised = null;
            it.Empty();
            CloseClipboard();
            var (before, text) = (GetClipboardSequenceNumber(), "");
            if (!press()) before = uint.MaxValue;
            for (var i = 0; i < 30 && before != uint.MaxValue && GetClipboardSequenceNumber() == before; i++) await Task.Delay(20);
            await Task.Delay(30);
            if (!await it.Opened()) { _ = it.Back(kept, GetClipboardSequenceNumber()); return ""; }
            if (GetClipboardData(Text) is not 0 and var held && GlobalLock(held) is not 0 and var at) { text = Marshal.PtrToStringUni(at) ?? ""; GlobalUnlock(held); }
            it.Empty();
            foreach (var (format, data) in kept) Give(format, data);
            CloseClipboard();
            return text;
        }
        finally { Turn.Release(); }
    }
}
