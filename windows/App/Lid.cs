using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;

namespace Eevee;

internal static class Lid
{
    public const string Guard = "--lid-guard", Undo = "--lid-back";

    [DllImport("powrprof.dll")] private static extern uint PowerGetActiveScheme(nint root, out nint scheme);
    [DllImport("powrprof.dll")] private static extern uint PowerSetActiveScheme(nint root, in Guid scheme);
    [DllImport("powrprof.dll")] private static extern uint PowerReadACValueIndex(nint root, in Guid scheme, in Guid part, in Guid what, out uint value);
    [DllImport("powrprof.dll")] private static extern uint PowerReadDCValueIndex(nint root, in Guid scheme, in Guid part, in Guid what, out uint value);
    [DllImport("powrprof.dll")] private static extern uint PowerWriteACValueIndex(nint root, in Guid scheme, in Guid part, in Guid what, uint value);
    [DllImport("powrprof.dll")] private static extern uint PowerWriteDCValueIndex(nint root, in Guid scheme, in Guid part, in Guid what, uint value);
    [DllImport("powrprof.dll")][return: MarshalAs(UnmanagedType.U1)] private static extern bool GetPwrCapabilities([Out] byte[] all);
    [DllImport("kernel32.dll")] private static extern nint LocalFree(nint what);
    [DllImport("kernel32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool GetSystemPowerStatus([Out] byte[] all);

    private const int Low = 20;
    private static readonly Guid Buttons = new("4f971e89-eebd-4455-a8de-9e59040e7347"), Closing = new("5ca83367-6e45-459f-a27b-476b1d01c936");
    private static readonly Lock One = new();
    private static string Kept => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Eevee", "lid.txt");

    public static bool Here { get { var all = new byte[256]; return GetPwrCapabilities(all) && all[2] != 0; } }
    public static bool Tired { get { var all = new byte[12]; return GetSystemPowerStatus(all) && all[0] == 0 && all[2] <= Low; } }

    private static Guid? Plan()
    {
        if (PowerGetActiveScheme(0, out var at) != 0) return null;
        try { return Marshal.PtrToStructure<Guid>(at); } finally { LocalFree(at); }
    }

    private static bool Write(Guid plan, uint plugged, uint battery)
    {
        var well = PowerWriteACValueIndex(0, plan, Buttons, Closing, plugged) == 0 & PowerWriteDCValueIndex(0, plan, Buttons, Closing, battery) == 0;
        return (Plan() != plan || PowerSetActiveScheme(0, plan) == 0) && well;
    }

    private static (Guid Plan, uint Plugged, uint Battery)? Was()
    {
        try
        {
            var parts = File.ReadAllText(Kept).Split(',');
            return parts.Length == 3 && Guid.TryParse(parts[0], out var plan) && uint.TryParse(parts[1], out var a) && uint.TryParse(parts[2], out var b) ? (plan, a, b) : null;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
    }

    public static void Back()
    {
        lock (One)
        {
            if (Was() is not { } was) return;
            var there = PowerReadACValueIndex(0, was.Plan, Buttons, Closing, out var a) == 0 & PowerReadDCValueIndex(0, was.Plan, Buttons, Closing, out var b) == 0;
            if (!there || Write(was.Plan, a == 0 ? was.Plugged : a, b == 0 ? was.Battery : b)) try { File.Delete(Kept); } catch (IOException) { }
        }
    }

    public static void Keep(bool on)
    {
        if (!on) { Back(); return; }
        lock (One)
        {
            if (Plan() is not { } plan) return;
            if (Was() is { } was) { if (was.Plan == plan) return; Back(); if (Was() is not null) return; }
            if (PowerReadACValueIndex(0, plan, Buttons, Closing, out var a) != 0 || PowerReadDCValueIndex(0, plan, Buttons, Closing, out var b) != 0) return;
            try
            {
                Directory.CreateDirectory(Path.GetDirectoryName(Kept)!);
                File.WriteAllText(Kept, $"{plan},{a},{b}");
                using var guard = Process.Start(new ProcessStartInfo(Environment.ProcessPath!) { ArgumentList = { Guard, Environment.ProcessId.ToString() }, UseShellExecute = false, CreateNoWindow = true });
                if (guard is null || !Write(plan, 0, 0)) Back();
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.ComponentModel.Win32Exception) { Back(); }
        }
    }

    public static void Watch(string who)
    {
        try { if (int.TryParse(who, out var id)) using (var parent = Process.GetProcessById(id)) parent.WaitForExit(); } catch (ArgumentException) { }
        Back();
    }
}
