using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using Windows.Foundation;

namespace Eevee;

internal sealed partial class CardView : UserControl
{
    private readonly Assistant it;
    private Card card;
    private ApprovalView? approval;

    private readonly bool floats;

    public CardView(Assistant it, Card card, bool floats = false) { (this.it, this.card, this.floats) = (it, card, floats); HorizontalContentAlignment = HorizontalAlignment.Stretch; Draw(); }

    public void Show(Card now) { if (ReferenceEquals(now, card)) return; card = now; if (approval is not null && now.Kind == "approval") approval.Show(now); else Draw(); }

    private void Draw()
    {
        approval = null;
        var d = card.Data;
        UIElement inside = card.Kind switch
        {
            "approval" => approval = new ApprovalView(it, card),
            "search" => Search(d),
            "files" => Titled("Files", d.Text("query"), Rows(d.Objects("items").Select(f => Row("document", f.Text("name"), f.Text("text"), () => App.Show(f.Text("path")))))),
            "github" => Titled(d.Text("title"), "", Look.Stack(6, Look.Chosen(d.Text("answer"), "Quiet"), Rows(d.Objects("sources").Select(s => Row("open", s.Text("title"), s.Text("about"), () => App.Web(s.Text("url"))))))),
            "task" => Job(d),
            "show" => Titled(d.Text("title"), "", Look.Stack(14, [.. d.Objects("blocks").Select(Block)])),
            "songs" => Titled("Music", d.Text("query"), Rows(d.Objects("items").Select(s => Row("music_note_2", s.Text("title"), s.Text("by"), null)))),
            "inbox" => Titled("Mail", d.Text("query"), Rows(d.Objects("items").Select(l => Row("mail", l.Text("subject"), l.Text("from"), null)))),
            "letter" => Titled(d.Text("subject"), d.Text("from"), Look.Chosen(d.Text("text"))),
            "agenda" => Agenda(d),
            "added" => Added(d),
            "timer" => Timer(d),
            "web" => Browsed(d),
            "widget" => d.Text("html") is { Length: > 0 and < SealedPage.Most } html ? Titled(d.Text("title"), "", new SealedView(html, it.Compose, why => it.Signal("widget_failed", new JsonObject { ["id"] = card.Id, ["error"] = why }))) : Look.Side(10, new ProgressRing { Width = 18, Height = 18 }, Look.Text("Making it", "Quiet")),
            "reply" => Reply(d),
            "connect_mail" => Connect("Connect your mail to read and answer it here.", () => it.Go(new Place.Mail())),
            "connect_spotify" => Connect("Connect Spotify to search and choose songs.", it.ConnectSpotify),
            "music" => Song(d),
            "place" => Look.Side(12, Look.Glyph("document"), Look.Stack(1, Look.Text(d.Inside("file")?.Text("name") ?? "", "Body", 1), Look.Text("On your phone", "Small", 1))),
            "app" => Look.Side(10, Look.Glyph("open"), Look.Text($"Opened {d.Text("name")}", "Strong")),
            _ => Look.Text("This card can’t be shown on Windows yet.", "Quiet"),
        };
        if (!floats) { Content = Look.Boxed("Card", inside, Look.All(16)); return; }
        if (!card.Waits && inside is StackPanel { Children.Count: > 0 } all && all.Children[0] is FrameworkElement first) first.Margin = new Thickness(first.Margin.Left, first.Margin.Top, 60, first.Margin.Bottom);
        Content = new Border { Child = inside, Padding = new Thickness(18, 15, 18, 18) };
    }

    private StackPanel Browsed(JsonObject d)
    {
        var (works, steps, turn) = (d.Text("status") == "working", d.Texts("steps"), d.Text("turn"));
        var head = Look.Spread(12, (works ? new ProgressRing { Width = 18, Height = 18 } : Look.Glyph(d.Text("status") == "done" ? "checkmark" : "error_circle"), false), (Look.Stack(1, Look.Text(d.Text("goal"), "Strong", 2), Look.Text(works ? turn.Length > 0 ? turn : d.Text("step") : d.Text("status") == "done" ? "Done" : "Stopped", "Quiet", 2)), true));
        var acts = Look.Side(8, Look.Press("Show browser", () => App.Reach?.ShowBrowser()), works ? Look.Press("Stop", () => it.Signal("browse_stop")) : null);
        var more = steps.Count > 1 ? new Expander { CornerRadius = new CornerRadius(12), Header = Look.Text($"{steps.Count} steps"), Content = Look.Chosen(string.Join("\n", steps.Select((s, i) => $"{i + 1}. {s}"))), HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left } : null;
        return Look.Stack(12, head, more, acts);
    }

    private static Grid Connect(string why, Action act) => Look.Spread(16, (Look.Text(why), true), (Look.Press("Connect", act, true), false));

    private Grid Song(JsonObject d) => Look.Spread(12, (Look.Glyph("music_note_2"), false), (Look.Stack(1, Look.Text(d.Text("title"), "Strong", 1), Look.Text(d.Text("artist"), "Quiet", 1)), true), (Look.Side(2, Look.Icon("previous_filled", "Previous", () => it.Music("previous")), Look.Icon("pause_filled", "Play or pause", () => it.Music("toggle")), Look.Icon("next_filled", "Next", () => it.Music("next"))), false));

    private StackPanel Reply(JsonObject d)
    {
        var writing = d.Text("writing");
        var moods = Look.Side(8);
        foreach (var mood in d.Texts("moods"))
        {
            var b = Look.Press(mood switch { "nice" => "Nice", "like_me" => "Like me", "blunt" => "Blunt", "explicit" => "Explicit", _ => mood }, () => it.AnswerIn(card, mood));
            b.IsEnabled = writing.Length == 0;
            moods.Children.Add(b);
        }
        if (writing.Length > 0) moods.Children.Add(new ProgressRing { Width = 16, Height = 16 });
        return Look.Stack(12, Look.Text(d.Text("name"), "Strong", 1), d.Text("text").Length > 0 ? Look.Chosen(d.Text("text")) : null, d.Text("problem").Length > 0 ? Look.Text(d.Text("problem"), "Wrong") : null, Look.Spread(8, (moods, true), (Look.Press("Leave it", () => it.Dismiss(card.Id)), false)));
    }

    private static StackPanel Agenda(JsonObject d)
    {
        var all = Look.Stack(14);
        foreach (var day in d.Objects("items").GroupBy(i => i.Text("day")))
            all.Children.Add(Look.Stack(8, [Look.Text(day.Key, "Strong"), .. day.Select(i => Look.Spread(16, (Look.Stack(1, Look.Text(i.Text("title"), "Body", 2), i.Text("place").Length > 0 ? Look.Text(i.Text("place"), "Small", 1) : null), true), (Look.Text(i.Text("when"), "Quiet", 1), false)))]));
        return all;
    }

    private Grid Added(JsonObject d)
    {
        var undo = Look.Press("Undo", () => App.Try(async () => { try { await it.UndoAdded(card.Id, d.Text("undo")); } catch (SignInProblem e) { it.Report(e.Message); } }));
        return Look.Spread(12, (Look.Stack(1, Look.Text(d.Text("title"), "Strong", 2), Look.Text(d.Text("when"), "Quiet", 1), Look.Text("Added to " + d.Text("to"), "Small", 1)), true), (undo, false));
    }

    private Grid Timer(JsonObject d)
    {
        var (left, end) = (Look.Text("", "Title"), DateTimeOffset.FromUnixTimeMilliseconds((long)(Math.Clamp(d.Number("end") ?? 0, 0, 4e9) * 1000)));
        var beat = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(250) };
        void Now() { var secs = Math.Ceiling((end - DateTimeOffset.UtcNow).TotalSeconds); left.Text = secs <= 0 ? "Done" : Track.Clock(secs); if (secs <= 0) beat.Stop(); }
        beat.Tick += (_, _) => Now();
        left.Loaded += (_, _) => { Now(); beat.Start(); };
        left.Unloaded += (_, _) => beat.Stop();
        Now();
        return Look.Spread(16, (Look.Stack(1, Look.Text(d.Text("title"), "Quiet", 1), left), true), (Look.Press(d.Yes("rang") ? "Close" : "Cancel", () => it.StopTimer(card.Id)), false));
    }

    private static StackPanel Titled(string title, string detail, UIElement inside) => Look.Stack(12, title.Length == 0 ? null : Look.Spread(8, (Look.Text(title, "Strong", 1), false), (Look.Text(detail, "Quiet", 1), true)), inside);
    private static StackPanel Rows(IEnumerable<UIElement> all) { var s = Look.Stack(0, [.. all]); s.Margin = new Thickness(-12, -4, -12, -8); return s; }

    private static Button Row(string glyph, string title, string detail, Action? act)
    {
        var b = new Button { Style = Look.Style("Row"), Content = Look.Spread(12, (Look.Glyph(glyph), false), (detail.Length == 0 ? Look.Text(title, "Body", 1) : Look.Stack(1, Look.Text(title, "Body", 1), Look.Text(detail, "Small", 2)), true)), IsHitTestVisible = act is not null, IsTabStop = act is not null };
        if (act is not null) b.Click += (_, _) => act();
        return b;
    }

    private static UIElement Search(JsonObject d)
    {
        switch (d.Text("status"))
        {
            case "failed": return Look.Text("The search didn’t work. Ask again to retry.");
            case "done": break;
            default: return Look.Side(12, new ProgressRing { Width = 18, Height = 18 }, Look.Text("Searching the web", "Quiet"));
        }
        var tiles = new Grid { ColumnSpacing = 8, RowSpacing = 8 };
        var sources = d.Objects("sources").Where(s => Uri.TryCreate(s.Text("url"), UriKind.Absolute, out var u) && u.Scheme is "https" or "http").Take(4).ToList();
        for (var i = 0; i < sources.Count; i++)
        {
            var s = sources[i];
            if (tiles.ColumnDefinitions.Count < 2) tiles.ColumnDefinitions.Add(new ColumnDefinition());
            if (i % 2 == 0) tiles.RowDefinitions.Add(new RowDefinition());
            var b = new Button { Content = Look.Stack(3, Look.Text(s.Text("site"), "Small", 1), Look.Text(s.Text("title"), "Strong", 2)), HorizontalAlignment = HorizontalAlignment.Stretch, VerticalAlignment = VerticalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left, VerticalContentAlignment = VerticalAlignment.Top, Padding = new Thickness(12, 9, 12, 10) };
            ToolTipService.SetToolTip(b, s.Text("url"));
            b.Click += (_, _) => App.Web(s.Text("url"));
            Grid.SetRow(b, i / 2);
            Grid.SetColumn(b, i % 2);
            tiles.Children.Add(b);
        }
        return Titled("On the web", d.Text("query"), Look.Stack(14, new WordsView(d.Text("answer")), sources.Count > 0 ? tiles : null));
    }

    private StackPanel Job(JsonObject d)
    {
        var (status, working) = (d.Text("status"), d.Text("status") is not ("done" or "failed"));
        FrameworkElement mark = working ? new ProgressRing { Width = 18, Height = 18 } : Look.Glyph(status == "done" ? "checkmark" : "error_circle");
        var said = Look.Stack(1, Look.Text(d.Text("title"), "Strong", 1), Look.Text(working ? d.Text("step") : status == "done" ? "Finished" : "Didn’t finish", "Small", 1));
        var head = working ? Look.Spread(12, (mark, false), (said, true), (Look.Press("Stop", () => it.Dismiss(card.Id)), false)) : Look.Spread(12, (mark, false), (said, true));
        var helpers = Look.Stack(6, [.. d.Objects("helpers").Select(h => Look.Spread(8, (Look.Text(h.Text("name"), "Body", 1), true), (Look.Text(h.Text("status") == "working" ? h.Text("step") : h.Text("status") == "done" ? "Done" : "Didn’t finish", "Small", 1), false)))]);
        var body = d.Text("body");
        return Look.Stack(12, head, working && helpers.Children.Count > 0 ? Look.Boxed("Well", helpers) : null, !working && d.Text("summary").Length > 0 ? new WordsView(d.Text("summary")) : null,
            d.Texts("documents").Count > 0 ? Rows(d.Texts("documents").Select(p => Row("document", System.IO.Path.GetFileName(p), "", () => App.Show(p)))) : null,
            !working && body.Length > 0 ? new Expander { CornerRadius = new CornerRadius(12), Header = "Details", Content = new WordsView(body), HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left } : null);
    }

    private UIElement Block(JsonObject b)
    {
        var items = b.Objects("items");
        switch (b.Text("type"))
        {
            case "text": return new WordsView(b.Text("text"));
            case "code": return WordsView.Code(b.Text("text"));
            case "table": return WordsView.Table(b.Texts("columns"), (b.Has("rows") ? b["rows"] as JsonArray ?? [] : []).OfType<JsonArray>().Select(r => (IReadOnlyList<string>)r.Select(c => c?.ToString() ?? "").ToList()).ToList());
            case "facts": return Flow(items.Select(f => Look.Boxed("Well", Look.Stack(2, Look.Text(f.Text("name"), "Small"), Look.Text(f.Text("value"), "Head"), f.Text("note").Length > 0 ? Look.Text(f.Text("note"), "Small") : null))));
            case "steps": return Look.Stack(12, [.. items.Select((s, i) => Look.Spread(12, (Top(Look.Text($"{i + 1}.", "Quiet")), false), (Look.Stack(2, Look.Text(s.Text("title"), "Strong"), s.Text("text").Length > 0 ? Look.Chosen(s.Text("text")) : null), true)))]);
            case "places": return Rows(items.Select(p => Row("globe", p.Text("title"), p.Text("address"), () => App.Web("https://www.bing.com/maps?q=" + Uri.EscapeDataString($"{p.Text("title")} {p.Text("address")}")))));
            case "links": return Rows(items.Select(l => Row("globe", l.Text("title"), Uri.TryCreate(l.Text("url"), UriKind.Absolute, out var u) ? u.Host : "", () => App.Web(l.Text("url")))));
            case "choices":
                var picks = Flow(items.Select(c => Look.Press(c.Text("title"), () => it.Type(c.Text("title"), true))));
                return b.Text("text").Length > 0 ? Look.Stack(10, Look.Text(b.Text("text")), picks) : picks;
            case "pictures": return Flow(items.Select(Picture));
            case "chart": return Chart(b);
            case "video": return new Videos(items);
            default: return Look.Text("This part can’t be shown on Windows yet.", "Quiet");
        }
    }

    private static FrameworkElement Top(FrameworkElement e) { e.VerticalAlignment = VerticalAlignment.Top; return e; }
    private static Flowing Flow(IEnumerable<UIElement> all) { var f = new Flowing(); foreach (var one in all) f.Children.Add(one); return f; }

    private static Button Picture(JsonObject p)
    {
        var url = p.Text("small") is { Length: > 0 } small ? small : p.Text("url");
        var page = new[] { p.Text("path"), p.Text("link"), p.Text("url") }.First(x => x.Length > 0 || x == p.Text("url"));
        var image = new Image { Height = 150, MaxWidth = 300, Stretch = Stretch.UniformToFill };
        if (Assistant.IsPicture(p.Text("path")) && System.IO.Path.IsPathFullyQualified(p.Text("path")) && !p.Text("path").StartsWith(@"\\", StringComparison.Ordinal)) image.Source = new BitmapImage(new Uri(p.Text("path"))) { DecodePixelHeight = 300 };
        else if (Words.IsWeb(url)) image.Source = new BitmapImage(new Uri(url)) { DecodePixelHeight = 300 };
        var b = new Button { Content = new Border { Child = image, CornerRadius = new CornerRadius(6) }, Padding = new Thickness(0), BorderThickness = new Thickness(0) };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(b, p.Text("title"));
        ToolTipService.SetToolTip(b, p.Text("title"));
        b.Click += (_, _) => App.Show(page);
        return b;
    }

    private static readonly uint[] Hues = [0xFF7C5CD6, 0xFF2F7FC1, 0xFFC2508C, 0xFF4D9AA8, 0xFF8A8792];

    private static StackPanel Chart(JsonObject b)
    {
        var labels = b.Texts("labels");
        var series = b.Objects("series").Take(5).Select(s => (Name: s.Text("name"), Values: s["values"] is JsonArray v ? v.Select(x => x is JsonValue n && n.TryGetValue<double>(out var d) ? d : x is JsonValue m && m.TryGetValue<int>(out var i) ? i : (double?)null).ToList() : [])).Where(s => s.Values.Count == labels.Count).ToList();
        if (labels.Count == 0 || series.Count == 0) return Look.Stack(0, Look.Text("This chart is empty.", "Quiet"));
        var unit = b.Text("unit");
        var most = Math.Max(1e-9, series.SelectMany(s => s.Values).Max(v => Math.Abs(v ?? 0)));
        var legend = series.Count > 1 ? Look.Side(16, [.. series.Select((s, i) => Look.Side(6, new Rectangle { Width = 10, Height = 10, RadiusX = 2, RadiusY = 2, Fill = new SolidColorBrush(Look.Of(Hues[i])), VerticalAlignment = VerticalAlignment.Center }, Look.Text(s.Name, "Small")))]) : null;
        var rows = Look.Stack(10, [.. labels.Select((label, at) => Look.Stack(3, [Look.Text(label, "Small", 1), .. series.Select((s, i) =>
        {
            var value = s.Values[at] ?? 0;
            var bar = new Grid { ColumnDefinitions = { new ColumnDefinition { Width = new GridLength(Math.Abs(value) / most * 0.8, GridUnitType.Star) }, new ColumnDefinition { Width = new GridLength(1 - Math.Abs(value) / most * 0.8, GridUnitType.Star) } } };
            bar.Children.Add(new Border { Height = 14, CornerRadius = new CornerRadius(0, 4, 4, 0), Background = new SolidColorBrush(Look.Of(Hues[i])) });
            var said = Look.Text(s.Values[at] is null ? "–" : $"{value:0.##} {unit}".Trim(), "Small", 1);
            said.Margin = new Thickness(8, 0, 0, 0);
            Grid.SetColumn(said, 1);
            bar.Children.Add(said);
            return (UIElement)bar;
        })]))]);
        return Look.Stack(12, legend, rows);
    }
}

internal sealed partial class Flowing : Panel
{
    private const double Gap = 8;

    private double Place(double width, bool arrange)
    {
        double x = 0, y = 0, high = 0;
        foreach (var c in Children)
        {
            var size = c.DesiredSize;
            if (x > 0 && x + size.Width > width) { (x, y, high) = (0, y + high + Gap, 0); }
            if (arrange) c.Arrange(new Rect(x, y, Math.Min(size.Width, width), size.Height));
            (x, high) = (x + size.Width + Gap, Math.Max(high, size.Height));
        }
        return y + high;
    }

    protected override Size MeasureOverride(Size room)
    {
        foreach (var c in Children) c.Measure(new Size(room.Width, double.PositiveInfinity));
        return new Size(double.IsInfinity(room.Width) ? Children.Sum(c => c.DesiredSize.Width + Gap) : room.Width, Place(room.Width, false));
    }

    protected override Size ArrangeOverride(Size room) { Place(room.Width, true); return room; }
}

internal sealed partial class ApprovalView : UserControl
{
    private readonly Assistant it;
    private readonly Dictionary<string, TextBox> boxes = [];
    private static long moved;
    public static void Moved() => moved = Environment.TickCount64;
    private readonly DispatcherTimer telling = new() { Interval = TimeSpan.FromMilliseconds(400) };
    private Card card;

    public ApprovalView(Assistant it, Card card)
    {
        (this.it, this.card) = (it, card);
        telling.Tick += (_, _) => { telling.Stop(); if (this.card.Waits) it.Edited(this.card.Id, Fields()); };
        Unloaded += (_, _) => telling.Stop();
        Loaded += (_, _) => Moved();
        Draw();
    }

    private Dictionary<string, string> Fields()
    {
        var all = (card.Data.Inside("fields") ?? []).ToDictionary(f => f.Key, f => f.Value?.ToString() ?? "");
        foreach (var (id, box) in boxes) all[id] = box.Text.Replace("\r\n", "\n").Replace('\r', '\n');
        return all;
    }

    public void Show(Card now)
    {
        var same = now.Waits && card.Waits && (now.Data.Inside("fields") ?? []).All(f => boxes.TryGetValue(f.Key, out var b) ? b.FocusState != FocusState.Unfocused || Same(b.Text, f.Value) : Same((card.Data.Inside("fields") ?? []).Text(f.Key), f.Value)) && now.Data.Text("note") == card.Data.Text("note");
        card = now;
        if (!same) { Moved(); Draw(); }
    }

    private static bool Same(string a, JsonNode? b) => a.Replace("\r\n", "\n").Replace('\r', '\n') == (b?.ToString() ?? "");

    private void Draw()
    {
        telling.Stop();
        boxes.Clear();
        var longs = new List<(Func<string> Text, int Most)>();
        var (d, open, verb) = (card.Data, card.Waits, card.Data.Text("verb"));
        var (fields, status, note) = (d.Inside("fields") ?? [], d.Text("status"), d.Text("note").Trim());
        FrameworkElement mark = status == "acting" ? new ProgressRing { Width = 18, Height = 18 } : Look.Glyph(status == "done" ? "checkmark" : open ? verb switch { "send" or "message" or "unsend" => "send", "event" or "change_event" or "delete_event" => "calendar_ltr", "run" => "window_console", _ => "lock_closed" } : "error_circle", 18);
        var all = Look.Stack(12, Look.Spread(12, (mark, false), (Look.Text(Asking.Title(card), "Strong"), true)));
        foreach (var f in Asking.Fields(verb))
        {
            var text = fields.Text(f.Id);
            if (text.Length == 0 && !(f.Edits && open && f.Id is not ("cc" or "bcc"))) continue;
            if (!f.Edits || !open)
            {
                if (!f.Long) all.Children.Add(Look.Chosen(f.Name.Length > 0 ? $"{f.Name}: {text}" : text, f.Name.Length > 0 ? "Quiet" : "Strong"));
                else { var said = Look.Chosen(text); if (f.Mono) said.FontFamily = new FontFamily("Cascadia Mono, Consolas"); all.Children.Add(f.Id == "what" ? said : Look.Boxed("Well", new ScrollViewer { Content = said, MaxHeight = 240 })); if (f.Id != "what") longs.Add((() => text, 12)); }
                continue;
            }
            var box = new TextBox { Header = f.Mono || f.Long && verb == "message" ? null : f.Name, Text = text.Replace("\n", "\r"), AcceptsReturn = f.Long, TextWrapping = f.Long ? TextWrapping.Wrap : TextWrapping.NoWrap, MaxHeight = f.Long ? 320 : double.PositiveInfinity, IsSpellCheckEnabled = !f.Mono };
            if (f.Mono) (box.FontFamily, box.Padding) = (new FontFamily("Cascadia Mono, Consolas"), new Thickness(10, 7, 6, 6));
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(box, f.Name);
            box.TextChanged += (_, _) => { telling.Stop(); telling.Start(); };
            boxes[f.Id] = box;
            if (f.Long) longs.Add((() => box.Text, 15));
            all.Children.Add(box);
        }
        if (verb == "control" && open) all.Children.Add(Look.Text("It asks again before anything is sent, bought or deleted.", "Small"));
        if (note.Length > 0) all.Children.Add(open || status == "failed" ? Look.Chosen(note, "Wrong") : verb is "send" or "message" or "unsend" or "event" or "change_event" or "delete_event" ? Look.Text(note, "Quiet") : WordsView.Code(note));
        if (open && longs.Count > 0)
        {
            var tells = Look.Text("", "Small");
            void Measure() { var wide = Math.Max(20, (int)((ActualWidth - 64) / 7.9)); tells.Text = longs.Select(l => Asking.Longer(l.Text(), l.Most, wide)).FirstOrDefault(w => w is not null) ?? ""; tells.Visibility = tells.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed; }
            all.SizeChanged += (_, _) => Measure();
            foreach (var b in boxes.Values) b.TextChanged += (_, _) => Measure();
            Measure();
            all.Children.Add(tells);
        }
        if (open)
        {
            var yes = Look.Press(Asking.Action(verb), () => { if (Environment.TickCount64 - moved < 500) return; telling.Stop(); it.Approve(card.Id, Fields()); }, true);
            var row = Look.Side(8, Look.Press("Cancel", () => it.Dismiss(card.Id)), yes);
            row.HorizontalAlignment = HorizontalAlignment.Right;
            all.Children.Add(row);
        }
        Content = all;
    }
}
