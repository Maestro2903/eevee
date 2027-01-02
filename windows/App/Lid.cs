using System.Runtime.InteropServices;

namespace Eevee;

internal static class Lid
{
    [DllImport("powrprof.dll")] private static extern uint PowerGetActiveScheme(nint root, out nint scheme);
    [DllImport("powrprof.dll")] private static extern uint PowerSetActiveScheme(nint root, nint scheme);
    [DllImport("powrprof.dll")] private static extern uint PowerReadACValueIndex(nint root, nint scheme, ref Guid part, ref Guid what, out uint value);
    [DllImport("powrprof.dll")] private static extern uint PowerReadDCValueIndex(nint root, nint scheme, ref Guid part, ref Guid what, out uint value);
    [DllImport("powrprof.dll")] private static extern uint PowerWriteACValueIndex(nint root, nint scheme, ref Guid part, ref Guid what, uint value);
    [DllImport("powrprof.dll")] private static extern uint PowerWriteDCValueIndex(nint root, nint scheme, ref Guid part, ref Guid what, uint value);
    [DllImport("powrprof.dll")][return: MarshalAs(UnmanagedType.U1)] private static extern bool GetPwrCapabilities([Out] byte[] all);
    [DllImport("kernel32.dll")] private static extern nint LocalFree(nint what);
    [DllImport("kernel32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool GetSystemPowerStatus([Out] byte[] all);

    private const int Low = 20;
    private static Guid buttons = new("4f971e89-eebd-4455-a8de-9e59040e7347"), lid = new("5ca83367-6e45-459f-a27b-476b1d01c936");

    public static bool Here { get { var all = new byte[256]; return GetPwrCapabilities(all) && all[2] != 0; } }
    public static bool Tired { get { var all = new byte[12]; return GetSystemPowerStatus(all) && all[0] == 0 && all[2] <= Low; } }

    private static (uint Plugged, uint Battery)? Set((uint Plugged, uint Battery)? to)
    {
        if (PowerGetActiveScheme(0, out var scheme) != 0) return null;
        try
        {
            if (PowerReadACValueIndex(0, scheme, ref buttons, ref lid, out var a) != 0 || PowerReadDCValueIndex(0, scheme, ref buttons, ref lid, out var b) != 0) return null;
            if (to is not { } now) return (a, b);
            if (PowerWriteACValueIndex(0, scheme, ref buttons, ref lid, now.Plugged) != 0 || PowerWriteDCValueIndex(0, scheme, ref buttons, ref lid, now.Battery) != 0) return null;
            return PowerSetActiveScheme(0, scheme) == 0 ? (a, b) : null;
        }
        finally { LocalFree(scheme); }
    }

    public static void Keep(Prefs prefs, bool on)
    {
        var was = prefs.Text("lidWas").Split(',');
        var held = was.Length == 2 && uint.TryParse(was[0], out _) && uint.TryParse(was[1], out _);
        if (on == held) return;
        if (on)
        {
            if (Set(null) is not { } now) return;
            prefs.Set("lidWas", $"{now.Plugged},{now.Battery}");
            if (Set((0, 0)) is null) prefs.Set("lidWas", null);
        }
        else if (Set((uint.Parse(was[0]), uint.Parse(was[1]))) is not null) prefs.Set("lidWas", null);
    }
}
