using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Eevee;

internal sealed partial class LiveWindow : Window
{
    private readonly CloudBrowser page;
    private readonly WebView2 view = new();
    private readonly Border cover = new() { Background = new SolidColorBrush(Look.Of(0)) };
    private readonly TextBlock doing = Look.Text("", "Body", 2);
    private readonly Button done;
    private string shown = "";
    private bool over;

    public LiveWindow(CloudBrowser page, Action stop, ElementTheme theme)
    {
        this.page = page;
        Title = "Eevee’s browser at Browserbase";
        SystemBackdrop = new MicaBackdrop();
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "Eevee.ico"));
        Look.Size(this, 1180, 860);
        Clear.Rounded(WinRT.Interop.WindowNative.GetWindowHandle(this));
        done = Look.Press("Done", () => page.Finish(page.Turns), true);
        doing.VerticalAlignment = VerticalAlignment.Center;
        var bar = Look.Spread(12, (doing, true), (done, false), (Look.Press("Stop", stop), false));
        bar.Padding = new Thickness(16, 8, 16, 8);
        var all = new Grid { RowDefinitions = { new RowDefinition { Height = GridLength.Auto }, new RowDefinition() }, RequestedTheme = theme };
        Grid.SetRow(view, 1);
        all.Children.Add(bar);
        all.Children.Add(view);
        Grid.SetRow(cover, 1);
        all.Children.Add(cover);
        Content = all;
        page.Changed += Draw;
        Closed += (_, _) => { over = true; page.Changed -= Draw; view.Close(); if (page.Turn.Length > 0) stop(); };
        Draw();
    }

    private void Draw() => DispatcherQueue.TryEnqueue(() =>
    {
        if (over) return;
        if (!page.Opened) { Close(); return; }
        doing.Text = page.Turn.Length > 0 ? page.Turn : page.Goal;
        cover.Visibility = page.Turn.Length > 0 ? Visibility.Collapsed : Visibility.Visible;
        view.IsTabStop = page.Turn.Length > 0;
        if (page.Turn.Length == 0 && view.FocusState != FocusState.Unfocused) done.Focus(FocusState.Programmatic);
        done.Visibility = page.Turn.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        if (page.Live.Length > 0 && page.Live != shown) { shown = page.Live; _ = Open(shown); }
    });

    private static bool Ours(string uri) => uri is "about:blank" || uri.StartsWith("blob:https://", StringComparison.Ordinal) || Uri.TryCreate(uri, UriKind.Absolute, out var u) && u.Scheme == "https" && (u.Host == "browserbase.com" || u.Host.EndsWith(".browserbase.com", StringComparison.Ordinal));

    private async Task Open(string live)
    {
        try
        {
            var web = await Webs.Open(view, Webs.Signs);
            if (over) return;
            web.Settings.IsWebMessageEnabled = false;
            web.NavigationStarting += (_, e) => e.Cancel = !Ours(e.Uri);
            web.FrameNavigationStarting += (_, e) => e.Cancel = !Ours(e.Uri);
            web.NewWindowRequested += (_, e) => e.Handled = true;
            web.Navigate(live);
        }
        catch (Exception e) when (e is System.Runtime.InteropServices.COMException or FileNotFoundException or InvalidOperationException) { }
    }
}
