using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media.Imaging;

namespace Eevee;

internal sealed partial class MusicPage : UserControl
{
    private readonly Assistant it;
    private readonly AutoSuggestBox find = new() { PlaceholderText = "Search Spotify", QueryIcon = new SymbolIcon(Symbol.Find) };
    private readonly StackPanel songs = new() { Spacing = 0 }, all;
    private readonly ContentControl now = new() { HorizontalContentAlignment = HorizontalAlignment.Stretch };
    private readonly Slider place = new() { Minimum = 0, StepFrequency = 1, IsThumbToolTipEnabled = false }, loud = new() { Minimum = 0, Maximum = 100, Width = 110 };
    private readonly TextBlock at = Look.Text("", "Small"), ends = Look.Text("", "Small");
    private readonly DispatcherTimer beat = new() { Interval = TimeSpan.FromMilliseconds(500) }, turned = new() { Interval = TimeSpan.FromMilliseconds(300) };
    private bool moving, filling;
    private int beats;
    private string? drawn;

    public MusicPage(Assistant it)
    {
        this.it = it;
        foreach (var (e, name) in new (DependencyObject, string)[] { (find, "Search Spotify"), (place, "Where in the song"), (loud, "Volume") }) AutomationProperties.SetName(e, name);
        find.QuerySubmitted += (_, _) => it.FindSongs(find.Text);
        place.AddHandler(PointerPressedEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler((_, _) => moving = true), true);
        place.AddHandler(PointerReleasedEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler((_, _) => { if (!moving) return; moving = false; it.Music("seek", place.Value); }), true);
        place.PointerCaptureLost += (_, _) => { if (!moving) return; moving = false; it.Music("seek", place.Value); };
        place.KeyUp += (_, e) => { if (e.Key is Windows.System.VirtualKey.Left or Windows.System.VirtualKey.Right or Windows.System.VirtualKey.Home or Windows.System.VirtualKey.End or Windows.System.VirtualKey.PageUp or Windows.System.VirtualKey.PageDown or Windows.System.VirtualKey.Up or Windows.System.VirtualKey.Down) it.Music("seek", place.Value); };
        loud.ValueChanged += (_, _) => { if (filling) return; turned.Stop(); turned.Start(); };
        turned.Tick += (_, _) => { turned.Stop(); it.Music("volume", loud.Value); };
        beat.Tick += (_, _) => { Tick(); if (++beats % 10 == 0) it.Music("refresh"); };
        all = Look.Sheet(16, Look.Text("Music", "Title"), now, find, songs);
        (find.MaxWidth, find.HorizontalAlignment) = (double.PositiveInfinity, HorizontalAlignment.Stretch);
        Content = Look.Scroll(all);
        Loaded += (_, _) => { it.Changed += Draw; it.Music("refresh"); Draw(Part.Music); beat.Start(); };
        Unloaded += (_, _) => { it.Changed -= Draw; beat.Stop(); };
    }

    private void Tick()
    {
        if (it.Track is not { } t || moving) return;
        filling = true;
        (place.Maximum, place.Value, at.Text, ends.Text) = (Math.Max(1, t.Duration), t.Where(DateTime.UtcNow), Track.Clock(t.Where(DateTime.UtcNow)), Track.Clock(t.Duration));
        filling = false;
    }

    private void Draw(Part what)
    {
        if (!what.HasFlag(Part.Music)) return;
        var key = it.Track is { } t ? $"{t.Title}|{t.Artist}|{t.Art}|{t.Playing}|{t.Shuffling}|{t.Repeating}" : "";
        if (key != drawn && !moving) { drawn = key; now.Content = it.Track is { } s ? Playing(s) : null; }
        else if (it.Track is { } v && loud.FocusState == FocusState.Unfocused && !turned.IsEnabled) { filling = true; loud.Value = v.Volume; filling = false; }
        Tick();
        find.Visibility = it.HasSpotify ? Visibility.Visible : Visibility.Collapsed;
        songs.Children.Clear();
        songs.Margin = new Thickness(0);
        if (it.MusicProblem is { } why) songs.Children.Add(Look.Text(why, "Wrong"));
        if (!it.HasSpotify)
        {
            songs.Children.Add(Look.Boxed("Card", Look.Stack(12, Look.Text("Connect Spotify to search and choose songs. What already plays can be steered without it.", "Quiet"), Look.Press("Connect Spotify", it.ConnectSpotify, true)), Look.All(16)));
            return;
        }
        if (it.Seeking) { songs.Children.Add(new ProgressBar { IsIndeterminate = true }); return; }
        var shown = it.SongQuery.Length > 0 ? it.Songs : it.Playlists;
        if (shown.Count == 0 && it.SongQuery.Length > 0) songs.Children.Add(Look.Text("Nothing found.", "Quiet"));
        if (shown.Count > 0) songs.Margin = new Thickness(-12, 0, -8, 0);
        foreach (var s in shown) songs.Children.Add(Row(s));
    }

    private static Border Cover(string art, double size)
    {
        var box = new Border { Width = size, Height = size, Style = Look.Style("Chip") };
        if (art.StartsWith("https://", StringComparison.Ordinal)) box.Child = new Image { Source = new BitmapImage(new Uri(art)) { DecodePixelWidth = (int)size * 2 }, Stretch = Microsoft.UI.Xaml.Media.Stretch.UniformToFill }; else { var note = Look.Glyph("\uE8D6", size / 3); (note.HorizontalAlignment, note.VerticalAlignment) = (HorizontalAlignment.Center, VerticalAlignment.Center); box.Child = note; }
        return box;
    }

    private Grid Row(Song s)
    {
        var play = new Button { Style = Look.Style("Row"), HorizontalContentAlignment = HorizontalAlignment.Stretch, HorizontalAlignment = HorizontalAlignment.Stretch, Content = Look.Spread(12, (Cover(s.Art, 42), false), (Look.Stack(1, Look.Text(s.Title, "Body", 1), s.By.Length > 0 ? Look.Text(s.By, "Small", 1) : null), true)) };
        play.Click += (_, _) => it.Play(s);
        AutomationProperties.SetName(play, $"Play {s.Title}{(s.By.Length > 0 ? " by " + s.By : "")}");
        return s.Uri.Contains(":track:", StringComparison.Ordinal) ? Look.Spread(4, (play, true), (Look.Icon("\uE710", "Play it next", () => it.Queue(s)), false)) : Look.Spread(0, (play, true));
    }

    private Border Playing(Track t)
    {
        ToggleButton Side(string glyph, string name, bool on, string act) { var b = new ToggleButton { Content = Look.Glyph(glyph), IsChecked = on, Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(Look.Of(0)), BorderThickness = new Thickness(0), Width = 36, Height = 36, Padding = new Thickness(0) }; b.Click += (_, _) => it.Music(act); AutomationProperties.SetName(b, name); ToolTipService.SetToolTip(b, name); return b; }
        foreach (var e in new FrameworkElement[] { place, loud, at, ends }) Look.Detached(e);
        filling = true;
        loud.Value = t.Volume;
        filling = false;
        var acts = Look.Side(4, Side("\uE8B1", "Shuffle", t.Shuffling, "shuffle"), Look.Icon("\uE892", "Previous", () => it.Music("previous"), 16), Look.Icon(t.Playing ? "\uE769" : "\uE768", t.Playing ? "Pause" : "Play", () => it.Music("toggle"), 20), Look.Icon("\uE893", "Next", () => it.Music("next"), 16), Side("\uE8EE", "Repeat", t.Repeating, "repeat"));
        foreach (var a in acts.Children.OfType<FrameworkElement>()) a.VerticalAlignment = VerticalAlignment.Center;
        var said = Look.Stack(2, Look.Text(t.Title, "Strong", 1), Look.Text(t.Artist, "Quiet", 1));
        var right = Look.Stack(8, said, Look.Spread(10, (at, false), (place, true), (ends, false)), Look.Spread(12, (acts, false), (new Grid(), true), (Look.Glyph("\uE767", 14), false), (loud, false)));
        return Look.Boxed("Card", Look.Spread(16, (Cover(t.Art, 116), false), (right, true)), Look.All(16));
    }
}
