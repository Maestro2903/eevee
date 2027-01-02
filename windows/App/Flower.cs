using System.Diagnostics;
using System.Numerics;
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
    private const double Frame = 1 / 31.0, Rests = 30;
    private static readonly bool Still = !new UISettings().AnimationsEnabled;
    private readonly RotateTransform turn = new();
    private readonly Path petals, eyes;
    private readonly Stopwatch clock = new();
    private readonly double side;
    private double at, blinkAt = 3, think, drawn = -1;
    private bool running;
    private Phase phase;

    public Flower(double side)
    {
        this.side = Width = Height = side;
        petals = new Path { Data = Petals(side), Style = Look.Style("Petal"), RenderTransform = turn, RenderTransformOrigin = new Point(0.5, 0.5) };
        eyes = new Path { Stroke = new SolidColorBrush(Look.Of(0xFF000000)), StrokeThickness = side * 0.06, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round };
        Children.Add(petals);
        Children.Add(eyes);
        Draw(1);
        Loaded += (_, _) => Run(true);
        Unloaded += (_, _) => Run(false);
    }

    protected override AutomationPeer? OnCreateAutomationPeer() => null;

    public Phase Phase { get => phase; set { if (phase == value) return; phase = value; clock.Restart(); at = 0; blinkAt = 2; if (IsLoaded) Run(true); } }

    private void Run(bool on)
    {
        if (on == running || on && Still) return;
        running = on;
        if (on) { clock.Restart(); at = 0; CompositionTarget.Rendering += Step; } else CompositionTarget.Rendering -= Step;
    }

    private void Step(object? _, object __)
    {
        var now = clock.Elapsed.TotalSeconds;
        var gone = now - at;
        if (gone < Frame) return;
        at = now;
        gone = Math.Min(gone, 0.1);
        turn.Angle = (turn.Angle + gone * 4) % 360;
        var wants = phase is Phase.Thinking or Phase.Working ? 1.0 : 0;
        think += (wants - think) * (1 - Math.Exp(-gone * 9));
        if (now > blinkAt + 0.13) blinkAt = now + 2.6 + Random.Shared.NextDouble() * 3;
        Draw(now >= blinkAt ? 0.12 : 1);
        if (phase == Phase.Asleep && now > Rests && Math.Abs(wants - think) < 0.01 && now < blinkAt) Run(false);
    }

    private void Draw(double open)
    {
        var look = Math.Round(open, 2) * 1000 + Math.Round(think, 2);
        if (look == drawn) return;
        drawn = look;
        var (wide, high) = (side * (0.21 - 0.01 * think), side * (0.23 - 0.08 * think) * open);
        var all = new PathGeometry();
        foreach (var (seed, x) in new[] { (1L, -1), (3L, 1) })
        {
            var middle = new Point(side / 2 + side * 0.03 * think + x * side * 0.155, side / 2 + side * 0.01 - side * 0.05 * think);
            if (high < side * 0.08) Line(all, new Point(middle.X - wide / 2, middle.Y), new Point(middle.X + wide / 2, middle.Y));
            else Scribble(all, middle, wide, high, side * 0.06, seed);
        }
        eyes.Data = all;
    }

    private static void Line(PathGeometry to, Point a, Point b) => to.Figures.Add(new PathFigure { StartPoint = a, IsFilled = false, Segments = { new LineSegment { Point = b } } });

    private static PathGeometry Petals(double side)
    {
        var full = side / 2 / 1.06;
        var edge = new PolyLineSegment();
        Point Spot(int i) { var a = i / 180.0 * 2 * Math.PI; var far = full * (0.91 + 0.065 * Math.Cos(8 * a + Math.PI)); return new Point(side / 2 + far * Math.Sin(a), side / 2 - far * Math.Cos(a)); }
        for (var i = 1; i <= 180; i++) edge.Points.Add(Spot(i));
        return new PathGeometry { Figures = { new PathFigure { StartPoint = Spot(0), IsClosed = true, Segments = { edge } } } };
    }

    private static void Scribble(PathGeometry to, Point at, double wide, double high, double width, long seed)
    {
        var random = (ulong)(seed * -0x61c8864680b583ebL) | 1;
        double Wobble() { random ^= random << 13; random ^= random >> 7; random ^= random << 17; return random % 2000 / 1000.0 - 1; }
        var (hw, hh) = (wide / 2 - width * 0.55, high / 2 - width * 0.55);
        if (hw <= 0 || hh <= 0) return;
        var along = new Vector2((float)Math.Cos(0.98), -(float)Math.Sin(0.98));
        var across = new Vector2(-along.Y, along.X);
        var far = hw * Math.Abs(across.X) + hh * Math.Abs(across.Y);
        var count = Math.Max(2, (int)Math.Round(2 * far / (width * 0.72)));
        for (var i = 0; i <= count; i++)
        {
            var (b1, b2) = (Wobble(), Wobble());
            var off = -far + 2 * far * i / count;
            var (ox, oy) = (across.X * off, across.Y * off);
            var (dx, dy, px, py) = (along.X / hw, along.Y / hh, ox / hw, oy / hh);
            var (a, b) = (dx * dx + dy * dy, dx * px + dy * py);
            var inside = b * b - a * (px * px + py * py - 1);
            if (inside <= 0) continue;
            var (from, end) = ((-b - Math.Sqrt(inside)) / a, (-b + Math.Sqrt(inside)) / a);
            var give = Math.Min(width * 0.42, (end - from) * 0.2);
            (from, end) = (from + give * b1, end + give * b2);
            Line(to, new Point(at.X + ox + along.X * from, at.Y + oy + along.Y * from), new Point(at.X + ox + along.X * end, at.Y + oy + along.Y * end));
        }
    }
}
