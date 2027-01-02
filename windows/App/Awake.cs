using System.Runtime.InteropServices;

namespace Eevee;

internal static class Awake
{
    [DllImport("kernel32.dll")] private static extern uint SetThreadExecutionState(uint how);
    private static bool held;

    public static void Keep(bool on)
    {
        if (on == held) return;
        held = on;
        _ = SetThreadExecutionState(on ? 0x80000001 : 0x80000000);
    }
}
