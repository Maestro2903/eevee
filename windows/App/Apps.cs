using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

namespace Eevee;

internal static class Apps
{
    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool PostMessageW(nint window, uint message, nint a, nint b);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowTextW(nint window, StringBuilder text, int most);

    private static readonly HashSet<string> Never = new(["dwm", "csrss", "winlogon", "lsass", "services", "svchost", "ApplicationFrameHost", "TextInputHost", "ShellExperienceHost", "StartMenuExperienceHost", "SearchHost", "LockApp"], StringComparer.OrdinalIgnoreCase);

    public static Task<string?> Quit(string name) => Task.Run(() =>
    {
        var wanted = name.Trim();
        if (wanted.Length == 0) return "Which app?";
        var open = new List<(nint Window, string[] Names)>();
        foreach (var w in Eyes.Windows(w => !Eyes.Mine.Contains(w)))
        {
            var title = new StringBuilder(300);
            _ = GetWindowTextW(w, title, 300);
            if (title.Length == 0) continue;
            var (id, process, about) = (Hands.Owner(w), "", "");
            if (id == Environment.ProcessId) continue;
            try { using var p = Process.GetProcessById(id); process = p.ProcessName; about = p.MainModule?.FileVersionInfo.FileDescription ?? ""; } catch (Exception e) when (e is ArgumentException or InvalidOperationException or Win32Exception) { }
            if (Never.Contains(process) || process.Equals("explorer", StringComparison.OrdinalIgnoreCase) && title.ToString() == "Program Manager") continue;
            open.Add((w, [process, about, title.ToString(), title.ToString().Split(" - ")[^1]]));
        }
        var fits = open.Where(o => o.Names.Any(n => n.Equals(wanted, StringComparison.OrdinalIgnoreCase))).ToList();
        if (fits.Count == 0)
        {
            fits = [.. open.Where(o => o.Names[..2].Any(n => n.Split(' ', '-', '.').Any(part => part.Length > 3 && part.Equals(wanted, StringComparison.OrdinalIgnoreCase))))];
            var apps = fits.Select(o => o.Names[1].Length > 0 ? o.Names[1] : o.Names[0]).Distinct().ToList();
            if (apps.Count > 1) return $"More than one app fits: {string.Join(", ", apps)}. Ask which one.";
        }
        foreach (var (w, _) in fits) PostMessageW(w, 0x0010, 0, 0);
        return fits.Count > 0 ? null : $"{wanted} isn’t open.";
    });
}
