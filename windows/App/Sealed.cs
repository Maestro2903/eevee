using System.Runtime.InteropServices.WindowsRuntime;
using System.Text;
using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.Web.WebView2.Core;
using Windows.Storage.Streams;

namespace Eevee;

internal static class Webs
{
    private static Task<CoreWebView2Environment>? cards, films;
    private static Task<CoreWebView2Environment> Made(string place, string how) =>
        CoreWebView2Environment.CreateWithOptionsAsync(null, Path.Combine(App.Folder, place), new CoreWebView2EnvironmentOptions { AdditionalBrowserArguments = how, AreBrowserExtensionsEnabled = false }).AsTask();

    public static Task<CoreWebView2Environment> Cards => cards ??= Made("Cards", "--proxy-server=http://127.0.0.1:1 --proxy-bypass-list=<-loopback> --host-resolver-rules=\"MAP * ~NOTFOUND\" --force-webrtc-ip-handling-policy=disable_non_proxied_udp --disable-background-networking --dns-prefetch-disable");
    public static Task<CoreWebView2Environment> Films => films ??= Made("Films", "--autoplay-policy=no-user-gesture-required --force-webrtc-ip-handling-policy=disable_non_proxied_udp");
    private static Task<CoreWebView2Environment>? signs;
    public static Task<CoreWebView2Environment> Signs => signs ??= Made("Signs", "--force-webrtc-ip-handling-policy=disable_non_proxied_udp");

    public static async Task<CoreWebView2> Open(WebView2 view, Task<CoreWebView2Environment> place)
    {
        var env = await place;
        var options = env.CreateCoreWebView2ControllerOptions();
        options.IsInPrivateModeEnabled = true;
        await view.EnsureCoreWebView2Async(env, options);
        var web = view.CoreWebView2;
        var s = web.Settings;
        (s.AreDevToolsEnabled, s.AreHostObjectsAllowed, s.IsPasswordAutosaveEnabled, s.IsGeneralAutofillEnabled, s.IsStatusBarEnabled, s.AreDefaultScriptDialogsEnabled, s.AreDefaultContextMenusEnabled, s.AreBrowserAcceleratorKeysEnabled, s.IsZoomControlEnabled, s.IsPinchZoomEnabled) = (false, false, false, false, false, false, false, false, false, false);
        web.DownloadStarting += (_, e) => (e.Cancel, e.Handled) = (true, true);
        web.PermissionRequested += (_, e) => (e.State, e.Handled) = (CoreWebView2PermissionState.Deny, true);
        web.LaunchingExternalUriScheme += (_, e) => e.Cancel = true;
        web.BasicAuthenticationRequested += (_, e) => e.Cancel = true;
        return web;
    }

    public static IRandomAccessStream Stream(string text)
    {
        var made = new InMemoryRandomAccessStream();
        using (var to = made.AsStreamForWrite()) { var all = Encoding.UTF8.GetBytes(text); to.Write(all, 0, all.Length); to.Flush(); }
        made.Seek(0);
        return made;
    }
}

internal sealed partial class SealedView : UserControl
{
    private readonly string html, host = $"{Guid.NewGuid():N}.invalid";
    private readonly Action<string> asks, broke;
    private WebView2? view;
    private int asked, errors;

    public SealedView(string html, Action<string> asks, Action<string> broke)
    {
        (this.html, this.asks, this.broke) = (html, asks, broke);
        Height = 160;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Loaded += (_, _) => _ = Open();
        Unloaded += (_, _) => Close();
    }

    public int Blocked { get; private set; }
    public string Said { get; private set; } = "";
    public Task<string> Run(string script) => view?.CoreWebView2?.ExecuteScriptAsync(script).AsTask() ?? Task.FromResult("");

    private async Task Open()
    {
        if (view is not null) return;
        var mine = view = new WebView2 { DefaultBackgroundColor = Microsoft.UI.Colors.Transparent, VerticalAlignment = VerticalAlignment.Stretch };
        Content = mine;
        try
        {
            var web = await Webs.Open(mine, Webs.Cards);
            if (view != mine) { mine.Close(); return; }
            web.Profile.PreferredColorScheme = ActualTheme == ElementTheme.Dark ? CoreWebView2PreferredColorScheme.Dark : CoreWebView2PreferredColorScheme.Light;
            web.NavigationStarting += (_, e) => e.Cancel = e.Uri != $"https://{host}/card";
            web.FrameNavigationStarting += (_, e) => e.Cancel = true;
            web.NewWindowRequested += (_, e) => e.Handled = true;
            web.ProcessFailed += (_, _) => { if (view == mine) { broke("it used too much memory"); Close(); Content = Look.Text("This stopped working.", "Quiet"); } };
            web.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All, CoreWebView2WebResourceRequestSourceKinds.All);
            web.WebResourceRequested += (s, e) =>
            {
                if (e.Request.Method == "GET" && e.Request.Uri == $"https://{host}/card" && e.ResourceContext == CoreWebView2WebResourceContext.Document)
                    e.Response = s.Environment.CreateWebResourceResponse(Webs.Stream(SealedPage.Page(html)), 200, "OK", $"Content-Type: text/html; charset=utf-8\r\nContent-Security-Policy: {SealedPage.Rules}\r\nReferrer-Policy: no-referrer\r\nX-DNS-Prefetch-Control: off\r\nCache-Control: no-store");
                else if (!e.Request.Uri.StartsWith("data:", StringComparison.Ordinal) && !e.Request.Uri.StartsWith("blob:", StringComparison.Ordinal)) { Blocked++; e.Response = s.Environment.CreateWebResourceResponse(null, 403, "Shut", ""); }
            };
            web.WebMessageReceived += (_, e) => { if (view == mine && e.Source.StartsWith($"https://{host}/", StringComparison.Ordinal)) Came(e); };
            await web.AddScriptToExecuteOnDocumentCreatedAsync(SealedPage.Bridge);
            web.Navigate($"https://{host}/card");
        }
        catch (Exception e) when (e is System.Runtime.InteropServices.COMException or FileNotFoundException or InvalidOperationException or UnauthorizedAccessException)
        {
            if (view != mine) return;
            Close();
            Content = Look.Text("This needs Microsoft Edge WebView2, which isn’t on this PC.", "Quiet");
        }
    }

    private void Came(CoreWebView2WebMessageReceivedEventArgs e)
    {
        string text;
        try { text = e.TryGetWebMessageAsString(); } catch (ArgumentException) { return; }
        if (text.Length > 4000 || Json.Read(text) is not { } said) return;
        if (said.Number("height") is { } tall && double.IsFinite(tall)) Height = Math.Clamp(tall, 40, 1600);
        if (said.Number("wheel") is { } by && double.IsFinite(by)) Scroll(Math.Clamp(by, -600, 600));
        if (said.Text("ask").Trim() is { Length: > 0 } ask && asked++ < 50) { Said = ask; asks(ask[..Math.Min(400, ask.Length)]); }
        if (said.Text("error") is { Length: > 0 } error && errors++ < 3) broke(error[..Math.Min(300, error.Length)]);
    }

    private void Scroll(double by)
    {
        for (DependencyObject? up = this; up is not null; up = VisualTreeHelper.GetParent(up))
            if (up is ScrollViewer { ScrollableHeight: > 0 } s) { s.ChangeView(null, s.VerticalOffset + by, null, true); return; }
    }

    private void Close()
    {
        var old = view;
        view = null;
        Content = null;
        old?.Close();
    }
}

internal sealed partial class Videos : UserControl
{
    private const string Home = "https://com.eevee.app";
    private static readonly string[] Ours = ["youtube-nocookie.com", "youtube.com", "google.com", "gstatic.com", "doubleclick.net"];
    private static Videos? playing;
    private readonly StackPanel all = new() { Spacing = 8 };
    private readonly IReadOnlyList<JsonObject> items;
    private WebView2? view;

    public Videos(IEnumerable<JsonObject> items)
    {
        this.items = [.. items];
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Content = all;
        Unloaded += (_, _) => Stop();
        Draw();
    }

    private void Draw()
    {
        all.Children.Clear();
        foreach (var v in items)
        {
            var code = v.Text("id");
            var row = Look.Spread(12, (Look.Glyph("\uE768"), false), (Look.Stack(1, Look.Text(v.Text("title"), "Strong", 2), Look.Text(v.Text("by"), "Quiet", 1)), true));
            var press = new Button { Content = row, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch, IsEnabled = SealedPage.IsVideo(code) };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(press, "Play " + v.Text("title"));
            press.Click += (_, _) => _ = Play(code);
            all.Children.Add(press);
        }
    }

    private static bool Within(string uri) => Uri.TryCreate(uri, UriKind.Absolute, out var u) && u.Scheme == "https" && Ours.Any(o => u.Host == o || u.Host.EndsWith("." + o, StringComparison.Ordinal));

    private async Task Play(string code)
    {
        playing?.Stop();
        playing = this;
        var mine = view = new WebView2 { DefaultBackgroundColor = Microsoft.UI.Colors.Black, MinHeight = 200 };
        void Shape() { if (ActualWidth > 0) mine.Height = ActualWidth * 9 / 16; }
        SizeChanged += (_, _) => Shape();
        Shape();
        all.Children.Insert(0, mine);
        try
        {
            var web = await Webs.Open(mine, Webs.Films);
            if (view != mine) { mine.Close(); return; }
            web.Settings.IsWebMessageEnabled = false;
            web.NavigationStarting += (_, e) => { if (e.Uri == Home + "/") return; e.Cancel = true; if (e.IsUserInitiated && Within(e.Uri)) App.Web(e.Uri); };
            web.FrameNavigationStarting += (_, e) => e.Cancel = !e.Uri.StartsWith("about:", StringComparison.Ordinal) && !Within(e.Uri);
            web.NewWindowRequested += (_, e) => { e.Handled = true; if (e.IsUserInitiated && Within(e.Uri)) App.Web(e.Uri); };
            web.AddWebResourceRequestedFilter(Home + "/*", CoreWebView2WebResourceContext.Document);
            web.WebResourceRequested += (s, e) => e.Response = s.Environment.CreateWebResourceResponse(Webs.Stream($"<!DOCTYPE html><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\"><meta name=\"referrer\" content=\"strict-origin-when-cross-origin\"><style>html,body{{margin:0;height:100%;background:#000;overflow:hidden}}iframe{{border:0;width:100%;height:100%;display:block}}</style><iframe src=\"https://www.youtube-nocookie.com/embed/{code}?playsinline=1&autoplay=1&rel=0&origin={Home}\" allow=\"autoplay; encrypted-media; picture-in-picture; fullscreen\" allowfullscreen referrerpolicy=\"strict-origin-when-cross-origin\"></iframe>"), 200, "OK", "Content-Type: text/html; charset=utf-8");
            web.Navigate(Home + "/");
        }
        catch (Exception e) when (e is System.Runtime.InteropServices.COMException or FileNotFoundException or InvalidOperationException or UnauthorizedAccessException) { if (view == mine) { Stop(); App.Web("https://www.youtube.com/watch?v=" + code); } }
    }

    private void Stop()
    {
        var old = view;
        view = null;
        if (playing == this) playing = null;
        if (old is null) return;
        all.Children.Remove(old);
        old.Close();
    }
}
