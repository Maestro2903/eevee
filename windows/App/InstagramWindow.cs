using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;

namespace Eevee;

internal sealed partial class InstagramWindow : Window
{
    private readonly WebView2 view = new();
    private readonly DispatcherTimer looks = new() { Interval = TimeSpan.FromSeconds(1) };
    private readonly Action<string?> done;
    private bool over, looking;

    public InstagramWindow(Action<string?> done)
    {
        this.done = done;
        Title = "www.instagram.com";
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "Eevee.ico"));
        Eevee.Look.Size(this, 560, 820);
        Clear.Rounded(WinRT.Interop.WindowNative.GetWindowHandle(this));
        Content = view;
        Closed += (_, _) => Finish(null);
        looks.Tick += (_, _) => _ = Look();
        _ = Open();
    }

    private async Task Open()
    {
        try
        {
            var web = await Webs.Open(view, Webs.Signs);
            if (over) return;
            web.Settings.IsWebMessageEnabled = false;
            web.NavigationStarting += (_, e) => e.Cancel = !InstagramPage.Belongs(e.Uri);
            web.NewWindowRequested += (_, e) => { e.Handled = true; if (InstagramPage.Belongs(e.Uri)) web.Navigate(e.Uri); };
            web.SourceChanged += (_, _) => Title = Uri.TryCreate(web.Source, UriKind.Absolute, out var u) && u.Host.Length > 0 ? u.Host : "Instagram";
            web.Navigate("https://www.instagram.com/accounts/login/");
            looks.Start();
        }
        catch (Exception e) when (e is System.Runtime.InteropServices.COMException or FileNotFoundException or InvalidOperationException) { if (!over) { App.Say("This needs Microsoft Edge WebView2, which isn’t on this PC."); Close(); } }
    }

    private async Task Look()
    {
        if (over || looking || view.CoreWebView2 is not { } web) return;
        looking = true;
        try
        {
            var all = await web.CookieManager.GetCookiesAsync("https://www.instagram.com/");
            if (all.FirstOrDefault(c => c.Name == "sessionid" && c.Domain.TrimStart('.').EndsWith("instagram.com", StringComparison.Ordinal) && c.Value.Length > 0) is { } session) { Finish(Uri.UnescapeDataString(session.Value)); Close(); }
        }
        catch (Exception e) when (e is System.Runtime.InteropServices.COMException or InvalidOperationException or ObjectDisposedException) { }
        finally { looking = false; }
    }

    private void Finish(string? session)
    {
        if (over) return;
        over = true;
        looks.Stop();
        view.CoreWebView2?.CookieManager.DeleteAllCookies();
        view.Close();
        done(session);
    }
}
