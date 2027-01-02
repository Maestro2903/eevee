using System.Text;
using System.Text.Json.Nodes;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.Web.WebView2.Core;
using Windows.Storage.Streams;

namespace Eevee;

internal sealed partial class BrowserWindow : Window, IPage
{
    private readonly string folder;
    private readonly Action stopped;
    private readonly WebView2 view = new();
    private readonly TextBox where = new() { PlaceholderText = "Search or type an address", CornerRadius = new CornerRadius(17), Padding = new Thickness(14, 7, 14, 6) };
    private readonly Button back, forward, reload, done;
    private readonly TextBlock doing = Look.Text("", "Body", 2), from = Look.Text("", "Small", 1);
    private readonly ProgressRing busy = new() { Width = 18, Height = 18 };
    private readonly Border bar;
    private readonly Dictionary<string, (bool Inside, DateTime At)> hosts = [];
    private readonly HashSet<string> secured = [];
    private CoreWebView2? core;
    private TaskCompletionSource<bool>? waiting;
    private string failed = "", said = "", laid = "";
    private int? world;
    private int begun, turns;
    private bool loading, opened, quits;
    private ulong current;
    private string heading = "";
    private Gate? gate;

    public string Goal { get; private set; } = "";
    public string Turn { get; private set; } = "";
    public bool Working => Goal.Length > 0;
    public FrameworkElement Root => (FrameworkElement)Content;

    public BrowserWindow(string folder, Action stopped)
    {
        (this.folder, this.stopped) = (folder, stopped);
        Title = "Eevee’s browser";
        ExtendsContentIntoTitleBar = true;
        AppWindow.TitleBar.PreferredHeightOption = TitleBarHeightOption.Tall;
        AppWindow.TitleBar.ButtonBackgroundColor = AppWindow.TitleBar.ButtonInactiveBackgroundColor = Look.Of(0);
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "Eevee.ico"));
        Look.Size(this, 1180, 860);
        AutomationProperties.SetName(where, "Address");
        back = Look.Icon("chevron_left", "Back", () => core?.GoBack());
        forward = Look.Icon("chevron_right", "Forward", () => core?.GoForward());
        reload = Look.Icon("arrow_clockwise", "Load again", () => { if (loading) core?.Stop(); else core?.Reload(); });
        where.KeyDown += (_, e) => { if (e.Key != Windows.System.VirtualKey.Enter) return; Go(where.Text); view.Focus(FocusState.Programmatic); };
        done = Look.Press("Done", Finish, true);
        var tools = Look.Side(2, back, forward, reload);
        var drag = new Grid { Background = new SolidColorBrush(Look.Of(0)) };
        var top = new Grid { Height = 48, ColumnDefinitions = { new ColumnDefinition { Width = GridLength.Auto }, new ColumnDefinition(), new ColumnDefinition { Width = new GridLength(190) } }, Children = { tools, where, drag } };
        (tools.Margin, tools.VerticalAlignment, where.Margin, where.VerticalAlignment) = (new Thickness(8, 0, 8, 0), VerticalAlignment.Center, new Thickness(0), VerticalAlignment.Center);
        Grid.SetColumn(where, 1);
        Grid.SetColumn(drag, 2);
        var says = Look.Stack(1, doing, from);
        says.VerticalAlignment = VerticalAlignment.Center;
        bar = new Border { Padding = new Thickness(16, 8, 16, 8), Style = Look.Style("Chip"), Margin = new Thickness(8, 0, 8, 8), Child = Look.Spread(12, (busy, false), (says, true), (done, false), (Look.Press("Stop", stopped), false)) };
        var sheet = new Border { Margin = new Thickness(8, 0, 8, 8), CornerRadius = new CornerRadius(10), Child = view };
        var all = new Grid { RowDefinitions = { new RowDefinition { Height = GridLength.Auto }, new RowDefinition { Height = GridLength.Auto }, new RowDefinition() } };
        foreach (var (e, row) in new (FrameworkElement, int)[] { (top, 0), (bar, 1), (sheet, 2) }) { Grid.SetRow(e, row); all.Children.Add(e); }
        Content = Look.Boxed("Side", all, new Thickness(0));
        ((Border)Content).BorderThickness = new Thickness(0);
        SetTitleBar(drag);
        Clear.Rounded(WinRT.Interop.WindowNative.GetWindowHandle(this));
        AppWindow.Closing += (_, c) =>
        {
            if (quits) return;
            c.Cancel = true;
            AppWindow.Hide();
            (Turn, opened) = ("", false);
            Settle(false);
            if (Working) { Goal = ""; stopped(); }
            Draw();
        };
        Draw();
    }

    private void Draw()
    {
        (back.IsEnabled, forward.IsEnabled) = (core?.CanGoBack == true, core?.CanGoForward == true);
        ((FontIcon)reload.Content).Glyph = Icons.Of[loading ? "dismiss" : "arrow_clockwise"];
        bar.Visibility = Working || Turn.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        doing.Text = Turn.Length > 0 ? Turn : Goal;
        (from.Text, from.Visibility) = (Turn.Length > 0 && Uri.TryCreate(core?.Source ?? "", UriKind.Absolute, out var u) ? $"This page is from {u.Host}" : "", Turn.Length > 0 ? Visibility.Visible : Visibility.Collapsed);
        busy.Visibility = Turn.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        done.Visibility = Turn.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        if (where.FocusState == FocusState.Unfocused) where.Text = core?.Source is { } s && s != "about:blank" ? s : "";
    }

    private void Settle(bool went) { var w = waiting; waiting = null; w?.TrySetResult(went); }
    private void Finish() { Turn = ""; Settle(true); Draw(); }
    public void Quit() { quits = true; Settle(false); view.Close(); gate?.Dispose(); Close(); }
    public void Leave() { begun++; (Goal, Turn) = ("", ""); Settle(false); Draw(); }

    public void Front(bool active) { opened = true; AppWindow.Show(active); if (active) Activate(); Draw(); if (core is null) App.Try(async () => { await Made(); Draw(); }); }

    private void Go(string text)
    {
        text = text.Trim();
        if (text.Length == 0 || core is null) return;
        var to = text.Contains("://", StringComparison.Ordinal) ? text : text.Contains('.') && !text.Contains(' ') ? "https://" + text : Rules.Search(text);
        if (Rules.Openable(to)) core.Navigate(to);
    }

    private Task<CoreWebView2>? making;
    private Task<CoreWebView2> Made() => making is { IsFaulted: false } ? making : making = Make();

    private async Task<CoreWebView2> Make()
    {
        gate ??= new Gate(u => HttpClient.DefaultProxy.GetProxy(u));
        var how = new CoreWebView2EnvironmentOptions { AdditionalBrowserArguments = $"--proxy-server=http://127.0.0.1:{gate.Port} --proxy-bypass-list=<-loopback> --disable-features=msWebOOUI,msPdfOOUI --force-webrtc-ip-handling-policy=disable_non_proxied_udp", AreBrowserExtensionsEnabled = false };
        var place = await CoreWebView2Environment.CreateWithOptionsAsync(null, folder, how);
        await view.EnsureCoreWebView2Async(place);
        var web = view.CoreWebView2;
        var s = web.Settings;
        (s.AreDevToolsEnabled, s.AreHostObjectsAllowed, s.IsWebMessageEnabled, s.IsPasswordAutosaveEnabled, s.IsGeneralAutofillEnabled, s.IsStatusBarEnabled, s.AreDefaultScriptDialogsEnabled) = (false, false, false, false, false, false, false);
        web.NavigationStarting += Starting;
        web.FrameNavigationStarting += (_, e) => { if (!e.Uri.StartsWith("about:", StringComparison.Ordinal) && !e.Uri.StartsWith("data:", StringComparison.Ordinal) && !e.Uri.StartsWith("blob:", StringComparison.Ordinal) && !Rules.Openable(e.Uri)) e.Cancel = true; };
        web.NavigationCompleted += (_, e) => { if (e.NavigationId != current) return; (loading, heading) = (false, ""); if (!e.IsSuccess && e.HttpStatusCode < 400 && e.WebErrorStatus is not (CoreWebView2WebErrorStatus.OperationCanceled or CoreWebView2WebErrorStatus.ConnectionAborted) && failed.Length == 0) failed = $"The page didn’t load: {e.WebErrorStatus}."; Draw(); };
        web.ContentLoading += (_, _) => { (world, heading) = (null, ""); secured.Clear(); };
        web.SourceChanged += (_, _) => Draw();
        web.HistoryChanged += (_, _) => Draw();
        web.NewWindowRequested += (_, e) => { e.Handled = true; if (Rules.Openable(e.Uri)) web.Navigate(e.Uri); };
        web.DownloadStarting += (_, e) => { (e.Cancel, e.Handled) = (true, true); failed = "That’s a file to download, and Eevee’s browser doesn’t download."; };
        web.PermissionRequested += (_, e) => { (e.State, e.Handled) = (CoreWebView2PermissionState.Deny, true); };
        web.LaunchingExternalUriScheme += (_, e) => e.Cancel = true;
        web.BasicAuthenticationRequested += (_, e) => e.Cancel = true;
        web.ScriptDialogOpening += Dialog;
        web.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All, CoreWebView2WebResourceRequestSourceKinds.All);
        web.WebResourceRequested += Asked;
        await web.CallDevToolsProtocolMethodAsync("Page.enable", "{}");
        await web.CallDevToolsProtocolMethodAsync("Page.addScriptToEvaluateOnNewDocument", new JsonObject { ["source"] = Script.Watch, ["worldName"] = "eevee" }.ToJsonString());
        return core = web;
    }

    private void Starting(CoreWebView2 web, CoreWebView2NavigationStartingEventArgs e)
    {
        if (e.Uri == "about:blank") { current = e.NavigationId; return; }
        void No(string why) { e.Cancel = true; (failed, loading, heading) = (why, false, ""); Draw(); }
        if (heading.Length > 0 && !e.IsRedirected && (!Uri.TryCreate(e.Uri, UriKind.Absolute, out var other) || other.IdnHost != heading)) { e.Cancel = true; return; }
        if (!Rules.Openable(e.Uri)) { No("That address can’t be opened here."); return; }
        var url = new Uri(e.Uri);
        if (url.Scheme == "http")
        {
            e.Cancel = true;
            (current, heading) = (0, heading.Length > 0 ? url.IdnHost : "");
            var to = new UriBuilder(url) { Scheme = "https", Port = -1 }.Uri.AbsoluteUri;
            if (url.IsDefaultPort && !e.RequestHeaders.Contains("Content-Type") && secured.Add(to)) web.Navigate(to); else No("That page isn’t encrypted, so it can’t be opened here.");
            return;
        }
        (loading, world, current) = (true, null, e.NavigationId);
        Draw();
    }

    private async void Asked(CoreWebView2 web, CoreWebView2WebResourceRequestedEventArgs e)
    {
        if (!Uri.TryCreate(e.Request.Uri, UriKind.Absolute, out var url) || url.Scheme is "data" or "blob") return;
        var whole = e.ResourceContext == CoreWebView2WebResourceContext.Document;
        void No() { if (whole && e.Request.Uri.TrimEnd('/') == core?.Source.TrimEnd('/')) failed = "That address can’t be opened here."; e.Response = web.Environment.CreateWebResourceResponse(null, 403, "Blocked", ""); }
        var at = url.Scheme is "ws" or "wss" ? new UriBuilder(url) { Scheme = url.Scheme == "ws" ? "http" : "https", Port = url.IsDefaultPort ? -1 : url.Port }.Uri : url;
        if (!Rules.Openable(at)) { No(); return; }
        if (laid.Length > 0 && whole && url.Host == "example.com") { e.Response = web.Environment.CreateWebResourceResponse(Stream(laid), 200, "OK", "Content-Type: text/html; charset=utf-8"); return; }
        if (hosts.TryGetValue(url.Host, out var known) && DateTime.UtcNow - known.At < TimeSpan.FromMinutes(2)) { if (known.Inside) No(); return; }
        using var hold = e.GetDeferral();
        try
        {
            var inside = await Rules.LeadsInside(url.Host).WaitAsync(TimeSpan.FromSeconds(8));
            hosts[url.Host] = (inside, DateTime.UtcNow);
            if (inside) { if (whole) failed = "That address can’t be opened here."; No(); }
        }
        catch (Exception) { try { No(); } catch (Exception) { } }
        finally { hold.Complete(); }
    }

    private static InMemoryRandomAccessStream Stream(string text)
    {
        var to = new InMemoryRandomAccessStream();
        var all = to.AsStreamForWrite();
        all.Write(Encoding.UTF8.GetBytes(text));
        all.Flush();
        to.Seek(0);
        return to;
    }

    private async void Dialog(CoreWebView2 web, CoreWebView2ScriptDialogOpeningEventArgs e)
    {
        said = e.Message.Length > 300 ? e.Message[..300] : e.Message;
        if (e.Kind == CoreWebView2ScriptDialogKind.Beforeunload) { e.Accept(); return; }
        if (e.Kind == CoreWebView2ScriptDialogKind.Alert || Working && Turn.Length == 0) return;
        using var hold = e.GetDeferral();
        try
        {
            var ask = new ContentDialog { XamlRoot = Root.XamlRoot, Title = Uri.TryCreate(e.Uri, UriKind.Absolute, out var u) ? u.Host : "This page", Content = e.Message, PrimaryButtonText = "OK", CloseButtonText = "Cancel", DefaultButton = ContentDialogButton.Close };
            if (await ask.ShowAsync() == ContentDialogResult.Primary) e.Accept();
        }
        catch (Exception) { }
        finally { hold.Complete(); }
    }

    private async Task<JsonNode?> Js(string body, JsonObject? given = null)
    {
        if (core is not { } web) return null;
        for (var i = 0; i < 2; i++)
            try
            {
                if (world is null)
                {
                    var tree = Json.Read(await web.CallDevToolsProtocolMethodAsync("Page.getFrameTree", "{}"));
                    var frame = tree?.Inside("frameTree")?.Inside("frame")?.Text("id") ?? "";
                    world = Json.Read(await web.CallDevToolsProtocolMethodAsync("Page.createIsolatedWorld", new JsonObject { ["frameId"] = frame, ["worldName"] = "eevee" }.ToJsonString()))?.Whole("executionContextId");
                }
                var all = given ?? [];
                var ask = new JsonObject
                {
                    ["functionDeclaration"] = $"async function({string.Join(", ", all.Select(a => a.Key))}) {{{Script.Tools}\n{body}\n}}", ["executionContextId"] = world, ["returnByValue"] = true, ["awaitPromise"] = true, ["userGesture"] = true,
                    ["arguments"] = new JsonArray([.. all.Select(a => (JsonNode)new JsonObject { ["value"] = a.Value?.DeepClone() })]),
                };
                var said = Json.Read(await web.CallDevToolsProtocolMethodAsync("Runtime.callFunctionOn", ask.ToJsonString()));
                return said is null || said.Has("exceptionDetails") ? null : said.Inside("result")?["value"]?.DeepClone();
            }
            catch (Exception e) when (e is System.Runtime.InteropServices.COMException or InvalidOperationException or ArgumentException) { world = null; }
        return null;
    }

    public async Task Lay(string html)
    {
        laid = html;
        Front(false);
        (loading, failed) = (true, "");
        (await Made()).Navigate("https://example.com/?" + Guid.NewGuid());
        for (var i = 0; i < 100 && loading; i++) await Task.Delay(50);
    }

    private async Task<string> Seen(int quality)
    {
        if (core is null) return "";
        try { return Json.Read(await core.CallDevToolsProtocolMethodAsync("Page.captureScreenshot", new JsonObject { ["format"] = "jpeg", ["quality"] = quality }.ToJsonString()))?.Text("data") ?? ""; } catch (System.Runtime.InteropServices.COMException) { return ""; }
    }

    public Task<JsonObject> Act(JsonObject e, bool quick = false) => (acts ??= new Browsing(this)).Act(e, quick);
    private Browsing? acts;
    string IPage.Failed { get => failed; set => failed = value; }
    string IPage.Said { get => said; set => said = value; }
    bool IPage.Opened => opened;
    bool IPage.Loading => loading;
    string IPage.Live => "";
    int IPage.Turns => turns;
    void IPage.Finish(int turn) { if (Turn.Length > 0 && turn == turns) Finish(); }
    async Task IPage.Begin(string goal) { begun++; Goal = goal; Front(false); await Made(); Draw(); }
    Task IPage.End() { Leave(); return Task.CompletedTask; }
    async Task IPage.Back() { var web = await Made(); if (web.CanGoBack) { loading = true; web.GoBack(); } }
    async Task<JsonNode?> IPage.Js(string body, JsonObject? given) { await Made(); return await Js(body, given); }

    async Task IPage.Go(string url)
    {
        var web = await Made();
        secured.Clear();
        (laid, current, heading) = ("", 0, "");
        web.Stop();
        (loading, heading) = (true, new Uri(url).IdnHost);
        web.Navigate(url);
    }

    async Task<string> IPage.Seen(int quality) => quality < 60 && (Turn.Length > 0 || !Working) ? "" : await Seen(quality);

    async Task<bool> IPage.HandOver(string why)
    {
        Turn = why;
        turns++;
        Settle(false);
        var mine = waiting = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var which = turns;
        Front(true);
        var went = await mine.Task;
        if (turns != which) return false;
        Turn = "";
        Draw();
        return went;
    }

    public async Task Forget() { if (core is not null) await core.Profile.ClearBrowsingDataAsync(); }
}
