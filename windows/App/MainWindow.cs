using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.System;

namespace Eevee;

internal sealed partial class MainWindow : Window
{
    private readonly Assistant it;
    private readonly Prefs prefs;
    private readonly NavigationView nav;
    private readonly TitleBar bar;
    private readonly AutoSuggestBox search;
    private readonly InfoBar notice = new() { IsClosable = true, MaxWidth = 560, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(24, 0, 24, 120) };
    private readonly Grid all;
    private readonly ContentControl over = new() { HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Stretch };
    private readonly ChatPage chat;
    private SettingsPage? settings;
    private MailPage? mail;
    private MusicPage? music;
    private RoutinesPage? routines;
    private Setup shown = (Setup)(-1);
    private bool filling;

    public MainWindow(Assistant it, Prefs prefs)
    {
        (this.it, this.prefs) = (it, prefs);
        Title = "Eevee";
        SystemBackdrop = new MicaBackdrop();
        ExtendsContentIntoTitleBar = true;
        AppWindow.TitleBar.PreferredHeightOption = TitleBarHeightOption.Tall;
        search = new AutoSuggestBox { PlaceholderText = "Search chats", QueryIcon = new SymbolIcon(Symbol.Find), Width = 360, UpdateTextOnSelect = false };
        search.TextChanged += (_, e) => { if (e.Reason == AutoSuggestionBoxTextChangeReason.UserInput) it.Find(search.Text); };
        search.QuerySubmitted += (_, e) =>
        {
            var t = e.ChosenSuggestion is FrameworkElement { Tag: Talk picked } ? picked : e.ChosenSuggestion is null && it.Query.Length > 0 && it.Found.Count > 0 ? it.Found[0].Talk : null;
            if (t is null) return;
            search.Text = "";
            it.Find("");
            it.Open(t);
        };
        bar = new TitleBar { Title = "Eevee", IconSource = new ImageIconSource { ImageSource = new BitmapImage(new Uri(Path.Combine(AppContext.BaseDirectory, "Eevee.ico"))) }, IsPaneToggleButtonVisible = true, Content = search };
        nav = new NavigationView { IsBackButtonVisible = NavigationViewBackButtonVisible.Collapsed, IsPaneToggleButtonVisible = false, IsSettingsVisible = true, OpenPaneLength = 272, CompactModeThresholdWidth = 0, ExpandedModeThresholdWidth = 860, IsPaneOpen = prefs.Yes("sidebar", true), IsTitleBarAutoPaddingEnabled = false };
        bar.PaneToggleRequested += (_, _) => { nav.IsPaneOpen = !nav.IsPaneOpen; prefs.Set("sidebar", nav.IsPaneOpen); };
        nav.ItemInvoked += Picked;
        chat = new ChatPage(it);
        nav.Content = chat;
        all = new Grid { RowDefinitions = { new RowDefinition { Height = GridLength.Auto }, new RowDefinition() } };
        foreach (var (what, row) in new (FrameworkElement, int)[] { (bar, 0), (nav, 1), (over, 1), (notice, 1) }) { Grid.SetRow(what, row); all.Children.Add(what); }
        notice.Closed += (_, _) => notice.IsOpen = false;
        Content = all;
        SetTitleBar(bar);
        Theme(prefs.Text("theme", "system"));
        Keys();
        Size();
        it.Changed += Draw;
        it.OpensPart += p => { if (p is "settings" or "memory" or "spending" or "tools" or "skills") { it.Go(new Place.Settings()); if (p != "settings") settings?.Show(p); } else it.Go(p switch { "mail" => new Place.Mail(), "music" => new Place.Music(), "routines" => new Place.Routines(), _ => new Place.Chat() }); Front(); };
        Closed += (_, _) => { it.Changed -= Draw; Keep(); };
        Activated += (_, a) => Seen = a.WindowActivationState != WindowActivationState.Deactivated;
        Draw(Part.All);
    }

    public FrameworkElement Root => all;
    public bool Seen { get; private set; }
    public ChatPage Chat => chat;
    public SettingsPage? Settings => settings;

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
        On(VirtualKey.N, VirtualKeyModifiers.Control, () => { it.NewChat(); chat.Focus(); });
        On(VirtualKey.K, VirtualKeyModifiers.Control, () => search.Focus(FocusState.Keyboard));
        On((VirtualKey)188, VirtualKeyModifiers.Control, () => it.Go(new Place.Settings()));
        On(VirtualKey.B, VirtualKeyModifiers.Control, () => nav.IsPaneOpen = !nav.IsPaneOpen);
    }

    private void Picked(NavigationView _, NavigationViewItemInvokedEventArgs e)
    {
        if (filling) return;
        if (e.IsSettingsInvoked) it.Go(new Place.Settings());
        else if (e.InvokedItemContainer?.Tag is Talk t) it.Open(it.Talks.FirstOrDefault(x => x.Id == t.Id) ?? t);
        else if (e.InvokedItemContainer?.Tag is "new") { it.NewChat(); chat.Focus(); }
        else if (e.InvokedItemContainer?.Tag is "more") it.Older();
        else if (e.InvokedItemContainer?.Tag is Place to) it.Go(to);
    }

    private void Draw(Part what)
    {
        if (what.HasFlag(Part.Setup) || shown != it.Setup) Stage();
        if (what.HasFlag(Part.Place)) { nav.Content = it.Place switch { Place.Settings => settings ??= new SettingsPage(it, this, prefs), Place.Mail => mail ??= new MailPage(it), Place.Music => music ??= new MusicPage(it), Place.Routines => routines ??= new RoutinesPage(it), _ => (UIElement)chat }; }
        if ((what & (Part.Talks | Part.Place | Part.Chat)) != 0) List(what.HasFlag(Part.Talks));
        if (what.HasFlag(Part.Found))
            search.ItemsSource = it.Query.Length == 0 ? null : it.Found.Count == 0 ? new List<FrameworkElement> { Look.Text("Nothing found", "Quiet") } : it.Found.Take(12).Select(f => { var row = Look.Stack(1, Look.Text(f.Talk.Title, "Body", 1), f.Text.Length > 0 ? Look.Text(f.Text, "Small", 1) : null); row.Tag = f.Talk; return (FrameworkElement)row; }).ToList();
        if (what.HasFlag(Part.Notice))
        {
            (notice.Severity, notice.Message) = (it.IsProblem ? InfoBarSeverity.Error : InfoBarSeverity.Informational, it.Notice ?? "");
            notice.IsOpen = it.Notice is not null;
        }
    }

    private void Stage()
    {
        shown = it.Setup;
        var ready = it.Setup == Setup.Ready;
        (nav.Visibility, search.Visibility, bar.IsPaneToggleButtonVisible) = (ready ? Visibility.Visible : Visibility.Collapsed, ready ? Visibility.Visible : Visibility.Collapsed, ready);
        over.Visibility = ready ? Visibility.Collapsed : Visibility.Visible;
        if (ready) { over.Content = null; chat.Focus(); return; }
        if (it.Setup == Setup.NeedsKeys) { if (over.Content is not SetupPage) over.Content = new SetupPage(it); return; }
        var flower = new Flower(96) { Phase = it.Setup == Setup.Starting ? Phase.Thinking : Phase.Asleep };
        var said = it.Setup == Setup.Failed ? Look.Stack(20, flower, Middle(Look.Text(it.Why)), Middle(Look.Press("Try again", () => _ = it.Retry(), true)), it.Vault is { On: true, IsOpen: false } v ? Middle(Look.Press("Paste keys on this PC", () => App.Try(async () => { if (await Sure("Paste every key again?", "Eevee stops using the keys on your Cloudflare, and asks for each one on this PC.", "Stop using Cloudflare")) v.StartAgain(); }))) : null) : Look.Stack(20, flower);
        (said.HorizontalAlignment, said.VerticalAlignment, said.MaxWidth) = (HorizontalAlignment.Center, VerticalAlignment.Center, 440);
        over.Content = said;
    }

    private static T Middle<T>(T e) where T : FrameworkElement { e.HorizontalAlignment = HorizontalAlignment.Center; if (e is TextBlock t) t.TextAlignment = TextAlignment.Center; return e; }

    private void List(bool anew)
    {
        filling = true;
        if (anew || nav.MenuItems.Count == 0)
        {
            nav.MenuItems.Clear();
            nav.MenuItems.Add(new NavigationViewItem { Content = "New chat", Icon = Look.Glyph("\uE70F"), Tag = "new", SelectsOnInvoked = false });
            foreach (var (name, glyph, to) in new (string, string, Place)[] { ("Mail", "\uE715", new Place.Mail()), ("Music", "\uE8D6", new Place.Music()), ("Routines", "\uE823", new Place.Routines()) }) nav.MenuItems.Add(new NavigationViewItem { Content = name, Icon = Look.Glyph(glyph), Tag = to });
            foreach (var (name, talks) in Talk.Grouped(it.Talks, DateOnly.FromDateTime(DateTime.Now)))
            {
                nav.MenuItems.Add(new NavigationViewItemHeader { Content = name });
                foreach (var t in talks) nav.MenuItems.Add(Item(t));
            }
            if (it.MoreTalks) nav.MenuItems.Add(new NavigationViewItem { Content = "Older chats", Icon = Look.Glyph("\uE81C"), Tag = "more", SelectsOnInvoked = false });
        }
        var open = it.Place is Place.Past p ? p.Id : it.Place is Place.Chat ? it.CurrentTalk : null;
        nav.SelectedItem = it.Place is Place.Settings ? nav.SettingsItem : nav.MenuItems.OfType<NavigationViewItem>().FirstOrDefault(i => i.Tag is Talk t && t.Id == open || i.Tag is Place at && at == it.Place);
        filling = false;
    }

    private NavigationViewItem Item(Talk t)
    {
        var item = new NavigationViewItem { Content = t.Title, Icon = Look.Glyph(t.Pinned ? "\uE718" : "\uE8BD"), Tag = t };
        ToolTipService.SetToolTip(item, $"{t.Title}\n{t.Started.LocalDateTime:f}");
        MenuFlyoutItem Do(string name, string glyph, Action act) { var i = new MenuFlyoutItem { Text = name, Icon = Look.Glyph(glyph) }; i.Click += (_, _) => act(); return i; }
        item.ContextFlyout = new MenuFlyout { Items = { Do(t.Pinned ? "Unpin" : "Pin", t.Pinned ? "\uE77A" : "\uE718", () => it.Pin(t)), Do("Rename", "\uE8AC", () => App.Try(() => Rename(t))), new MenuFlyoutSeparator(), Do("Delete", "\uE74D", () => App.Try(() => Delete(t))) } };
        return item;
    }

    private async Task Rename(Talk t)
    {
        var box = new TextBox { Text = t.Title };
        box.SelectAll();
        AutomationProperties.SetName(box, "Name");
        var ask = new ContentDialog { XamlRoot = all.XamlRoot, RequestedTheme = all.ActualTheme, Title = "Rename chat", Content = box, PrimaryButtonText = "Rename", CloseButtonText = "Cancel", DefaultButton = ContentDialogButton.Primary };
        if (await ask.ShowAsync() == ContentDialogResult.Primary) it.Rename(t, box.Text);
    }

    private async Task Delete(Talk t) { if (await Sure($"Delete “{t.Title}”?", "It goes from this PC. You can’t undo this.", "Delete chat")) it.Delete(t); }

    public async Task<bool> Sure(string title, string text, string yes)
    {
        var ask = new ContentDialog { XamlRoot = all.XamlRoot, RequestedTheme = all.ActualTheme, Title = title, Content = Look.Text(text), PrimaryButtonText = yes, CloseButtonText = "Cancel", DefaultButton = ContentDialogButton.Close };
        return await ask.ShowAsync() == ContentDialogResult.Primary;
    }
}
