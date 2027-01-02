using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;

namespace Eevee;

internal sealed partial class ChatPage : Grid
{
    private const int Part_ = 80;
    private const double Column = 760;
    private readonly Assistant it;
    private readonly StackPanel list = new() { Spacing = 20, MaxWidth = Column, Padding = new Thickness(24, 16, 24, 24) };
    private readonly ScrollViewer scroll;
    private readonly Composer composer;
    private readonly StackPanel hello;
    private readonly TextBlock greeting = Look.Text("", "Title");
    private readonly StackPanel busy;
    private readonly Flower small = new(26), large = new(84);
    private readonly TextBlock doing = Look.Text("Thinking", "Quiet");
    private readonly HyperlinkButton earlier = new() { Content = "Earlier messages", HorizontalAlignment = HorizontalAlignment.Center };
    private readonly Dictionary<int, (Moment Of, FrameworkElement View)> drawn = [];
    private (int Page, int? Past) page = (-1, null);
    private bool following = true, worked;
    private (double At, double Most) last;
    private int more;

    public ChatPage(Assistant it)
    {
        this.it = it;
        scroll = new ScrollViewer { Content = list, HorizontalScrollMode = ScrollMode.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        composer = new Composer(it) { MaxWidth = Column - 48, Margin = new Thickness(24, 0, 24, 20) };
        greeting.HorizontalAlignment = HorizontalAlignment.Center;
        large.HorizontalAlignment = HorizontalAlignment.Center;
        hello = Look.Stack(20, large, greeting);
        hello.VerticalAlignment = VerticalAlignment.Center;
        busy = Look.Side(12, small, doing);
        doing.VerticalAlignment = VerticalAlignment.Center;
        RowDefinitions.Add(new RowDefinition());
        RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        SetRow(composer, 1);
        Children.Add(hello);
        Children.Add(scroll);
        Children.Add(composer);
        list.ChildrenTransitions = [new EntranceThemeTransition { FromVerticalOffset = 14, IsStaggeringEnabled = false }];
        scroll.ViewChanged += (_, _) => Moved();
        list.SizeChanged += (_, _) => { if (following) ToEnd(); };
        earlier.Click += (_, _) => { more += Part_; following = false; Draw(Part.Chat); };
        AllowDrop = true;
        DragOver += (_, e) => { if (e.DataView.Contains(StandardDataFormats.StorageItems)) { e.AcceptedOperation = DataPackageOperation.Copy; e.DragUIOverride.Caption = "Give to Eevee"; } };
        Drop += (_, e) => App.Try(async () => { var hold = e.GetDeferral(); try { it.Give((await e.DataView.GetStorageItemsAsync()).Select(i => i.Path)); } finally { hold.Complete(); } });
        it.Changed += Draw;
        Draw(Part.All);
    }

    public void Focus() => composer.Focus();
    public Composer Box => composer;
    private void ToEnd() => DispatcherQueue.TryEnqueue(() => scroll.ChangeView(null, scroll.ScrollableHeight, null, true));

    private void Moved()
    {
        var now = (At: scroll.VerticalOffset, Most: scroll.ScrollableHeight);
        if (now.At >= now.Most - 24) following = true;
        else if (now.At < last.At - 1 && now.Most >= last.Most - 1) following = false;
        last = now;
    }

    private void Draw(Part what)
    {
        if ((what & (Part.Chat | Part.Cards | Part.Place | Part.Setup | Part.Phase)) == 0) return;
        var past = it.Place is Place.Past p ? p.Id : (int?)null;
        var all = past is null ? it.Moments : it.PastMoments;
        if (page != (it.Page, past)) { page = (it.Page, past); Empty(); more = 0; following = true; }
        var (now, home) = (past is null, all.Count == 0 && past is null && !it.Writing);
        hello.Visibility = home ? Visibility.Visible : Visibility.Collapsed;
        scroll.Visibility = home ? Visibility.Collapsed : Visibility.Visible;
        if (home) greeting.Text = it.Name.Length == 0 ? Greeting() : $"{Greeting()}, {it.Name}";
        large.Phase = it.Phase;
        Tell();
        if ((what & (Part.Chat | Part.Cards | Part.Place | Part.Setup)) != 0) Fill(all);
        var works = now && it.Writing && it.Phase is Phase.Thinking or Phase.Working;
        if (works) { (small.Phase, doing.Text) = (it.Phase, it.Phase == Phase.Working ? "Working" : "Thinking"); if (!list.Children.Contains(busy)) list.Children.Add(busy); }
        else list.Children.Remove(busy);
    }

    private void Tell()
    {
        var works = it.Phase is not (Phase.Asleep or Phase.Listening);
        if (worked && !works && it.Moments.LastOrDefault(m => m.What is What.Eevee)?.What is What.Eevee said && it.Moments[^1].What is not What.Mine)
            FrameworkElementAutomationPeer.CreatePeerForElement(composer)?.RaiseNotificationEvent(AutomationNotificationKind.ActionCompleted, AutomationNotificationProcessing.MostRecent, said.Text, "answer");
        worked = works;
    }

    private static string Greeting() => DateTime.Now.Hour switch { < 5 => "Still up", < 12 => "Good morning", < 17 => "Good afternoon", _ => "Good evening" };

    private void Empty() { var keep = list.ChildrenTransitions; list.ChildrenTransitions = null; list.Children.Clear(); drawn.Clear(); list.ChildrenTransitions = keep; }

    private void Fill(IReadOnlyList<Moment> all)
    {
        var from = Math.Max(0, all.Count - Part_ - more);
        var shown = all.Skip(from).ToList();
        var ids = shown.Select(m => m.Id).ToHashSet();
        foreach (var gone in drawn.Keys.Where(k => !ids.Contains(k)).ToList()) { list.Children.Remove(drawn[gone].View); drawn.Remove(gone); }
        if (from > 0) { if (!list.Children.Contains(earlier)) list.Children.Insert(0, earlier); } else list.Children.Remove(earlier);
        var at = from > 0 ? 1 : 0;
        foreach (var m in shown)
        {
            if (drawn.TryGetValue(m.Id, out var before))
            {
                if (m.What is What.Shows s && before.View is CardView c && it.Cards.TryGetValue(s.Card, out var card)) c.Show(card);
                else if (m.What != before.Of.What) { if (before.View is Said said && m.What is What.Eevee e) said.Show(e.Text); else if (before.View is Asked asked && m.What is What.Mine mine) asked.Show(mine.Text); }
                drawn[m.Id] = (m, before.View);
                if (at >= list.Children.Count || !ReferenceEquals(list.Children[at], before.View)) { list.Children.Remove(before.View); list.Children.Insert(Math.Min(at, list.Children.Count), before.View); }
                at++;
                continue;
            }
            if (Build(m) is not { } view) continue;
            drawn[m.Id] = (m, view);
            list.Children.Insert(Math.Min(at++, list.Children.Count), view);
            if (m.What is What.Mine && !m.Old) following = true;
        }
    }

    private FrameworkElement? Build(Moment m) => m.What switch
    {
        What.Mine x => new Asked(it, x.Text),
        What.Eevee x => new Said(x.Text, it.ReadAloud),
        What.Shows x => it.Cards.TryGetValue(x.Card, out var card) ? new CardView(it, card) : null,
        What.Given x => Given(x.Paths),
        What.Failed x => Failed(x),
        _ => null,
    };

    private StackPanel Failed(What.Failed x)
    {
        var said = Look.Spread(12, (Look.Text(x.Why, "Wrong"), true));
        var acts = Look.Side(8, Look.Press("Try again", it.AskAgain), x.Credit?.Billing is { } bill ? Look.Press("Add credit", () => App.Web(bill)) : null);
        return Look.Stack(10, said, acts);
    }

    public static FrameworkElement Given(IReadOnlyList<string> paths, Action<string>? off = null)
    {
        var all = new Flowing { HorizontalAlignment = off is null ? HorizontalAlignment.Right : HorizontalAlignment.Left };
        foreach (var path in paths)
        {
            FrameworkElement inside;
            if (Assistant.IsPicture(path)) { var size = off is null ? 132 : 56; inside = new Image { Width = size, Height = size, Stretch = Microsoft.UI.Xaml.Media.Stretch.UniformToFill, Source = new BitmapImage(new Uri(path)) { DecodePixelHeight = size * 2 } }; }
            else { var row = Look.Side(8, Look.Glyph("\uE8A5"), Look.Text(Path.GetFileName(path), "Body", 1)); row.Padding = new Thickness(12, 9, off is null ? 12 : 4, 9); row.MaxWidth = 240; inside = row; }
            var chip = new Border { Style = Look.Style("Chip"), Child = off is null ? inside : Look.Side(2, inside, Look.Icon("\uE711", "Take off " + Path.GetFileName(path), () => off(path), 10)) };
            ToolTipService.SetToolTip(chip, Path.GetFileName(path));
            all.Children.Add(chip);
        }
        return all;
    }
}

internal sealed partial class Asked : Grid
{
    private readonly TextBlock text;

    public Asked(Assistant it, string said)
    {
        text = new TextBlock { Text = said, FontSize = 15, LineHeight = 22, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true };
        var acts = Look.Side(0, Look.Icon("\uE8C8", "Copy", () => App.Copy(text.Text)), Look.Icon("\uE70F", "Edit and send again", () => it.Correct(text.Text)));
        acts.VerticalAlignment = VerticalAlignment.Center;
        ColumnDefinitions.Add(new ColumnDefinition());
        ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto, MaxWidth = 580 });
        acts.HorizontalAlignment = HorizontalAlignment.Right;
        acts.Margin = new Thickness(0, 0, 6, 0);
        var bubble = Look.Boxed("Mine", text);
        SetColumn(bubble, 1);
        Children.Add(acts);
        Children.Add(bubble);
        Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(Look.Of(0));
        AutomationProperties.SetName(this, "You");
        Look.Hovering(this, acts);
    }

    public void Show(string now) => text.Text = now;
}

internal sealed partial class Said : Grid
{
    private readonly WordsView words;
    private string text;

    public Said(string said, Action<string> read)
    {
        text = said;
        words = new WordsView(said);
        var copy = Look.Icon("\uE8C8", "Copy", () => App.Copy(text));
        var aloud = Look.Icon("\uE767", "Read aloud", () => read(text));
        var acts = Look.Side(0, aloud, copy);
        (acts.VerticalAlignment, acts.Margin) = (VerticalAlignment.Top, new Thickness(4, -4, 0, 0));
        ColumnDefinitions.Add(new ColumnDefinition());
        ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        SetColumn(acts, 1);
        Children.Add(words);
        Children.Add(acts);
        Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(Look.Of(0));
        AutomationProperties.SetName(this, "Eevee");
        Look.Hovering(this, acts);
    }

    public void Show(string now) { text = now; words.Show(now); }
}
