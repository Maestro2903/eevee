using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.System;

namespace Eevee;

internal sealed partial class SearchPanel : Grid
{
    private sealed record Entry(string Title, string Detail, string Icon, string Keys, Action Act);

    private readonly Assistant it;
    private readonly MainWindow window;
    private readonly TextBox box = new() { PlaceholderText = "Search or ask anything", BorderThickness = new Thickness(0), FontSize = 16 };
    private readonly StackPanel list = new();
    private readonly List<(Line Row, string Key, Action Act)> rows = [];
    private string chosen = "";
    private int at;

    public SearchPanel(Assistant it, MainWindow window)
    {
        (this.it, this.window) = (it, window);
        Visibility = Visibility.Collapsed;
        Background = new SolidColorBrush(Look.Of(0x33000000));
        foreach (var n in new[] { "TextControlBackground", "TextControlBackgroundFocused", "TextControlBackgroundPointerOver" }) box.Resources[n] = new SolidColorBrush(Look.Of(0));
        box.Resources["TextControlBorderThemeThicknessFocused"] = new Thickness(0);
        AutomationProperties.SetName(box, "Search or ask anything");
        var glass = Look.Glyph("search", 18);
        glass.Style = Look.Style("IconOff");
        var top = Look.Spread(6, (glass, false), (box, true));
        (top.Padding, top.Height) = (new Thickness(18, 0, 10, 0), 54);
        var scroll = new ScrollViewer { Content = list, MaxHeight = 440, HorizontalScrollMode = ScrollMode.Disabled };
        list.Padding = new Thickness(8, 4, 8, 8);
        var card = Look.Boxed("Glass", Look.Stack(0, top, new Border { Style = Look.Style("Line") }, scroll));
        (card.Width, card.CornerRadius, card.VerticalAlignment, card.Margin) = (600, new CornerRadius(20), VerticalAlignment.Top, new Thickness(16, 84, 16, 16));
        Children.Add(card);
        SizeChanged += (_, e) => { card.Width = Math.Min(600, e.NewSize.Width - 32); scroll.MaxHeight = Math.Max(160, Math.Min(440, e.NewSize.Height - 170)); };
        Tapped += (_, e) => { if (ReferenceEquals(e.OriginalSource, this)) Close(); };
        box.TextChanged += (_, _) => { chosen = ""; it.FindAll(box.Text); Draw(); };
        box.PreviewKeyDown += (_, e) =>
        {
            if (e.Key == VirtualKey.Escape) Close();
            else if (e.Key == VirtualKey.Down) Move(1);
            else if (e.Key == VirtualKey.Up) Move(-1);
            else if (e.Key == VirtualKey.Enter && rows.Count > 0) { var act = rows[at].Act; Close(); act(); }
            else return;
            e.Handled = true;
        };
        it.Changed += p => { if (Visibility == Visibility.Visible && (p & (Part.Found | Part.Talks)) != 0) Draw(); };
    }

    public void Open()
    {
        Visibility = Visibility.Visible;
        box.Text = "";
        Draw();
        DispatcherQueue.TryEnqueue(() => box.Focus(FocusState.Programmatic));
    }

    public void Close() { Visibility = Visibility.Collapsed; it.FindAll(""); }
    public void Look_(string words) => box.Text = words;

    private void Move(int by)
    {
        if (rows.Count == 0) return;
        rows[at].Row.On = false;
        at = (at + by + rows.Count) % rows.Count;
        rows[at].Row.On = true;
        chosen = rows[at].Key;
        rows[at].Row.StartBringIntoView();
    }

    private List<Entry> Actions()
    {
        void Go(Place to) => it.Go(to);
        var plays = it.Track?.Playing == true;
        return
        [
            new("Talk to Eevee", "", "mic", "Ctrl T", it.Toggle), new("New chat", "", "compose", "Ctrl N", window.Fresh), new("Mail", "", "mail", "Ctrl 2", () => Go(new Place.Mail())),
            new("Write an email", "", "send", "", () => { Go(new Place.Mail()); it.Write(Draft.Empty); }), new("Music", "", "music_note_2", "Ctrl 3", () => Go(new Place.Music())),
            new(plays ? "Pause music" : "Play music", "", plays ? "pause_filled" : "play_filled", "", () => it.Music("toggle")), new("Files", "", "folder", "Ctrl 4", () => Go(new Place.Files())),
            new("Eevee’s browser", "", "globe", "", () => App.Reach?.ShowBrowser()), new("Routines", "", "routine", "Ctrl 5", () => Go(new Place.Routines())), new("Memory", "", "brain", "", () => window.Parts("memory")),
            new("Settings", "", "settings", "Ctrl ,", () => Go(new Place.Settings())),
        ];
    }

    private void Draw()
    {
        list.Children.Clear();
        rows.Clear();
        at = 0;
        var q = box.Text.Trim();
        Entry Chat(Talk t, string said) => new(t.Title, said, "chat", t.Started.LocalDateTime is var d && d.Date == DateTime.Today ? d.ToString("t") : t.Started.LocalDateTime.ToString("d MMM"), () => it.Open(t));
        bool Has(string text) => text.Contains(q, StringComparison.CurrentCultureIgnoreCase);
        if (q.Length == 0)
        {
            Group("Go to", Actions());
            Group("Recent chats", it.Talks.Take(4).Select(t => Chat(t, "")));
        }
        else
        {
            Group("Go to", Actions().Where(a => Has(a.Title)));
            Group("Files and folders", it.Query == q ? it.FoundFiles.Take(6).Select(p => new Entry(System.IO.Path.GetFileName(p.TrimEnd('\\', '/')), Short(System.IO.Path.GetDirectoryName(p) ?? ""), Directory.Exists(p) ? "folder" : "document", "", () => { if (Directory.Exists(p)) it.Go(new Place.Files(p)); else App.Show(p); })) : []);
            var named = it.Talks.Where(t => Has(t.Title)).Take(4).ToList();
            Group("Chats", [.. named.Select(t => Chat(t, "")), .. it.Query == q ? it.Found.Where(f => named.All(n => n.Id != f.Talk.Id)).Take(4).Select(f => Chat(f.Talk, f.Text)) : []]);
            Group("Ask", [new($"Ask Eevee “{q}”", "", "chat", "", () => { it.Go(new Place.Chat()); it.Type(q); })]);
        }
        if (rows.Count == 0) return;
        at = Math.Max(0, rows.FindIndex(r => r.Key == chosen));
        rows[at].Row.On = true;
    }

    private static string Short(string path) { var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile); return path.StartsWith(home, StringComparison.OrdinalIgnoreCase) ? path[home.Length..].TrimStart('\\') is { Length: > 0 } rest ? rest : "Home" : path; }

    private void Group(string name, IEnumerable<Entry> all)
    {
        var first = true;
        foreach (var e in all)
        {
            if (first) { var head = Look.Text(name, "Small"); head.Margin = new Thickness(10, 8, 0, 4); list.Children.Add(head); first = false; }
            var words = e.Detail.Length > 0 ? Look.Stack(0, Look.Text(e.Title, "Body", 1), Look.Text(e.Detail, "Small", 1)) : (FrameworkElement)Look.Text(e.Title, "Body", 1);
            var row = new Line(Look.Spread(12, (Look.Glyph(e.Icon, 17), false), (words, true), (Look.Text(e.Keys, "Small", 1), false)), e.Title, () => { Close(); e.Act(); }) { Height = e.Detail.Length > 0 ? 50 : 38 };
            rows.Add((row, $"{name}|{e.Title}|{e.Detail}", e.Act));
            list.Children.Add(row);
        }
    }
}
