using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.Windows.AppLifecycle;

namespace Eevee;

internal static class Program
{
    [STAThread]
    private static void Main(string[] args)
    {
        if (args.Contains(Films.Argument)) { Films.Run(); return; }
        if (args.Contains(Lid.Undo)) { Lid.Back(); return; }
        if (args is [Lid.Guard, var parent]) { Lid.Watch(parent); return; }
        WinRT.ComWrappersSupport.InitializeComWrappers();
        var demo = args.Contains("--demo");
        var first = AppInstance.FindOrRegisterForKey(demo ? "demo" : "main");
        if (!first.IsCurrent)
        {
            var to = AppInstance.GetCurrent().GetActivatedEventArgs();
            Task.Run(() => first.RedirectActivationToAsync(to).AsTask()).Wait(TimeSpan.FromSeconds(5));
            return;
        }
        Application.Start(_ =>
        {
            SynchronizationContext.SetSynchronizationContext(new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread()));
            var app = new App(args);
            first.Activated += (_, _) => app.Front();
        });
    }
}
