using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;

namespace Eevee;

internal sealed partial class Sidebar : Grid
{
    public const double Wide = 260;
    private static readonly (string Name, string Icon, Place To)[] Places = [("Home", "home", new Place.Chat()), ("Mail", "mail", new Place.Mail()), ("Music", "music_note_2", new Place.Music()), ("Files", "folder", new Place.Files()), ("Routines", "routine", new Place.Routines())];
    private readonly Assistant it;
    private readonly MainWindow window;
    private readonly StackPanel places = new() { Spacing = 1 }, chats = new() { Spacing = 1, Padding = new Thickness(0, 0, 0, 24) };
    private readonly Dictionary<Place, Line> rows = [];
    private readonly Dictionary<int, Line> talks = [];
    private readonly Line me;
    private readonly TextBlock name = Look.Text("Eevee", "Medium", 1), state = Look.Text("", "Small", 1);
    private readonly Flower flower = new(32);
    private readonly MiniPlayer player;

    public Sidebar(Assistant it, MainWindow window, Action hide)
    {
        (this.it, this.window) = (it, window);
        var find = new Button { Style = Look.Style("Field"), Content = Look.Spread(8, (Look.Glyph("search", 16), false), (Plain("Search"), true), (Plain("Ctrl K", 12), false)), HorizontalContentAlignment = HorizontalAlignment.Stretch };
        find.Click += (_, _) => window.Search();
        AutomationProperties.SetName(find, "Search or ask anything");
        var fresh = Look.Icon("compose", "New chat (Ctrl N)", window.Fresh);
        fresh.Style = Look.Style("Disc");
        var top = Look.Spread(6, (find, true), (fresh, false));
        foreach (var (title, icon, to) in Places)
        {
            var row = rows[to] = new Line(icon, title, () => { if (to is Place.Chat) window.Fresh(); else it.Go(to); });
            places.Children.Add(row);
        }
        flower.VerticalAlignment = VerticalAlignment.Center;
        me = new Line(Look.Spread(10, (flower, false), (Look.Stack(0, name, state), true), (Look.Glyph("settings", 18), false)), "Settings", () => it.Go(new Place.Settings())) { Height = 52 };
        player = new MiniPlayer(it);
        var scroll = new ScrollViewer { Content = chats, HorizontalScrollMode = ScrollMode.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden };
        var below = Look.Stack(8, player, me);
        Padding = new Thickness(10, 48, 10, 10);
        RowSpacing = 12;
        foreach (var _ in new int[4]) RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        RowDefinitions[2].Height = new GridLength(1, GridUnitType.Star);
        foreach (var (e, at) in new (FrameworkElement, int)[] { (top, 0), (places, 1), (scroll, 2), (below, 3) }) { SetRow(e, at); Children.Add(e); }
        chats.ChildrenTransitions = [new RepositionThemeTransition()];
        it.Changed += Draw;
    }

    private static TextBlock Plain(string text, double size = 14) { var t = Look.Text(text, "Quiet", 1); t.FontSize = size; return t; }

    public void Draw(Part what)
    {
        if ((what & (Part.Talks)) != 0) Chats();
        if ((what & (Part.Place | Part.Chat | Part.Talks | Part.Mail | Part.Routines)) != 0) Mark();
        if ((what & (Part.Phase | Part.Voice | Part.Setup)) != 0)
        {
            (flower.Phase, flower.Feels) = (it.Phase, it.Feels);
            name.Text = it.Name.Length > 0 ? it.Name : "Eevee";
            state.Text = it.Talking || it.Phase != Phase.Asleep ? it.Phase switch { Phase.Thinking => "Thinking", Phase.Working => "Working", Phase.Speaking => "Speaking", _ => it.Muted ? "Muted" : "Listening" } : it.Ready ? "Say “Eevee”" : it.Wakes ? "Can’t hear you" : "Press to talk";
        }
        if ((what & (Part.Music | Part.Place | Part.Chat)) != 0) player.Visibility = it.Track is not null && it.Place is not Place.Music && !Home ? Visibility.Visible : Visibility.Collapsed;
    }

    private bool Home => it.Place is Place.Chat && it.Moments.Count == 0;

    private void Mark()
    {
        var open = it.Place is Place.Past p ? p.Id : it.Place is Place.Chat && it.Moments.Count > 0 ? it.CurrentTalk : null;
        foreach (var (to, row) in rows)
        {
            row.On = to is Place.Chat ? Home : to == it.Place;
            row.Count = to is Place.Mail ? it.Unread : to is Place.Routines ? it.Routines.Count(r => r.Unread) : 0;
        }
        foreach (var (id, row) in talks) row.On = id == open;
        me.On = it.Place is Place.Settings;
    }

    private void Chats()
    {
        chats.Children.Clear();
        talks.Clear();
        foreach (var (title, all) in new[] { ("Pinned", it.Talks.Where(t => t.Pinned)), ("Recents", it.Talks.Where(t => !t.Pinned)) })
        {
            if (!all.Any()) continue;
            var head = Plain(title, 13);
            head.FontWeight = Microsoft.UI.Text.FontWeights.Medium;
            AutomationProperties.SetHeadingLevel(head, AutomationHeadingLevel.Level2);
            FrameworkElement end = new Grid();
            if (title == "Recents")
            {
                var clear = new Button { Style = Look.Style("Link"), Content = "Delete all" };
                clear.Click += (_, _) => App.Try(async () => { if (await window.Sure("Delete every chat?", "They go from this PC and your phone. You can’t undo this. What Eevee remembers about you stays.", "Delete all chats")) it.DeleteAll(); });
                end = clear;
            }
            var row = Look.Spread(8, (head, true), (end, false));
            (row.Height, row.Margin) = (28, new Thickness(10, chats.Children.Count > 0 ? 14 : 0, 0, 2));
            chats.Children.Add(row);
            foreach (var t in all) chats.Children.Add(talks[t.Id] = Row(t));
        }
        if (it.MoreTalks) chats.Children.Add(new Line("clock", "Older chats", it.Older));
    }

    private Line Row(Talk t)
    {
        var row = new Line(Look.Text(t.Title, "Body", 1), t.Title, () => it.Open(it.Talks.FirstOrDefault(x => x.Id == t.Id) ?? t)) { Height = 34 };
        ToolTipService.SetToolTip(row, $"{t.Title}\n{t.Started.LocalDateTime:f}");
        MenuFlyoutItem Do(string title, string icon, Action act) { var i = new MenuFlyoutItem { Text = title, Icon = Look.Glyph(icon) }; i.Click += (_, _) => act(); return i; }
        MenuFlyout Menu() => new() { Items = { Do(t.Pinned ? "Unpin" : "Pin", t.Pinned ? "pin_off" : "pin", () => it.Pin(t)), Do("Rename", "edit", () => App.Try(() => window.Rename(t))), new MenuFlyoutSeparator(), Do("Delete", "delete", () => App.Try(() => window.Delete(t))) } };
        row.ContextFlyout = Menu();
        var more = Look.Icon("more_horizontal", $"More about {t.Title}", () => { }, 16);
        (more.Width, more.Height, more.Flyout) = (28, 28, Menu());
        row.Add(more);
        return row;
    }
}

internal sealed partial class Line : Grid
{
    private readonly Button press;
    private readonly TextBlock count = Look.Text("", "Small", 1);
    private readonly Border under = new() { Style = Look.Style("Chip"), Opacity = 0 };
    private readonly FontIcon? icon;
    private readonly TextBlock? text;

    public Line(string icon, string title, Action act) : this(new Grid(), title, act)
    {
        (this.icon, text) = (Look.Glyph(icon, 18), Look.Text(title, "Body", 1));
        count.VerticalAlignment = VerticalAlignment.Center;
        press.Content = Look.Spread(12, (this.icon, false), (text, true), (count, false));
        Height = 36;
    }

    public Line(FrameworkElement inside, string title, Action act)
    {
        press = new Button { Style = Look.Style("Row"), Padding = new Thickness(10, 0, 10, 0), Content = inside, HorizontalContentAlignment = HorizontalAlignment.Stretch, HorizontalAlignment = HorizontalAlignment.Stretch, VerticalAlignment = VerticalAlignment.Stretch };
        press.Click += (_, _) => act();
        AutomationProperties.SetName(press, title);
        under.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(140) };
        Children.Add(under);
        Children.Add(press);
    }

    public void Add(Button more)
    {
        (more.HorizontalAlignment, more.VerticalAlignment, more.Margin) = (HorizontalAlignment.Right, VerticalAlignment.Center, new Thickness(0, 0, 3, 0));
        Children.Add(more);
        Background = new SolidColorBrush(Look.Of(0));
        Look.Hovering(this, more);
        PointerEntered += (_, _) => press.Padding = new Thickness(10, 0, 34, 0);
        PointerExited += (_, _) => press.Padding = new Thickness(10, 0, 10, 0);
    }

    public int Count { set { count.Text = value > 0 ? value.ToString() : ""; } }

    public bool On
    {
        set
        {
            under.Opacity = value ? 1 : 0;
            if (text is not null) text.FontWeight = value ? Microsoft.UI.Text.FontWeights.Medium : Microsoft.UI.Text.FontWeights.Normal;
            if (icon is not null) icon.Style = Look.Style(value ? "IconOn" : "IconInk");
            AutomationProperties.SetItemStatus(press, value ? "Selected" : "");
        }
    }
}
