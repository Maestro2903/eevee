using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;

namespace Eevee;

internal static class Art
{
    public static Border Cover(string art, double size, double round = 10)
    {
        var box = new Border { Width = size, Height = size, CornerRadius = new CornerRadius(round), Style = Look.Style("Face") };
        if (art.StartsWith("https://", StringComparison.Ordinal)) { box.Child = new Image { Source = new BitmapImage(new Uri(art)) { DecodePixelWidth = (int)size * 2 }, Stretch = Stretch.UniformToFill }; return box; }
        var note = Look.Glyph("music_note_2", size / 3);
        (note.HorizontalAlignment, note.VerticalAlignment, note.Style) = (HorizontalAlignment.Center, VerticalAlignment.Center, Look.Style("IconOff"));
        box.Child = note;
        return box;
    }

    public static Button Dot(bool playing, Action act, double size = 36)
    {
        var b = new Button { Style = Look.Style("Round"), Content = Look.Glyph(playing ? "pause_filled" : "play_filled", size * 0.44) };
        (b.Width, b.Height, b.CornerRadius) = (size, size, new CornerRadius(size / 2));
        AutomationProperties.SetName(b, playing ? "Pause" : "Play");
        b.Click += (_, _) => act();
        return b;
    }

    public static Border Face(string name, double size = 34)
    {
        var letters = string.Concat(name.Split([' ', '.', '-', '_', '@', ',', '"', '\''], StringSplitOptions.RemoveEmptyEntries).Where(w => char.IsLetterOrDigit(w[0])).Take(2).Select(w => char.ToUpperInvariant(w[0])));
        var t = Look.Text(letters.Length > 0 ? letters : "?", "Medium", 1);
        (t.FontSize, t.HorizontalAlignment, t.VerticalAlignment) = (Math.Round(size * 0.37), HorizontalAlignment.Center, VerticalAlignment.Center);
        return new Border { Width = size, Height = size, CornerRadius = new CornerRadius(size / 2), Style = Look.Style("Face"), Child = t };
    }
}

internal sealed partial class Passing : Grid
{
    private readonly Border gone = new() { CornerRadius = new CornerRadius(2), HorizontalAlignment = HorizontalAlignment.Left, Style = Look.Style("Gone") };
    private readonly DispatcherTimer beat = new() { Interval = TimeSpan.FromMilliseconds(500) };
    private readonly Assistant it;

    public Passing(Assistant it)
    {
        this.it = it;
        Height = 4;
        Children.Add(new Border { CornerRadius = new CornerRadius(2), Style = Look.Style("Face") });
        Children.Add(gone);
        beat.Tick += (_, _) => Draw();
        SizeChanged += (_, _) => Draw();
        Loaded += (_, _) => { beat.Start(); Draw(); };
        Unloaded += (_, _) => beat.Stop();
    }

    private void Draw() => gone.Width = it.Track is { Duration: > 0 } t ? Math.Clamp(t.Where(DateTime.UtcNow) / t.Duration, 0, 1) * ActualWidth : 0;
}

internal sealed partial class MiniPlayer : UserControl
{
    private string drawn = "";

    public MiniPlayer(Assistant it)
    {
        void Draw(Part what)
        {
            if (!what.HasFlag(Part.Music) || it.Track is not { } t) return;
            var key = $"{t.Title}|{t.Artist}|{t.Art}|{t.Playing}";
            if (key == drawn) return;
            drawn = key;
            var open = new Button { Style = Look.Style("Row"), Padding = new Thickness(0), HorizontalContentAlignment = HorizontalAlignment.Stretch, Content = Look.Spread(11, (Art.Cover(t.Art, 46), false), (Look.Stack(1, Look.Text(t.Title, "Strong", 1), Look.Text(t.Artist, "Small", 1)), true)) };
            AutomationProperties.SetName(open, $"Open Music, {t.Title} by {t.Artist}");
            open.Click += (_, _) => it.Go(new Place.Music());
            var acts = Look.Side(10, Look.Icon("previous_filled", "Previous", () => it.Music("previous")), Art.Dot(t.Playing, () => it.Music("toggle"), 34), Look.Icon("next_filled", "Next", () => it.Music("next")));
            acts.HorizontalAlignment = HorizontalAlignment.Center;
            Content = Look.Boxed("Card", Look.Stack(9, open, new Passing(it), acts), new Thickness(11));
        }
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        it.Changed += Draw;
        Draw(Part.Music);
    }
}
