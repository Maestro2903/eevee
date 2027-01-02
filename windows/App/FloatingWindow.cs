using Microsoft.UI.Dispatching;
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

internal sealed partial class FloatingWindow : Slab
{
    private const double Wide = 456, Most = 404, Space = 116, Gap = 10, Edge = 12;
    private readonly Assistant it;
    private readonly Prefs prefs;
    private readonly Orb orb;
    private readonly Button self;
    private readonly Flower flower = new(Orb.Body);
    private readonly Slab pill;
    private readonly StackPanel side, cards = new(), stack;
    private readonly Border said, use, teach, types, rest;
    private readonly TextBlock words = Look.Text("", "Medium", 3), ruler = Look.Text("", "Medium", 3), used = Look.Text("", "Medium", 2), lesson = Look.Text("");
    private readonly Button next, player;
    private readonly TypingBubble typing;
    private readonly ScrollViewer scroll;
    private readonly Dictionary<string, (Card Of, CardView View, Border Held)> drawn = [];
    private readonly DispatcherQueueTimer calm, leaves;
    private Part due;
    private float stood;
    private double grown;
    private (double X, double Y) spot;
    private bool on, over, near, writes, waits;

    public FloatingWindow(Assistant it, Prefs prefs, Action open) : base("Eevee")
    {
        (this.it, this.prefs) = (it, prefs);
        spot = (prefs.Number("orbX", 1), prefs.Number("orbY", 0));
        self = new Button { Style = Look.Style("Bare"), Content = flower, Width = Orb.Body, Height = Orb.Body, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 10, 0, 10), Visibility = Visibility.Collapsed };
        self.Click += (_, _) => Press();

        player = Look.Icon("music_note_2", "Open Music", () => { it.Go(new Place.Music()); open(); }, 16);
        side = Look.Side(2, Look.Icon("chat", "Type to Eevee", () => Types(!writes), 16), player, Look.Icon("window", "Open Eevee’s window", open, 16), Look.Icon("dismiss", "Close", Leave, 16));
        side.Padding = new Thickness(4);
        side.PointerEntered += (_, _) => Near(true, true);
        side.PointerExited += (_, _) => Near(true, false);
        pill = new Slab("Eevee’s buttons", false);
        pill.Fill(side);

        foreach (var t in new[] { words, ruler }) (t.FontSize, t.LineHeight, t.TextAlignment) = (15, 22, TextAlignment.Center);
        (words.HorizontalAlignment, used.VerticalAlignment) = (HorizontalAlignment.Center, VerticalAlignment.Center);
        said = Look.Boxed("Part", words, new Thickness(18, 11, 18, 11));
        said.Tapped += (_, _) => { if (it.Fixable is not { } wrong) return; it.Correct(wrong); Types(true); };
        use = Look.Boxed("Part", Look.Spread(14, (used, true), (Look.Press("Stop", () => App.Reach?.StopHands()), false)), new Thickness(18, 8, 8, 8));
        next = Look.Press("Next", () => App.Reach?.Board?.Next(), true);
        teach = Look.Boxed("Part", Look.Stack(12, lesson, Look.Side(8, next, Look.Press("Stop", () => App.Reach?.Board?.Stop()))), new Thickness(18, 14, 18, 16));
        typing = new TypingBubble(it, () => Types(false));
        types = Look.Boxed("Part", typing);
        var every = Look.Press("Close all", it.CloseAll);
        every.HorizontalAlignment = HorizontalAlignment.Center;
        rest = Look.Boxed("Part", every, new Thickness(12, 10, 12, 10));
        stack = Look.Stack(0, self, said, use, types, teach, cards, rest);
        cards.ChildrenTransitions = [new ContentThemeTransition { HorizontalOffset = 0, VerticalOffset = 0 }];
        scroll = new ScrollViewer { Content = stack, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden, HorizontalScrollMode = ScrollMode.Disabled };
        AutomationProperties.SetAccessibilityView(ruler, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
        Fill(new Grid { Children = { new Microsoft.UI.Xaml.Controls.Canvas { Opacity = 0, IsHitTestVisible = false, Children = { ruler } }, scroll } });

        cards.LayoutUpdated += (_, _) => { if (cards.ActualOffset.Y is var y && Math.Abs(y - stood) > 0.5) { stood = y; ApprovalView.Moved(); } };
        foreach (var e in new FrameworkElement[] { stack, side }) { e.SizeChanged += (_, _) => Fit(); e.Loaded += (_, _) => e.XamlRoot.Changed += (_, _) => Fit(); }
        stack.PointerEntered += (_, _) => it.Hold(true);
        stack.PointerExited += (_, _) => it.Hold(false);
        var esc = new KeyboardAccelerator { Key = Windows.System.VirtualKey.Escape };
        esc.Invoked += (_, e) => { e.Handled = true; if (writes) Types(false); else if (it.Talking) it.EndTalk(); else foreach (var id in it.Floating.ToList()) it.PutDown(id); };
        scroll.KeyboardAccelerators.Add(esc);
        scroll.KeyboardAcceleratorPlacementMode = KeyboardAcceleratorPlacementMode.Hidden;
        AppWindow.Closing += (_, e) => { e.Cancel = true; Leave(); };
        pill.AppWindow.Closing += (_, e) => { e.Cancel = true; pill.Down(); };

        calm = DispatcherQueue.CreateTimer();
        (calm.Interval, calm.IsRepeating) = (TimeSpan.FromMilliseconds(100), false);
        calm.Tick += (_, _) => { if (due == 0) return; var what = due; due = 0; calm.Start(); Draw(what); };
        leaves = DispatcherQueue.CreateTimer();
        (leaves.Interval, leaves.IsRepeating) = (TimeSpan.FromMilliseconds(260), false);
        leaves.Tick += (_, _) => { if (over || near) return; pill.Down(); };
        orb = new Orb(DispatcherQueue);
        orb.Pressed += Press;
        orb.Dragged += Drag;
        orb.Dropped += () => { prefs.Set("orbX", spot.X); prefs.Set("orbY", spot.Y); Fit(); };
        orb.Hovered += now => Near(false, now);
        orb.Redo += Fit;
        orb.Failed += () => { Lone(); Draw(Part.Voice); };
        if (!orb.Works) Lone();
        Mine(orb.Handle);
        it.Changed += Heard;
    }

    private static void Mine(nint window) { if (window != 0) Eyes.Mine.Add(window); }
    public void Theme(ElementTheme which) { Dress(which); pill.Dress(which); }
    private void Lone() { if (stack.Children.Contains(side)) return; pill.Down(); pill.Fill(new Grid()); stack.Children.Insert(1, side); side.HorizontalAlignment = HorizontalAlignment.Center; }
    private bool Present => it.Overlaid || it.Using.Length > 0 || writes;
    private void Leave() { writes = false; if (it.Talking) it.EndTalk(); foreach (var id in it.Floating.ToList()) it.PutDown(id); Draw(Part.Voice); }
    private void Press() { if (it.Phase == Phase.Speaking) it.Interrupt(); else it.Toggle(); }

    private void Types(bool now)
    {
        writes = now;
        if (!now && it.Correcting is not null) it.Correct(null);
        Draw(Part.Voice);
        if (!now) return;
        Activate();
        typing.Focus();
    }

    private void Near(bool buttons, bool now)
    {
        if (buttons) near = now; else over = now;
        if (over || near) { leaves.Stop(); if (on && Present && orb.Works) { Place(); pill.Up(); } } else leaves.Start();
    }

    private void Drag(PointInt32 at)
    {
        var area = DisplayArea.GetFromPoint(at, DisplayAreaFallback.Nearest).WorkArea;
        spot = (Math.Clamp((at.X - area.X) / (double)Math.Max(1, area.Width), 0, 1), Math.Clamp((at.Y - area.Y) / (double)Math.Max(1, area.Height), 0, 1));
        screen = area;
        Place();
    }

    private void Heard(Part what)
    {
        if ((what & (Part.Voice | Part.Phase | Part.Cards | Part.Chat | Part.Music)) == 0) return;
        Feel();
        if (calm.IsRunning) { due |= what; return; }
        calm.Start();
        Draw(what);
    }

    private void Feel()
    {
        var phase = it.Using.Length > 0 && it.Phase == Phase.Asleep ? Phase.Working : it.Phase;
        var name = it.Phase == Phase.Speaking ? "Interrupt Eevee" : it.Talking ? "Stop talking" : "Talk to Eevee";
        if (orb.Works) { orb.Be(phase, it.Feels, name); return; }
        (flower.Feels, flower.Phase) = (it.Feels, phase);
        AutomationProperties.SetName(self, name);
    }

    private void Draw(Part _)
    {
        Feel();
        if (!it.Shown && !writes)
        {
            if (!on) return;
            on = false;
            orb.Show(false);
            pill.Down();
            Down();
            cards.Children.Clear();
            drawn.Clear();
            (grown, screen) = (0, null);
            return;
        }
        static Visibility If(bool yes) => yes ? Visibility.Visible : Visibility.Collapsed;
        player.Visibility = If(it.Track is not null);
        self.Visibility = If(Present && !orb.Works);
        side.Visibility = If(orb.Works || Present);
        var caption = it.Overlaid && !writes ? it.Caption : "";
        (said.Visibility, words.Text, ruler.Text) = (If(caption.Length > 0), caption, caption);
        if (caption.Length == 0) grown = 0;
        (use.Visibility, used.Text) = (If(it.Using.Length > 0), $"Using {it.Using}. Esc stops it.");
        types.Visibility = If(writes);
        if (writes) typing.Draw();
        (teach.Visibility, lesson.Text) = (If(it.Teaching.Length > 0), it.Teaching);
        next.Visibility = If(App.Reach?.Board?.Lesson is { Finished: false, Looking: false });
        Cards();
        var first = true;
        foreach (var e in new[] { said, use, types, teach }.Concat(cards.Visibility == Visibility.Visible ? cards.Children.OfType<Border>() : []).Append(rest))
        {
            if (e.Visibility == Visibility.Collapsed) continue;
            var line = new Thickness(0, first ? 0 : 1, 0, 0);
            if (e.BorderThickness != line) e.BorderThickness = line;
            first = false;
        }
        (on, holds) = (true, !first || self.Visibility == Visibility.Visible);
        Place();
        if (holds) Up(); else Down();
        if (!Present) pill.Down();
    }

    private bool holds;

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
            var held = Look.Boxed("Part", new Grid { Children = { view } });
            if (!card.Waits) ((Grid)held.Child).Children.Add(Ends(card.Id));
            drawn[card.Id] = (card, view, held);
            cards.Children.Insert(Math.Min(i, cards.Children.Count), held);
        }
        cards.Visibility = want.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        rest.Visibility = want.Count > 1 ? Visibility.Visible : Visibility.Collapsed;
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

    private RectInt32? screen;
    private RectInt32 Area() => screen ??= (GetCursorPos(out var at) ? DisplayArea.GetFromPoint(at, DisplayAreaFallback.Nearest) : DisplayArea.Primary).WorkArea;

    private void Fit()
    {
        if (waits || !on) return;
        waits = true;
        DispatcherQueue.TryEnqueue(() => { waits = false; if (on) { if (screen is { } s) screen = DisplayArea.GetFromPoint(new PointInt32(s.X + s.Width / 2, s.Y + s.Height / 2), DisplayAreaFallback.Nearest).WorkArea; Place(); } });
    }

    private double Widest()
    {
        if (cards.Visibility == Visibility.Visible || writes) return Wide;
        var w = self.Visibility == Visibility.Visible ? Orb.Body + 40 : 0;
        if (teach.Visibility == Visibility.Visible) w = Math.Max(w, 400);
        if (use.Visibility == Visibility.Visible) w = Math.Max(w, 360);
        if (said.Visibility == Visibility.Collapsed) return w;
        ruler.MaxWidth = Most;
        ruler.Measure(new Size(Most, double.PositiveInfinity));
        grown = Math.Max(grown, Math.Min(Most, Math.Ceiling((ruler.DesiredSize.Width + 4) / 48) * 48) + 36);
        return Math.Max(w, grown);
    }

    private void Place()
    {
        var (area, present) = (Area(), Present);
        var scale = Eyes.Zoom(area);
        var half = Space / 2 * scale;
        var x = area.X + Math.Clamp(spot.X * area.Width, half, area.Width - half);
        var y = area.Y + Math.Clamp(spot.Y * area.Height, half, area.Height - half);
        orb.At(new PointInt32((int)Math.Round(x), (int)Math.Round(y)), scale);
        orb.Show(present && orb.Works);
        var (edge, round, below) = (Edge * scale, (Orb.Body / 2 + Gap) * scale, y < area.Y + area.Height / 2.0);

        side.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        var (long_, high) = (Math.Ceiling(side.DesiredSize.Width * scale), Math.Ceiling(side.DesiredSize.Height * scale));
        if (orb.Works && long_ > 0) pill.Lay(new RectInt32((int)Math.Round(x > area.X + area.Width / 2.0 ? x - round - long_ : x + round), (int)Math.Round(y - high / 2), (int)long_, (int)high));

        if (!holds) return;
        var wide = Widest();
        if (stack.Width != wide) stack.Width = wide;
        stack.Measure(new Size(wide, double.PositiveInfinity));
        var room = present && orb.Works ? (below ? area.Y + area.Height - y : y - area.Y) - round - edge : area.Height - 2 * edge;
        var (w, h) = (Math.Ceiling(wide * scale), Math.Ceiling(Math.Clamp(stack.DesiredSize.Height * scale, 40 * scale, Math.Max(200 * scale, room))));
        var left = Math.Clamp(x - w / 2, area.X + edge, Math.Max(area.X + edge, area.X + area.Width - w - edge));
        var top = present && orb.Works ? below ? y + round : y - round - h : below ? area.Y + edge : area.Y + area.Height - edge - h;
        if (Lay(new RectInt32((int)Math.Round(left), (int)Math.Round(Math.Clamp(top, area.Y, Math.Max(area.Y, area.Y + area.Height - h))), (int)w, (int)h)) && !below && cards.Visibility == Visibility.Visible) ApprovalView.Moved();
    }

    public void Pose(bool hover, bool typed) { Near(false, hover); if (typed != writes) Types(typed); if (!hover) pill.Down(); }
    public void Quit() { it.Changed -= Heard; calm.Stop(); leaves.Stop(); orb.Quit(); pill.Close(); Close(); }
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
        Content = Look.Stack(0, top, scroll, fixing, field);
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
