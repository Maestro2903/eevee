using Microsoft.Win32;

namespace Eevee;

internal static class Starts
{
    private const string Run = @"Software\Microsoft\Windows\CurrentVersion\Run";

    public static bool On
    {
        get { using var key = Registry.CurrentUser.OpenSubKey(Run); return key?.GetValue("Eevee") is string; }
        set
        {
            using var key = Registry.CurrentUser.CreateSubKey(Run);
            if (value) key.SetValue("Eevee", $"\"{Environment.ProcessPath}\" --quiet"); else key.DeleteValue("Eevee", false);
        }
    }
}
