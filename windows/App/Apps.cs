using System.Diagnostics;

namespace Eevee;

internal static class Apps
{
    private static readonly HashSet<string> Never = new(["explorer", "dwm", "csrss", "winlogon", "lsass", "services", "svchost", "ApplicationFrameHost", "TextInputHost", "ShellExperienceHost", "StartMenuExperienceHost"], StringComparer.OrdinalIgnoreCase);

    public static Task<string?> Quit(string name) => Task.Run(() =>
    {
        var wanted = name.Trim();
        if (wanted.Length == 0) return "Which app?";
        var closed = false;
        foreach (var p in Process.GetProcesses())
        {
            using (p)
            {
                try
                {
                    if (p.Id == Environment.ProcessId || p.MainWindowHandle == 0 || Never.Contains(p.ProcessName)) continue;
                    var said = "";
                    try { said = p.MainModule?.FileVersionInfo.FileDescription ?? ""; } catch (System.ComponentModel.Win32Exception) { }
                    if (Fits(wanted, p.ProcessName) || Fits(wanted, said)) closed |= p.CloseMainWindow();
                }
                catch (InvalidOperationException) { }
            }
        }
        return closed ? null : $"{wanted} isn’t open.";
    });

    private static bool Fits(string wanted, string has) => has.Equals(wanted, StringComparison.OrdinalIgnoreCase) || wanted.Length > 3 && has.Split(' ', '-', '.').Any(w => w.Equals(wanted, StringComparison.OrdinalIgnoreCase));
}
