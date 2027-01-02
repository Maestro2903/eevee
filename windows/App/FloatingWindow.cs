using System.Runtime.InteropServices;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Windows.Foundation;
using Windows.Graphics;

namespace Eevee;

internal sealed partial class FloatingWindow : Window
{
    private const double Wide = 496, Space = 116, Body = 76, Reach = 10, Edge = 20;
    private readonly Assistant it;
    private readonly Prefs prefs;
    private readonly Flower flower = new(Body);
    private readonly Button orb;
    private readonly StackPanel side, cards = new() { Spacing = 12 }, stack;
    private readonly Grid room = new(), presence = new() { Background = new SolidColorBrush(Look.Of(0)), HorizontalAlignment = HorizontalAlignment.Left, Height = Space };
    private readonly Border said, use, teach;
    private readonly TextBlock words = Look.Text("", "Medium", 3), used = Look.Text("", "Medium", 2), lesson = Look.Text("");
    private readonly Button next, player, every;
    private readonly TypingBubble typing;
    private readonly ScrollViewer scroll;
    private readonly Dictionary<string, (Card Of, CardView View, Border Held)> drawn = [];
    private PointInt32? pressed;
    private float stood;
    private (double X, double Y) spot;
    private bool on, near, moved, types, waits;

    public FloatingWindow(Assistant it, Prefs prefs, Action open)
    {
        (this.it, this.prefs) = (it, prefs);
        spot = (prefs.Number("orbX", 1), prefs.Number("orbY", 0));
        Title = "Eevee";
        SystemBackdrop = new Clear();
        var p = OverlappedPresenter.Create();
        p.SetBorderAndTitleBar(false, false);
        (p.IsAlwaysOnTop, p.IsResizable, p.IsMaximizable, p.IsMinimizable) = (true, false, false, false);
        AppWindow.SetPresenter(p);
        AppWindow.IsShownInSwitchers = false;

        orb = new Button { Style = Look.Style("Bare"), Content = flower, Width = Body, Height = Body, VerticalAlignment = VerticalAlignment.Center };
        orb.Click += (_, _) => { if (moved) return; if (it.Phase == Phase.Speaking) it.Interrupt(); else it.Toggle(); };
        orb.AddHandler(UIElement.PointerPressedEvent, new PointerEventHandler((_, _) => { if (GetCursorPos(out var at)) (pressed, moved) = (at, false); }), true);
        orb.AddHandler(UIElement.PointerMovedEvent, new PointerEventHandler((_, _) => Drag()), true);
        orb.AddHandler(UIElement.PointerReleasedEvent, new PointerEventHandler((_, _) => Dropped()), true);
        player = Small("music_note_2", "Open Music", () => { it.Go(new Place.Music()); open(); });
        side = Look.Side(8, Small("chat", "Type to Eevee", () => Types(!types)), player, Small("window", "Open Eevee’s window", open), Small("dismiss", "Close", Leave));
        (side.VerticalAlignment, side.Opacity, side.OpacityTransition) = (VerticalAlignment.Center, 0, new ScalarTransition { Duration = TimeSpan.FromMilliseconds(150) });
        presence.ColumnSpacing = 6;
        presence.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        presence.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        presence.Children.Add(side);
        presence.Children.Add(orb);
        presence.PointerEntered += (_, _) => Near(true);
        presence.PointerExited += (_, _) => Near(false);

        (words.FontSize, words.LineHeight) = (15, 22);
        said = Look.Boxed("Glass", words, new Thickness(18, 10, 18, 10));
        (said.CornerRadius, said.MaxWidth) = (new CornerRadius(22), 400);
        said.Tapped += (_, _) => { if (it.Fixable is not { } wrong) return; it.Correct(wrong); Types(true); };
        use = Look.Boxed("Glass", Look.Spread(14, (used, true), (Look.Press("Stop", () => App.Reach?.StopHands()), false)), new Thickness(18, 8, 8, 8));
        use.CornerRadius = new CornerRadius(26);
        next = Look.Press("Next", () => App.Reach?.Board?.Next(), true);
        teach = Look.Boxed("Glass", Look.Stack(12, lesson, Look.Side(8, next, Look.Press("Stop", () => App.Reach?.Board?.Stop()))), new Thickness(18, 14, 18, 16));
        typing = new TypingBubble(it, () => Types(false)) { Visibility = Visibility.Collapsed };
        every = Look.Press("Close all", it.CloseAll);
        every.Visibility = Visibility.Collapsed;
        stack = Look.Stack(12, said, use, typing, teach, cards, every);
        stack.Padding = new Thickness(Edge, 4, Edge, 4);
        cards.ChildrenTransitions = [new ContentThemeTransition { HorizontalOffset = 0, VerticalOffset = 0 }];
        scroll = new ScrollViewer { Content = stack, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden, HorizontalScrollMode = ScrollMode.Disabled };
        room.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        room.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        room.Width = Wide;
        room.HorizontalAlignment = HorizontalAlignment.Left;
        room.VerticalAlignment = VerticalAlignment.Top;
        room.Children.Add(scroll);
        room.Children.Add(presence);
        Content = new Grid { Children = { room } };
        cards.LayoutUpdated += (_, _) => { if (cards.ActualOffset.Y is var y && Math.Abs(y - stood) > 0.5) { stood = y; ApprovalView.Moved(); } };
        stack.SizeChanged += (_, _) => Fit();
        stack.PointerEntered += (_, _) => it.Hold(true);
        stack.PointerExited += (_, _) => it.Hold(false);
        var esc = new KeyboardAccelerator { Key = Windows.System.VirtualKey.Escape };
        esc.Invoked += (_, e) => { e.Handled = true; if (types) Types(false); else if (it.Talking) it.EndTalk(); else foreach (var id in it.Floating) it.PutDown(id); };
        room.KeyboardAccelerators.Add(esc);
        room.KeyboardAcceleratorPlacementMode = KeyboardAcceleratorPlacementMode.Hidden;
        AppWindow.Closing += (_, e) => { e.Cancel = true; Leave(); };
        it.Changed += Draw;
    }

    [DllImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] private static extern bool GetCursorPos(out PointInt32 at);
    [DllImport("user32.dll")] private static extern uint GetDpiForWindow(nint window);
    private nint Handle => WinRT.Interop.WindowNative.GetWindowHandle(this);
    private double Scale => GetDpiForWindow(Handle) / 96.0;

    private static Button Small(string icon, string name, Action act)
    {
        var b = Look.Icon(icon, name, act, 16);
        b.Style = Look.Style("Float");
        return b;
    }

    public void Theme(ElementTheme which) => room.RequestedTheme = which;
    private bool Present => it.Overlaid || it.Using.Length > 0 || types;
    private void Leave() { types = false; if (it.Talking) it.EndTalk(); foreach (var id in it.Floating.ToList()) it.PutDown(id); Draw(Part.Voice); }

    private void Types(bool now)
    {
        types = now;
        if (!now && it.Correcting is not null) it.Correct(null);
        Draw(Part.Voice);
        if (!now) return;
        Activate();
        typing.Focus();
    }

    private void Near(bool now)
    {
        near = now;
        side.Opacity = now ? 1 : 0;
        Cut();
    }

    private void Dropped()
    {
        pressed = null;
        if (!moved) return;
        prefs.Set("orbX", spot.X);
        prefs.Set("orbY", spot.Y);
    }

    private void Drag()
    {
        if (pressed is not { } from || !GetCursorPos(out var at)) return;
        if (!moved && Math.Abs(at.X - from.X) + Math.Abs(at.Y - from.Y) < 6 * Scale) return;
        moved = true;
        var area = DisplayArea.GetFromPoint(at, DisplayAreaFallback.Nearest).WorkArea;
        spot = (Math.Clamp((at.X - area.X) / (double)Math.Max(1, area.Width), 0, 1), Math.Clamp((at.Y - area.Y) / (double)Math.Max(1, area.Height), 0, 1));
        Place(area);
    }

    private void Draw(Part what)
    {
        if ((what & (Part.Voice | Part.Phase | Part.Cards | Part.Chat | Part.Music)) == 0) return;
        flower.Feels = it.Feels;
        flower.Phase = it.Using.Length > 0 && it.Phase == Phase.Asleep ? Phase.Working : it.Phase;
        if (!it.Shown && !types) { if (on) { on = false; AppWindow.Hide(); cards.Children.Clear(); drawn.Clear(); } return; }
        static Visibility If(bool yes) => yes ? Visibility.Visible : Visibility.Collapsed;
        AutomationProperties.SetName(orb, it.Phase == Phase.Speaking ? "Interrupt Eevee" : it.Talking ? "Stop talking" : "Talk to Eevee");
        presence.Visibility = If(Present);
        player.Visibility = If(it.Track is not null);
        (said.Visibility, words.Text) = (If(it.Overlaid && it.Caption.Length > 0 && !types), it.Caption);
        (use.Visibility, used.Text) = (If(it.Using.Length > 0), $"Using {it.Using}. Esc stops it.");
        used.VerticalAlignment = VerticalAlignment.Center;
        typing.Visibility = If(types);
        if (types) typing.Draw();
        (teach.Visibility, lesson.Text) = (If(it.Teaching.Length > 0), it.Teaching);
        next.Visibility = If(App.Reach?.Board?.Lesson is { Finished: false, Looking: false });
        Cards();
        Fit();
        if (on) return;
        on = true;
        AppWindow.Show(false);
        Fit();
    }

    private void Cards()
    {
        var want = it.Floating.Where(it.Cards.ContainsKey).ToList();
        if (!want.ToHashSet().SetEquals(drawn.Keys)) ApprovalView.Moved();
        foreach (var gone in drawn.Keys.Except(want).ToList()) { cards.Children.Remove(drawn[gone].Held); drawn.Remove(gone); }
        for (var i = 0; i < want.Count; i++)
        {
            var card = it.Cards[want[i]];
            if (drawn.TryGetValue(card.Id, out var old))
            {
                if (!ReferenceEquals(old.Of, card)) { old.View.Show(card); if (!card.Waits && old.Held.Child is Grid { Children.Count: 1 } bare) bare.Children.Add(Ends(card.Id)); drawn[card.Id] = old with { Of = card }; }
                continue;
            }
            var view = new CardView(it, card, true);
            var held = Look.Boxed("Glass", new Grid { Children = { view } });
            if (!card.Waits) ((Grid)held.Child).Children.Add(Ends(card.Id));
            drawn[card.Id] = (card, view, held);
            cards.Children.Insert(Math.Min(i, cards.Children.Count), held);
        }
        cards.Visibility = want.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        every.Visibility = want.Count > 1 ? Visibility.Visible : Visibility.Collapsed;
    }

    private StackPanel Ends(string id)
    {
        var pin = Look.Icon(it.Pinned(id) ? "pin_off" : "pin", "Keep on screen", () => { }, 15);
        pin.Click += (_, _) => { it.PinCard(id); ((FontIcon)pin.Content).Glyph = Icons.Of[it.Pinned(id) ? "pin_off" : "pin"]; AutomationProperties.SetName(pin, it.Pinned(id) ? "Unpin" : "Keep on screen"); };
        var all = Look.Side(0, pin, Look.Icon("dismiss", "Close", () => it.PutDown(id), 15));
        foreach (var b in all.Children.OfType<Button>()) (b.Width, b.Height) = (30, 30);
        (all.HorizontalAlignment, all.VerticalAlignment, all.Margin) = (HorizontalAlignment.Right, VerticalAlignment.Top, new Thickness(0, 8, 8, 0));
        return all;
    }

    private RectInt32 Area() => (on ? DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Nearest) : GetCursorPos(out var at) ? DisplayArea.GetFromPoint(at, DisplayAreaFallback.Nearest) : DisplayArea.Primary).WorkArea;

    private void Fit()
    {
        if (waits) return;
        waits = true;
        DispatcherQueue.TryEnqueue(() => { waits = false; Place(Area()); });
    }

    private void Place(RectInt32 area)
    {
        var (scale, present) = (Scale, Present);
        var half = Space / 2 * scale;
        var x = area.X + Math.Clamp(spot.X * area.Width, half, area.Width - half);
        var y = area.Y + Math.Clamp(spot.Y * area.Height, half, area.Height - half);
        var w = Math.Min(Wide * scale, area.Width);
        var left = Math.Clamp(x - w / 2, area.X, Math.Max(area.X, area.X + area.Width - w));
        var (at, below) = ((x - left) / scale, y < area.Y + area.Height / 2.0);
        var align = at > Wide * 0.66 ? HorizontalAlignment.Right : at < Wide * 0.34 ? HorizontalAlignment.Left : HorizontalAlignment.Center;
        foreach (var e in new FrameworkElement[] { said, use, typing, teach, every }) e.HorizontalAlignment = align;
        (use.MaxWidth, teach.MaxWidth) = (420, 420);
        typing.Width = Wide - 2 * Edge;
        Grid.SetRow(presence, below ? 0 : 1);
        Grid.SetRow(scroll, below ? 1 : 0);
        var right = at > Wide / 2;
        Grid.SetColumn(side, right ? 0 : 1);
        Grid.SetColumn(orb, right ? 1 : 0);
        side.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        presence.Margin = new Thickness(Math.Max(0, at - Body / 2 - (right ? side.DesiredSize.Width + 6 : 0)), 0, 0, 0);
        scroll.Margin = new Thickness(0, below && present ? -Reach : 0, 0, !below && present ? -Reach : 0);
        scroll.MaxHeight = Math.Max(200, area.Height / scale - (present ? Space : 0) - 12);
        room.Measure(new Size(Wide, double.PositiveInfinity));
        var h = Math.Min(area.Height, Math.Max(40, room.DesiredSize.Height) * scale);
        var top = below ? y - half + (present ? 0 : 8 * scale) : y + half - h;
        var (wider, higher) = (AppWindow.Size.Width - AppWindow.ClientSize.Width, AppWindow.Size.Height - AppWindow.ClientSize.Height);
        AppWindow.MoveAndResize(new RectInt32((int)Math.Round(left) - wider / 2, (int)Math.Round(Math.Clamp(top, area.Y, Math.Max(area.Y, area.Y + area.Height - h))) - higher, (int)Math.Ceiling(w) + wider, (int)Math.Ceiling(h) + higher));
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, Cut);
    }

    private void Cut()
    {
        if (!on) return;
        var scale = Scale;
        var parts = new List<(RectInt32, int)>();
        void Add(FrameworkElement e, double round, double more = 1.5)
        {
            if (e.ActualWidth <= 0 || e.Visibility == Visibility.Collapsed) return;
            var at = e.TransformToVisual(room).TransformPoint(new Point(0, 0));
            parts.Add((new RectInt32((int)Math.Floor((at.X - more) * scale), (int)Math.Floor((at.Y - more) * scale), (int)Math.Ceiling((e.ActualWidth + 2 * more) * scale), (int)Math.Ceiling((e.ActualHeight + 2 * more) * scale)), (int)Math.Ceiling((round + more) * scale)));
        }
        if (presence.Visibility == Visibility.Visible) { Add(orb, Body / 2, 3); if (near) Add(side, 24, 6); }
        foreach (var e in new Border[] { said, use, teach }) Add(e, e.CornerRadius.TopLeft);
        Add(typing, 24);
        Add(every, every.CornerRadius.TopLeft);
        if (cards.Visibility == Visibility.Visible) foreach (var c in cards.Children.OfType<Border>()) Add(c, 24);
        Clear.Only(Handle, parts);
    }

    public void Pose(bool hover, bool typed) { Near(hover); Types(typed); }
    public void Quit() { it.Changed -= Draw; Close(); }
}

internal sealed partial class TypingBubble : UserControl
{
    private readonly Assistant it;
    private readonly TextBox box = new() { PlaceholderText = "Type to Eevee", AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MaxHeight = 140, FontSize = 15, BorderThickness = new Thickness(0), Padding = new Thickness(14, 8, 8, 8), MinHeight = 38 };
    private readonly StackPanel lines = new() { Spacing = 12, Padding = new Thickness(16, 4, 16, 8) };
    private readonly ScrollViewer scroll;
    private readonly Button send;
    private readonly Button which = new() { Style = Look.Style("Link"), Padding = new Thickness(0) };
    private readonly Grid fixing;
    private string shown = "";
    private string? correcting;
    private bool listing;

    public TypingBubble(Assistant it, Action close)
    {
        this.it = it;
        foreach (var n in new[] { "TextControlBackground", "TextControlBackgroundFocused", "TextControlBackgroundPointerOver" }) box.Resources[n] = new SolidColorBrush(Look.Of(0));
        box.Resources["TextControlBorderThemeThicknessFocused"] = new Thickness(0);
        AutomationProperties.SetName(box, "Type to Eevee");
        send = new Button { Style = Look.Style("Round"), Content = Look.Glyph("arrow_up", 17), Width = 32, Height = 32, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(0, 0, 3, 3), IsEnabled = false };
        AutomationProperties.SetName(send, "Send");
        send.Click += (_, _) => Send();
        box.TextChanged += (_, _) => send.IsEnabled = box.Text.Trim().Length > 0;
        box.PreviewKeyDown += (_, e) => { if (e.Key == Windows.System.VirtualKey.Enter && !Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(Windows.System.VirtualKey.Shift).HasFlag(Windows.UI.Core.CoreVirtualKeyStates.Down)) { e.Handled = true; Send(); } };
        which.Click += (_, _) => { listing = !listing && it.Talks.Count > 0; shown = ""; Draw(); };
        AutomationProperties.SetName(which, "Recent chats");
        var (what, stop) = (Look.Text("Fix what was misheard", "Small"), Look.Icon("dismiss", "Stop editing", () => it.Correct(null), 12));
        what.VerticalAlignment = VerticalAlignment.Center;
        fixing = Look.Spread(7, (Look.Glyph("edit", 14), false), (what, true), (stop, false));
        (fixing.Padding, fixing.Visibility) = (new Thickness(16, 0, 10, 0), Visibility.Collapsed);
        var top = Look.Spread(2, (which, true), (Look.Icon("compose", "New chat", () => { listing = false; it.NewChat(); }, 16), false), (Look.Icon("dismiss", "Close chat", close, 16), false));
        (top.Height, top.Padding) = (44, new Thickness(16, 0, 8, 0));
        scroll = new ScrollViewer { Content = lines, MaxHeight = 300, HorizontalScrollMode = ScrollMode.Disabled };
        var field = new Border { Style = Look.Style("Well"), CornerRadius = new CornerRadius(19), Padding = new Thickness(0), Margin = new Thickness(8), Child = Look.Spread(2, (box, true), (send, false)) };
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Content = Look.Boxed("Glass", Look.Stack(0, top, scroll, fixing, field));
    }

    public void Focus() => DispatcherQueue.TryEnqueue(() => box.Focus(FocusState.Programmatic));

    private void Send()
    {
        var text = box.Text.Replace("\r\n", "\n").Replace('\r', '\n');
        if (text.Trim().Length > 0 && it.Setup == Setup.Ready && it.Type(text)) box.Text = "";
    }

    public void Draw()
    {
        if (it.Correcting != correcting)
        {
            correcting = it.Correcting;
            fixing.Visibility = correcting is null ? Visibility.Collapsed : Visibility.Visible;
            box.Text = (correcting ?? "").Replace("\n", "\r");
            box.Select(box.Text.Length, 0);
        }
        var name = Look.Side(6, Look.Text(listing ? "Recent chats" : it.Talks.FirstOrDefault(t => t.Id == it.CurrentTalk)?.Title ?? "New chat", "Medium", 1), Look.Glyph("chevron_down", 13));
        if (name.Children[0] is TextBlock said) (said.FontSize, said.MaxWidth) = (13, 300);
        which.Content = name;
        if (listing)
        {
            if (shown == "list") return;
            shown = "list";
            lines.Children.Clear();
            foreach (var t in it.Talks.Take(8)) lines.Children.Add(new Line("chat", t.Title, () => { listing = false; it.Open(t); it.CarryOn(t.Id); }));
            scroll.Visibility = Visibility.Visible;
            return;
        }
        var all = it.Moments.Where(m => m.What is What.Mine or What.Eevee).TakeLast(6).ToList();
        var key = string.Join("|", all.Select(m => $"{m.Id}{(m.What is What.Eevee e ? e.Text.Length : 0)}")) + it.Phase;
        if (key == shown) return;
        shown = key;
        lines.Children.Clear();
        foreach (var m in all)
            if (m.What is What.Mine x) lines.Children.Add(Look.Boxed("Mine", Look.Text(x.Text)));
            else if (m.What is What.Eevee y) lines.Children.Add(Look.Chosen(y.Text));
        if (it.Phase is Phase.Thinking or Phase.Working) lines.Children.Add(Look.Text(it.Phase == Phase.Working ? "Working" : "Thinking", "Quiet"));
        scroll.Visibility = lines.Children.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        DispatcherQueue.TryEnqueue(() => scroll.ChangeView(null, scroll.ScrollableHeight, null, true));
    }
}
