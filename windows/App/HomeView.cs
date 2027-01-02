using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Storage;
using Windows.Storage.FileProperties;

namespace Eevee;

internal sealed partial class HomeView : UserControl
{
    private const double Gap = 14, Letter = 62;
    private readonly Assistant it;
    private readonly Flower flower = new(56);
    private readonly TextBlock greeting = Look.Text("", "Big", 1);
    private readonly Grid grid = new() { ColumnSpacing = Gap, RowSpacing = Gap };
    private readonly Border mail = Widget(8), day = Widget(16), song = Widget(16), places = Widget(8);
    private IReadOnlyList<(string Name, string Path)> folders = [];
    private (bool Wide, double Cell) shape;
    private string played = "";

    public HomeView(Assistant it)
    {
        this.it = it;
        var talk = new Button { Style = Look.Style("Row"), Padding = new Thickness(0), Content = flower, HorizontalAlignment = HorizontalAlignment.Left };
        AutomationProperties.SetName(talk, "Talk to Eevee");
        ToolTipService.SetToolTip(talk, "Talk to Eevee");
        talk.Click += (_, _) => it.Toggle();
        greeting.VerticalAlignment = VerticalAlignment.Center;
        var all = Look.Stack(24, Look.Side(15, talk, greeting), grid);
        (all.MaxWidth, all.Padding, all.VerticalAlignment) = (ChatPage.Column, new Thickness(24, 16, 24, 16), VerticalAlignment.Center);
        foreach (var e in new[] { mail, day, song, places }) grid.Children.Add(e);
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        VerticalContentAlignment = VerticalAlignment.Stretch;
        Content = Look.Scroll(all);
        grid.SizeChanged += (_, e) => Lay(e.NewSize.Width);
        Loaded += (_, _) => { it.Changed += Draw; Ask(); Draw(Part.All); };
        Unloaded += (_, _) => it.Changed -= Draw;
    }

    private static Border Widget(double edge) => new() { Style = Look.Style("Widget"), Padding = new Thickness(edge) };

    private void Ask()
    {
        if (it.HasMail && it.Mail == Letters.None) it.LoadMail("");
        it.Music("refresh");
        _ = it.LoadToday();
        App.Try(async () => { folders = await Task.Run(Recent); await Folders(); });
    }

    private void Lay(double width)
    {
        var wide = width >= 600;
        var cell = Math.Floor(wide ? (width - 3 * Gap) / 4 : (width - Gap) / 2);
        if (shape == (wide, cell) || cell < 60) return;
        shape = (wide, cell);
        grid.ColumnDefinitions.Clear();
        grid.RowDefinitions.Clear();
        foreach (var share in wide ? new double[] { 2, 1, 1 } : [1, 1]) grid.ColumnDefinitions.Add(new ColumnDefinition { Width = wide && share == 2 ? new GridLength(cell * 2 + Gap) : new GridLength(1, GridUnitType.Star) });
        foreach (var high in wide ? new double[] { cell, cell } : [Math.Min(cell, 190), double.NaN, 176]) grid.RowDefinitions.Add(new RowDefinition { Height = double.IsNaN(high) ? GridLength.Auto : new GridLength(high) });
        void Put(FrameworkElement e, int row, int column, int rows, int columns) { Grid.SetRow(e, row); Grid.SetColumn(e, column); Grid.SetRowSpan(e, rows); Grid.SetColumnSpan(e, columns); }
        if (wide) { Put(mail, 0, 0, 2, 1); Put(day, 0, 1, 1, 1); Put(song, 0, 2, 1, 1); Put(places, 1, 1, 1, 2); }
        else { Put(day, 0, 0, 1, 1); Put(song, 0, 1, 1, 1); Put(mail, 1, 0, 1, 2); Put(places, 2, 0, 1, 2); }
        Draw(Part.Mail);
    }

    private void Draw(Part what)
    {
        flower.Phase = it.Phase;
        var hello = DateTime.Now.Hour switch { < 5 => "Still up", < 12 => "Good morning", < 17 => "Good afternoon", _ => "Good evening" };
        greeting.Text = it.Name.Length == 0 ? hello : $"{hello}, {it.Name}";
        if (what.HasFlag(Part.Mail)) mail.Child = Mail();
        if ((what & (Part.Google | Part.Ringers)) != 0) day.Child = Day();
        if (what.HasFlag(Part.Music)) { var key = it.Track is { } t ? $"{t.Title}|{t.Art}|{t.Playing}" : it.HasSpotify.ToString(); if (key != played || song.Child is null) { played = key; song.Child = Song(); } }
    }

    private static Button Head(string title, string note, double inset, Action act)
    {
        var name = Look.Text(title, "Strong", 1);
        name.FontSize = 15;
        var arrow = Look.Glyph("chevron_right", 14);
        arrow.Style = Look.Style("IconOff");
        var b = new Button { Style = Look.Style("Row"), Height = 34, Padding = new Thickness(inset, 0, inset, 0), HorizontalContentAlignment = HorizontalAlignment.Stretch, Content = Look.Spread(3, (name, false), (arrow, false), (new Grid(), true), (Look.Text(note, "Small", 1), false)) };
        AutomationProperties.SetName(b, "Open " + title);
        b.Click += (_, _) => act();
        return b;
    }

    private static FrameworkElement Middle(string text, FrameworkElement? act = null)
    {
        var said = Look.Text(text, "Quiet");
        said.TextAlignment = TextAlignment.Center;
        var all = Look.Stack(12, said, act);
        if (act is not null) act.HorizontalAlignment = HorizontalAlignment.Center;
        (all.HorizontalAlignment, all.VerticalAlignment, all.Margin) = (HorizontalAlignment.Center, VerticalAlignment.Center, new Thickness(16, 20, 16, 20));
        return all;
    }

    private Grid Mail()
    {
        var all = new Grid { RowDefinitions = { new RowDefinition { Height = GridLength.Auto }, new RowDefinition() } };
        all.Children.Add(Head("Mail", it.Unread > 0 ? $"{it.Unread} unread" : "", 12, () => it.Go(new Place.Mail())));
        FrameworkElement inside;
        if (!it.HasMail) inside = Middle("Your latest emails, here.", Look.Press("Connect Gmail", () => it.Go(new Place.Mail())));
        else if (it.Mail.Items.Count == 0) inside = Middle(it.Mail.Loading || it.Mail == Letters.None ? "Checking for mail" : it.Mail.Problem ?? "No new mail");
        else
        {
            var rows = shape.Wide ? Math.Max(1, (int)((shape.Cell * 2 + Gap - 16 - 34) / Letter)) : 3;
            inside = Look.Stack(0, [.. it.Mail.Items.Take(rows).Select(Row)]);
        }
        Grid.SetRow(inside, 1);
        all.Children.Add(inside);
        return all;
    }

    private UIElement Row(Letter l)
    {
        var from = l.From.Length > 0 ? l.From : l.Address;
        var words = Look.Stack(2, Look.Spread(8, (Look.Text(from, l.Unread ? "Strong" : "Body", 1), true), (Look.Text(l.When(DateTimeOffset.Now), "Small"), false)), Look.Text(l.Subject.Length > 0 ? l.Subject : "No subject", l.Unread ? "Body" : "Quiet", 1));
        var b = new Button { Style = Look.Style("Row"), Height = Letter, Padding = new Thickness(12, 0, 12, 0), HorizontalContentAlignment = HorizontalAlignment.Stretch, Content = Look.Spread(12, (Art.Face(from), false), (words, true)) };
        AutomationProperties.SetName(b, $"{(l.Unread ? "Unread. " : "")}{from}. {l.Subject}");
        b.Click += (_, _) => { it.Go(new Place.Mail()); it.Read(l); };
        return b;
    }

    private Grid Day()
    {
        var now = DateTime.Now;
        var number = Look.Text(now.Day.ToString(), "Big", 1);
        (number.FontSize, number.Margin) = (38, new Thickness(0, -4, 0, 0));
        var top = Look.Stack(0, Look.Text(now.ToString("dddd"), "Small", 1), number);
        var left = it.Today.Where(p => p.AllDay || (p.End ?? p.Start) > DateTimeOffset.Now).Take(shape.Cell < 158 ? 1 : 2).ToList();
        FrameworkElement below = it.Google is null ? Connect() : left.Count == 0 ? Look.Text(it.Today.Count == 0 ? "Nothing today" : "Nothing more today", "Small") : Look.Stack(6, [.. left.Select(p => Look.Spread(8, (new Border { Width = 3, Height = 30, CornerRadius = new CornerRadius(1.5), Style = Look.Style("Ink") }, false), (Look.Stack(0, Small(p.Title, "Medium"), Small(p.AllDay ? "All day" : p.Start.LocalDateTime.ToString("t"), "Small", 12)), true)))]);
        below.VerticalAlignment = VerticalAlignment.Bottom;
        return new Grid { Children = { top, below } };
    }

    private static TextBlock Small(string text, string style, double size = 13) { var t = Look.Text(text, style, 1); t.FontSize = size; return t; }

    private Button Connect()
    {
        var b = new Button { Style = Look.Style("Link"), Content = "Show my calendar", HorizontalAlignment = HorizontalAlignment.Left, Padding = new Thickness(0) };
        b.Click += (_, _) => App.Settings("accounts");
        return b;
    }

    private Grid Song()
    {
        if (it.Track is not { } t)
        {
            var icon = Look.Glyph("music_note_2", 24);
            (icon.HorizontalAlignment, icon.VerticalAlignment) = (HorizontalAlignment.Left, VerticalAlignment.Top);
            var words = Look.Stack(1, Look.Text("Music", "Strong"), Look.Text(it.HasSpotify ? "Nothing is playing" : "Connect Spotify", "Small"));
            words.VerticalAlignment = VerticalAlignment.Bottom;
            var open = new Button { Style = Look.Style("Row"), Margin = new Thickness(-16), Padding = new Thickness(16), CornerRadius = new CornerRadius(24), Content = new Grid { Children = { icon, words } }, HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Stretch, HorizontalAlignment = HorizontalAlignment.Stretch, VerticalAlignment = VerticalAlignment.Stretch };
            AutomationProperties.SetName(open, "Music");
            open.Click += (_, _) => { if (it.HasSpotify) it.Go(new Place.Music()); else it.ConnectSpotify(); };
            return new Grid { Children = { open } };
        }
        var cover = Art.Cover(t.Art, 64);
        var dot = Art.Dot(t.Playing, () => it.Music("toggle"));
        (cover.HorizontalAlignment, cover.VerticalAlignment, dot.HorizontalAlignment, dot.VerticalAlignment) = (HorizontalAlignment.Left, VerticalAlignment.Top, HorizontalAlignment.Right, VerticalAlignment.Top);
        cover.Tapped += (_, _) => it.Go(new Place.Music());
        var below = Look.Stack(8, Look.Stack(0, Look.Text(t.Title, "Strong", 1), Look.Text(t.Artist, "Small", 1)), new Passing(it));
        below.VerticalAlignment = VerticalAlignment.Bottom;
        return new Grid { Children = { cover, dot, below } };
    }

    private static IReadOnlyList<(string, string)> Recent()
    {
        var home = App.Demo ? App.Folder : Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        string[] roots = App.Demo ? [Path.Combine(home, "Folders")] : [Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), Path.Combine(home, "source", "repos"), Path.Combine(home, "Projects")];
        if (App.Demo) foreach (var n in new[] { "Travel", "Photos", "Mixed", "weather-app" }) Directory.CreateDirectory(Path.Combine(roots[0], n));
        var all = new List<(string Name, string Path, DateTime At)>();
        foreach (var root in roots)
            try { foreach (var d in new DirectoryInfo(root).EnumerateDirectories().Take(400)) if ((d.Attributes & (System.IO.FileAttributes.Hidden | System.IO.FileAttributes.System | System.IO.FileAttributes.ReparsePoint)) == 0 && !d.Name.StartsWith('.')) all.Add((d.Name, d.FullName, d.LastWriteTimeUtc)); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        return [.. all.OrderByDescending(a => a.At).Take(4).Select(a => (a.Name, a.Path))];
    }

    private async Task Folders()
    {
        BitmapImage? icon = null;
        if (folders.Count > 0)
            try
            {
                using var shot = await (await StorageFolder.GetFolderFromPathAsync(folders[0].Path)).GetThumbnailAsync(ThumbnailMode.SingleItem, 128, ThumbnailOptions.UseCurrentScale);
                if (shot is not null) { icon = new BitmapImage(); await icon.SetSourceAsync(shot); }
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Runtime.InteropServices.COMException or ArgumentException) { }
        var all = new Grid { RowDefinitions = { new RowDefinition { Height = GridLength.Auto }, new RowDefinition() } };
        all.Children.Add(Head("Recent folders", "", 8, () => App.Show(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments))));
        FrameworkElement inside;
        if (folders.Count == 0) inside = Middle("No recent folders");
        else
        {
            var row = new Grid { ColumnSpacing = 2 };
            foreach (var (name, path) in folders)
            {
                var label = Small(name, "Body");
                label.TextAlignment = TextAlignment.Center;
                FrameworkElement picture = icon is null ? Look.Glyph("folder", 44) : new Image { Source = icon, Width = 58, Height = 58 };
                picture.HorizontalAlignment = HorizontalAlignment.Center;
                var b = new Button { Style = Look.Style("Row"), Padding = new Thickness(4, 6, 4, 8), Content = Look.Stack(4, picture, label), HorizontalContentAlignment = HorizontalAlignment.Stretch, HorizontalAlignment = HorizontalAlignment.Stretch, VerticalAlignment = VerticalAlignment.Center };
                AutomationProperties.SetName(b, "Open " + name);
                ToolTipService.SetToolTip(b, path);
                b.Click += (_, _) => App.Show(path);
                Grid.SetColumn(b, row.ColumnDefinitions.Count);
                row.ColumnDefinitions.Add(new ColumnDefinition());
                row.Children.Add(b);
            }
            while (row.ColumnDefinitions.Count < 4) row.ColumnDefinitions.Add(new ColumnDefinition());
            inside = row;
        }
        Grid.SetRow(inside, 1);
        all.Children.Add(inside);
        places.Child = all;
    }
}
