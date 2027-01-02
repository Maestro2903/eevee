using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.System;

namespace Eevee;

internal sealed partial class MainWindow : Window
{
    private readonly Assistant it;
    private readonly Prefs prefs;
    private readonly SplitView split = new() { OpenPaneLength = Sidebar.Wide, PaneBackground = new SolidColorBrush(Look.Of(0)) };
    private readonly Sidebar side;
    private readonly SearchPanel search;
    private readonly ContentControl page = new() { HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Stretch };
    private readonly TextBlock title = Look.Text("", "Medium", 1);
    private readonly Grid titles;
    private readonly StackPanel corner, acts = Look.Side(2);
    private readonly Button fold, fresh;
    private readonly Grid drag = new() { Background = new SolidColorBrush(Look.Of(0)) };
    private readonly InfoBar notice = new() { IsClosable = true, MaxWidth = 560, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(24, 0, 24, 120) };
    private readonly Grid all;
    private readonly ContentControl over = new() { HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Stretch };
    private readonly ChatPage chat;
    private SettingsPage? settings;
    private MailPage? mail;
    private MusicPage? music;
    private RoutinesPage? routines;
    private FilesPage? files;
    private Setup shown = (Setup)(-1);
    public SetupPage? First => over.Content as SetupPage;
    private bool narrow;

    public MainWindow(Assistant it, Prefs prefs)
    {
        (this.it, this.prefs) = (it, prefs);
        Title = "Eevee";
        SystemBackdrop = new MicaBackdrop();
        ExtendsContentIntoTitleBar = true;
        AppWindow.TitleBar.PreferredHeightOption = TitleBarHeightOption.Tall;
        AppWindow.TitleBar.ButtonBackgroundColor = AppWindow.TitleBar.ButtonInactiveBackgroundColor = Look.Of(0);
        chat = new ChatPage(it);
        search = new SearchPanel(it, this);
        fold = Look.Icon("panel_left", "Hide or show the sidebar (Ctrl B)", Fold);
        fresh = Look.Icon("compose", "New chat (Ctrl N)", Fresh);
        side = new Sidebar(it, this, Fold);
        corner = Look.Side(2, fold, fresh);
        (corner.Margin, corner.HorizontalAlignment, corner.VerticalAlignment) = (new Thickness(8, 7, 0, 0), HorizontalAlignment.Left, VerticalAlignment.Top);
        (title.VerticalAlignment, acts.VerticalAlignment) = (VerticalAlignment.Center, VerticalAlignment.Center);
        titles = Look.Spread(8, (title, false), (acts, false), (new Grid(), true));
        var head = new Grid { Height = 48, Children = { titles } };
        var body = new Grid { RowDefinitions = { new RowDefinition { Height = new GridLength(48) }, new RowDefinition() } };
        Grid.SetRow(page, 1);
        body.Children.Add(head);
        body.Children.Add(page);
        split.Pane = Look.Boxed("Side", side);
        split.Content = Look.Boxed("Page", body);
        split.PaneClosed += (_, _) => Corner();
        split.PaneOpened += (_, _) => Corner();
        (drag.Height, drag.VerticalAlignment) = (48, VerticalAlignment.Top);
        all = new Grid();
        foreach (var e in new FrameworkElement[] { split, over, drag, corner, notice, search }) all.Children.Add(e);
        all.SizeChanged += (_, e) => { var now = e.NewSize.Width < 820; if (now != narrow || split.DisplayMode == SplitViewDisplayMode.Overlay && !now) { narrow = now; split.DisplayMode = now ? SplitViewDisplayMode.Overlay : SplitViewDisplayMode.Inline; split.IsPaneOpen = !now && prefs.Yes("sidebar", true); } Corner(); };
        (split.DisplayMode, split.IsPaneOpen) = (SplitViewDisplayMode.Inline, prefs.Yes("sidebar", true));
        notice.Closed += (_, _) => notice.IsOpen = false;
        Content = all;
        SetTitleBar(drag);
        Clear.Rounded(WinRT.Interop.WindowNative.GetWindowHandle(this));
        Theme(prefs.Text("theme", "system"));
        Keys();
        Size();
        it.Changed += Draw;
        it.OpensPart += p => { if (p is "settings" or "memory" or "spending" or "tools" or "skills") { Parts(p); } else it.Go(p switch { "mail" => new Place.Mail(), "music" => new Place.Music(), "routines" => new Place.Routines(), _ => new Place.Chat() }); Front(); };
        Closed += (_, _) => { it.Changed -= Draw; Keep(); };
        Activated += (_, a) => Seen = a.WindowActivationState != WindowActivationState.Deactivated;
        Draw(Part.All);
    }

    public FrameworkElement Root => all;
    public bool Seen { get; private set; }
    public ChatPage Chat => chat;
    public SettingsPage? Settings => settings;

    public void Fresh() { it.NewChat(); if (narrow) split.IsPaneOpen = false; chat.Focus(); }
    public void Finds(string words) => search.Look_(words);
    public void Search() { if (it.Setup != Setup.Ready) return; if (narrow) split.IsPaneOpen = false; search.Open(); }
    public void CloseSearch() => search.Close();
    public void Parts(string part) { it.Go(new Place.Settings()); if (part != "settings") settings?.Show(part); }
    private void Fold() { split.IsPaneOpen = !split.IsPaneOpen; if (!narrow) prefs.Set("sidebar", split.IsPaneOpen); Corner(); }

    private void Corner()
    {
        var open = split.IsPaneOpen && it.Setup == Setup.Ready;
        fresh.Visibility = open ? Visibility.Collapsed : Visibility.Visible;
        drag.Margin = new Thickness(open ? 50 : 86, 0, 0, 0);
        titles.Margin = new Thickness(open && !narrow ? 24 : 96, 0, 150, 0);
    }

    private void Head()
    {
        acts.Children.Clear();
        var id = it.Place is Place.Past p ? p.Id : it.Place is Place.Chat && it.Moments.Count > 0 ? it.CurrentTalk : null;
        var t = id is int n ? it.Talks.FirstOrDefault(x => x.Id == n) : null;
        title.Text = t?.Title ?? "";
        if (t is null) return;
        MenuFlyoutItem Do(string name, string icon, Action act) { var i = new MenuFlyoutItem { Text = name, Icon = Look.Glyph(icon) }; i.Click += (_, _) => act(); return i; }
        var more = Look.Icon("chevron_down", "About this chat", () => { }, 14);
        (more.Width, more.Height) = (28, 28);
        more.Flyout = new MenuFlyout { Items = { Do(t.Pinned ? "Unpin" : "Pin", t.Pinned ? "pin_off" : "pin", () => it.Pin(t)), Do("Rename", "edit", () => App.Try(() => Rename(t))), new MenuFlyoutSeparator(), Do("Delete", "delete", () => App.Try(() => Delete(t))) } };
        acts.Children.Add(more);
    }

    private void Size()
    {
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "Eevee.ico"));
        var scale = GetDpiForWindow(WinRT.Interop.WindowNative.GetWindowHandle(this)) / 96.0;
        var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Nearest).WorkArea;
        var (w, h) = ((int)Math.Min(area.Width * 0.95, prefs.Number("width", 1120) * scale), (int)Math.Min(area.Height * 0.95, prefs.Number("height", 760) * scale));
        AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(area.X + (area.Width - w) / 2, area.Y + (area.Height - h) / 2, w, h));
        if (AppWindow.Presenter is OverlappedPresenter p)
        {
            (p.PreferredMinimumWidth, p.PreferredMinimumHeight) = ((int)(420 * scale), (int)(520 * scale));
            if (prefs.Yes("maximized")) p.Maximize();
        }
    }

    private void Keep()
    {
        if (AppWindow.Presenter is not OverlappedPresenter p) return;
        prefs.Set("maximized", p.State == OverlappedPresenterState.Maximized);
        if (p.State != OverlappedPresenterState.Restored) return;
        var scale = GetDpiForWindow(WinRT.Interop.WindowNative.GetWindowHandle(this)) / 96.0;
        prefs.Set("width", Math.Round(AppWindow.Size.Width / scale));
        prefs.Set("height", Math.Round(AppWindow.Size.Height / scale));
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern uint GetDpiForWindow(nint window);
    [System.Runtime.InteropServices.DllImport("user32.dll")][return: System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.Bool)] private static extern bool SetForegroundWindow(nint window);

    public void Front()
    {
        if (AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Minimized } p) p.Restore();
        AppWindow.Show();
        Activate();
        SetForegroundWindow(WinRT.Interop.WindowNative.GetWindowHandle(this));
    }

    public static ElementTheme Wanted(Prefs prefs) => prefs.Text("theme") switch { "light" => ElementTheme.Light, "dark" => ElementTheme.Dark, _ => ElementTheme.Default };

    public void Theme(string which)
    {
        prefs.Set("theme", which);
        App.Theme(all.RequestedTheme = Wanted(prefs));
        AppWindow.TitleBar.PreferredTheme = which switch { "light" => TitleBarTheme.Light, "dark" => TitleBarTheme.Dark, _ => TitleBarTheme.UseDefaultAppMode };
    }

    private void Keys()
    {
        void On(VirtualKey key, VirtualKeyModifiers with, Action act)
        {
            var k = new KeyboardAccelerator { Key = key, Modifiers = with };
            k.Invoked += (_, e) => { e.Handled = true; act(); };
            all.KeyboardAccelerators.Add(k);
        }
        all.KeyboardAcceleratorPlacementMode = KeyboardAcceleratorPlacementMode.Hidden;
        On(VirtualKey.N, VirtualKeyModifiers.Control, Fresh);
        On(VirtualKey.K, VirtualKeyModifiers.Control, Search);
        On((VirtualKey)188, VirtualKeyModifiers.Control, () => it.Go(new Place.Settings()));
        it.AsksSpotify = () => { if (!it.Introducing) Parts("accounts"); };
        On(VirtualKey.B, VirtualKeyModifiers.Control, Fold);
        On(VirtualKey.T, VirtualKeyModifiers.Control, it.Toggle);
        On((VirtualKey)190, VirtualKeyModifiers.Control, it.Interrupt);
        foreach (var (key, by) in new[] { ((VirtualKey)187, 1), (VirtualKey.Add, 1), ((VirtualKey)189, -1), (VirtualKey.Subtract, -1) }) On(key, VirtualKeyModifiers.Control, () => Reading.Be(Reading.Step + by, prefs));
        On(VirtualKey.Number0, VirtualKeyModifiers.Control, () => Reading.Be(1, prefs));
        foreach (var (key, act) in new (VirtualKey, Action)[] { (VirtualKey.Number1, Fresh), (VirtualKey.Number2, () => it.Go(new Place.Mail())), (VirtualKey.Number3, () => it.Go(new Place.Music())), (VirtualKey.Number4, () => it.Go(new Place.Files())), (VirtualKey.Number5, () => it.Go(new Place.Routines())) })
            On(key, VirtualKeyModifiers.Control, () => { if (it.Setup == Setup.Ready) act(); });
        all.AllowDrop = true;
        all.DragOver += (_, e) => { if (it.Setup == Setup.Ready && e.DataView.Contains(Windows.ApplicationModel.DataTransfer.StandardDataFormats.StorageItems)) { e.AcceptedOperation = Windows.ApplicationModel.DataTransfer.DataPackageOperation.Copy; e.DragUIOverride.Caption = "Give to Eevee"; } };
        all.Drop += (_, e) => App.Try(async () => { var hold = e.GetDeferral(); try { var paths = (await e.DataView.GetStorageItemsAsync()).Select(i => i.Path).ToList(); if (it.Place is not (Place.Chat or Place.Past)) it.Go(new Place.Chat()); it.Give(paths); } finally { hold.Complete(); } });
    }

    private void Draw(Part what)
    {
        if (what.HasFlag(Part.Setup) || shown != it.Setup) Stage();
        if (what.HasFlag(Part.Place)) { page.Content = it.Place switch { Place.Settings => settings ??= new SettingsPage(it, this, prefs), Place.Mail => mail ??= new MailPage(it), Place.Music => music ??= new MusicPage(it), Place.Routines => routines ??= new RoutinesPage(it), Place.Files => files ??= new FilesPage(it), _ => (UIElement)chat }; if (narrow) split.IsPaneOpen = false; }
        if ((what & (Part.Talks | Part.Place | Part.Chat)) != 0) Head();
        if (what.HasFlag(Part.Notice))
        {
            (notice.Severity, notice.Message) = (it.IsProblem ? InfoBarSeverity.Error : InfoBarSeverity.Informational, it.Notice ?? "");
            notice.IsOpen = it.Notice is not null;
        }
    }

    private void Stage()
    {
        shown = it.Setup;
        var asks = it.Introducing && it.Vault is not { On: true, IsOpen: false };
        var ready = it.Setup == Setup.Ready && !asks;
        (split.Visibility, corner.Visibility) = (ready ? Visibility.Visible : Visibility.Collapsed, ready ? Visibility.Visible : Visibility.Collapsed);
        Corner();
        over.Visibility = ready ? Visibility.Collapsed : Visibility.Visible;
        if (ready) { over.Content = null; chat.Focus(); return; }
        if (asks || it.Setup == Setup.NeedsKeys) { if (over.Content is not SetupPage) over.Content = new SetupPage(it); return; }
        var flower = new Flower(96) { Phase = it.Setup == Setup.Starting ? Phase.Thinking : Phase.Asleep };
        var said = it.Setup == Setup.Failed ? Look.Stack(20, flower, Middle(Look.Text(it.Why)), Middle(Look.Press("Try again", () => _ = it.Retry(), true)), it.Vault is { On: true, IsOpen: false } v ? Middle(Look.Press("Paste keys on this PC", () => App.Try(async () => { if (await Sure("Paste every key again?", "Eevee stops using the keys on your Cloudflare, and asks for each one on this PC.", "Stop using Cloudflare")) v.StartAgain(); }))) : null) : Look.Stack(20, flower);
        (said.HorizontalAlignment, said.VerticalAlignment, said.MaxWidth) = (HorizontalAlignment.Center, VerticalAlignment.Center, 440);
        over.Content = said;
    }

    private static T Middle<T>(T e) where T : FrameworkElement { e.HorizontalAlignment = HorizontalAlignment.Center; if (e is TextBlock t) t.TextAlignment = TextAlignment.Center; return e; }

    public async Task Rename(Talk t)
    {
        var box = new TextBox { Text = t.Title };
        box.SelectAll();
        AutomationProperties.SetName(box, "Name");
        var ask = new ContentDialog { XamlRoot = all.XamlRoot, RequestedTheme = all.ActualTheme, Title = "Rename chat", Content = box, PrimaryButtonText = "Rename", CloseButtonText = "Cancel", DefaultButton = ContentDialogButton.Primary };
        if (await ask.ShowAsync() == ContentDialogResult.Primary) it.Rename(t, box.Text);
    }

    public async Task Delete(Talk t) { if (await Sure($"Delete “{t.Title}”?", "It goes from this PC. You can’t undo this.", "Delete chat")) it.Delete(t); }

    public async Task<bool> Sure(string title, string text, string yes)
    {
        var ask = new ContentDialog { XamlRoot = all.XamlRoot, RequestedTheme = all.ActualTheme, Title = title, Content = Look.Text(text), PrimaryButtonText = yes, CloseButtonText = "Cancel", DefaultButton = ContentDialogButton.Close };
        return await ask.ShowAsync() == ContentDialogResult.Primary;
    }
}
