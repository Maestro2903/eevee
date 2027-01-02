using System.Diagnostics;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
using Windows.UI.ViewManagement;
using Path = Microsoft.UI.Xaml.Shapes.Path;

namespace Eevee;

internal sealed partial class Flower : Grid
{
    public static readonly bool Still = !new UISettings().AnimationsEnabled;
    private readonly RotateTransform turn = new();
    private readonly CompositeTransform lean = new();
    private readonly Path petals, eyes;
    private readonly DispatcherTimer beat = new();
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly Mover mover = new();
    private readonly double side;
    private readonly Shape? own;
    private (double, double, Feeling?)? drawn;
    private XamlRoot? root;
    private Phase phase;
    private Feeling? feels;

    public Flower(double side, Shape? own = null)
    {
        (this.own, this.side) = (own, side);
        Width = Height = side;
        petals = new Path { RenderTransform = turn, RenderTransformOrigin = new Point(0.5, 0.5) };
        eyes = new Path { StrokeThickness = side * Figure.Pen, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round, StrokeLineJoin = PenLineJoin.Round };
        Children.Add(petals);
        Children.Add(eyes);
        (RenderTransform, RenderTransformOrigin) = (lean, new Point(0.5, 0.5));
        beat.Tick += (_, _) => Step();
        Dress();
        Loaded += (_, _) => { Body.Changed -= Dress; Body.Changed += Dress; if (root is null && (root = XamlRoot) is not null) root.Changed += Seen; Dress(); };
        Unloaded += (_, _) => { Body.Changed -= Dress; if (root is not null) root.Changed -= Seen; root = null; beat.Stop(); };
    }

    protected override AutomationPeer? OnCreateAutomationPeer() => null;

    public Phase Phase { get => phase; set { if (phase == value) return; phase = value; Step(); } }
    public Feeling? Feels { get => feels; set { if (feels == value) return; feels = value; Step(); } }

    private bool seen = true;
    private void Seen(XamlRoot now, XamlRootChangedEventArgs _) { if (seen == now.IsHostVisible) return; seen = now.IsHostVisible; if (seen) Step(); else beat.Stop(); }

    private static PathFigure Line((double X, double Y)[] points, double side, bool filled)
    {
        var edge = new PolyLineSegment();
        foreach (var (x, y) in points.Skip(1)) edge.Points.Add(new Point(x * side, y * side));
        return new PathFigure { StartPoint = new Point(points[0].X * side, points[0].Y * side), IsClosed = filled, IsFilled = filled, Segments = { edge } };
    }

    private void Dress()
    {
        petals.Data = new PathGeometry { Figures = { Line(Figure.Outline(own ?? Body.Shape), side, true) } };
        petals.Fill = new SolidColorBrush(Look.Of(Body.Colours[Body.Colour].Of));
        eyes.Stroke = new SolidColorBrush(Look.Of(Body.Ink));
        Step();
    }

    private void Step()
    {
        beat.Stop();
        var time = clock.Elapsed.TotalSeconds;
        mover.Be(phase, feels, time);
        var (now, wait) = Still ? (Mover.Still(phase, feels), 0) : mover.Step(time, Figure.Turns(own ?? Body.Shape));
        (turn.Angle, lean.TranslateX, lean.TranslateY, lean.Rotation) = (Figure.Turns(own ?? Body.Shape) ? now.Turn : 0, now.X * side, now.Y * side, now.Tilt);
        var look = (now.Open, Math.Round(now.Think, 2), now.Feels);
        if (look != drawn)
        {
            drawn = look;
            var all = new PathGeometry();
            foreach (var line in Figure.Eyes(now)) all.Figures.Add(Line(line, side, false));
            eyes.Data = all;
        }
        if (wait == 0 || root is null || !seen) return;
        beat.Interval = TimeSpan.FromMilliseconds(wait);
        beat.Start();
    }
}
