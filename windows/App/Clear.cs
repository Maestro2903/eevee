using System.Runtime.InteropServices;

namespace Eevee;

internal static class Clear
{
    [DllImport("dwmapi.dll")] private static extern int DwmSetWindowAttribute(nint window, int which, ref int value, int size);

    private static void Set(nint window, int which, int value) => _ = DwmSetWindowAttribute(window, which, ref value, 4);
    public static void Rounded(nint window) => Set(window, 33, 2);
    public static void Cloaked(nint window, bool on) => Set(window, 13, on ? 1 : 0);
}
