using System.Runtime.InteropServices;
using NAudio.CoreAudioApi;
using NAudio.CoreAudioApi.Interfaces;

namespace Eevee;

internal static class Calm
{
    [DllImport("shell32.dll")] private static extern int SHQueryUserNotificationState(out int state);

    public static string Now()
    {
        if (App.Locked()) return "locked";
        if (SHQueryUserNotificationState(out var state) == 0)
        {
            if (state == 1) return "locked";
            if (state is 3 or 4) return "busy";
        }
        return OthersListen() ? "busy" : "free";
    }

    private static bool OthersListen()
    {
        try
        {
            using var all = new MMDeviceEnumerator();
            foreach (var mic in all.EnumerateAudioEndPoints(DataFlow.Capture, DeviceState.Active))
            {
                using (mic)
                {
                    var sessions = mic.AudioSessionManager.Sessions;
                    for (var i = 0; i < sessions.Count; i++)
                        if (sessions[i].State == AudioSessionState.AudioSessionStateActive && !sessions[i].IsSystemSoundsSession && sessions[i].GetProcessID != Environment.ProcessId) return true;
                }
            }
            return false;
        }
        catch (Exception e) when (e is COMException or InvalidCastException or NotSupportedException) { return true; }
    }
}
