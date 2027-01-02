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

internal enum Shape { Round, Cloud, Diamond, Flower }

internal static class Body
{
    public static readonly (string Name, uint Of)[] Colours = [("Black", 0xFF0F0F11), ("Lavender", 0xFFCFB2F0), ("Butter", 0xFFF6BC46), ("Mint", 0xFF4CC38F), ("Sky", 0xFF59A8F7), ("Cream", 0xFFF3EEE4)];
    public static Shape Shape { get; private set; } = Shape.Flower;
    public static int Colour { get; private set; } = 1;
    public static event Action? Changed;
    public static void Be(Shape shape, int colour) { (Shape, Colour) = (shape, Math.Clamp(colour, 0, Colours.Length - 1)); Changed?.Invoke(); }
}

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
    private Feeling? feels;
    private double since;
    private readonly Shape? own;
    private readonly CompositeTransform lean = new();

    public Flower(double side, Shape? own = null)
    {
        this.own = own;
        this.side = Width = Height = side;
        petals = new Path { Data = Petals(side), RenderTransform = turn, RenderTransformOrigin = new Point(0.5, 0.5) };
        eyes = new Path { Stroke = new SolidColorBrush(Look.Of(0xFF000000)), StrokeThickness = side * 0.06, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round };
        Children.Add(petals);
        Children.Add(eyes);
        (RenderTransform, RenderTransformOrigin) = (lean, new Point(0.5, 0.5));
        Dress();
        Loaded += (_, _) => { Body.Changed -= Dress; Body.Changed += Dress; Dress(); Run(true); };
        Unloaded += (_, _) => { Body.Changed -= Dress; Run(false); };
    }

    protected override AutomationPeer? OnCreateAutomationPeer() => null;

    public Phase Phase { get => phase; set { if (phase == value) return; phase = value; clock.Restart(); at = 0; blinkAt = 2; if (IsLoaded) Run(true); } }

    public Feeling? Feels { get => feels; set { if (feels == value) return; (feels, since) = (value, clock.Elapsed.TotalSeconds); drawn = -1; if (value is null) (lean.TranslateX, lean.TranslateY, lean.Rotation) = (0, 0, 0); if (IsLoaded) Run(true); Draw(1); } }

    private void Dress()
    {
        var shape = own ?? Body.Shape;
        petals.Data = shape == Shape.Flower ? Petals(side) : Outline(side, shape);
        petals.Fill = new SolidColorBrush(Look.Of(Body.Colours[Body.Colour].Of));
        eyes.Stroke = new SolidColorBrush(Look.Of(Body.Colour == 0 ? 0xFFF7F3F0 : 0xFF000000));
        if (shape is not (Shape.Flower or Shape.Round)) turn.Angle = 0;
        drawn = -1;
        Draw(1);
    }

    private static readonly (double X, double Y, double R)[] Puffs = [(-0.44, -0.24, 0.44), (-0.15, -0.28, 0.44), (0.15, -0.28, 0.44), (0.44, -0.24, 0.44), (-0.40, 0.10, 0.37), (0.44, 0.06, 0.36), (0.04, 0.26, 0.50)];

    private static PathGeometry Outline(double side, Shape shape)
    {
        var edge = new PolyLineSegment();
        Point Spot(int i)
        {
            var a = i / 180.0 * 2 * Math.PI;
            var (s, c) = (Math.Sin(a), Math.Cos(a));
            var far = shape switch
            {
                Shape.Diamond => 0.86 / Math.Pow(Math.Pow(Math.Abs(s), 1.35) + Math.Pow(Math.Abs(c), 1.35), 1 / 1.35),
                Shape.Cloud => Puffs.Max(p => { var (along, off) = (p.X * s + p.Y * c, p.X * p.X + p.Y * p.Y); var inside = along * along - off + p.R * p.R; return inside < 0 ? 0 : along + Math.Sqrt(inside); }),
                _ => 0.86,
            };
            return new Point(side / 2 + side / 2 * far * s, side / 2 - side / 2 * far * c);
        }
        for (var i = 1; i <= 180; i++) edge.Points.Add(Spot(i));
        return new PathGeometry { Figures = { new PathFigure { StartPoint = Spot(0), IsClosed = true, Segments = { edge } } } };
    }

    private void Lean(double now)
    {
        if (feels is not { } f) return;
        var t = now - since;
        var (x, y, tilt) = f switch
        {
            Feeling.Happy => (0, 0.05 * Math.Sin(t * 9) * Math.Exp(-t * 1.2), 0),
            Feeling.Laugh => (0, 0.05 * Math.Sin(t * 21), 3 * Math.Sin(t * 10)),
            Feeling.Love => (0, 0.04 * Math.Sin(t * 7.5), 0),
            Feeling.Music => (0, 0.04 * Math.Sin(t * 13), 9 * Math.Sin(t * 6.5)),
            Feeling.Yes => (0, 0.09 * Math.Sin(t * 11) * Math.Exp(-t * 1.5), 0),
            Feeling.No => (0.1 * Math.Sin(t * 13) * Math.Exp(-t * 1.3), 0, 0.0),
            Feeling.Curious => (0, 0, 9.0),
            Feeling.Sleepy => (0, 0, 4 * Math.Sin(t * 1.3)),
            _ => (0.0, 0.0, 0.0),
        };
        (lean.TranslateX, lean.TranslateY, lean.Rotation) = (x * side, y * side, tilt);
    }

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
        if ((own ?? Body.Shape) is Shape.Flower or Shape.Round) turn.Angle = (turn.Angle + gone * 4) % 360;
        Lean(now);
        var wants = phase is Phase.Thinking or Phase.Working ? 1.0 : 0;
        think += (wants - think) * (1 - Math.Exp(-gone * 9));
        if (now > blinkAt + 0.13) blinkAt = now + 2.6 + Random.Shared.NextDouble() * 3;
        Draw(now >= blinkAt && feels is null ? 0.12 : 1);
        if (feels is null && phase == Phase.Asleep && now > Rests && Math.Abs(wants - think) < 0.01 && now < blinkAt) Run(false);
    }

    private void Draw(double open)
    {
        var look = Math.Round(open, 2) * 1000 + Math.Round(think, 2) + (feels is { } f ? 5000 * ((int)f + 1) : 0);
        if (look == drawn) return;
        drawn = look;
        var (wide, high) = (side * (0.21 - 0.01 * think), side * (0.23 - 0.08 * think) * open);
        var all = new PathGeometry();
        (wide, high) = feels switch { Feeling.Surprised => (wide * 1.1, high * 1.3), Feeling.Curious => (wide * 1.1, high * 1.15), Feeling.Sleepy => (wide * 1.08, high * 0.34), Feeling.Sad => (wide, high * 0.9), _ => (wide, high) };
        foreach (var (seed, x) in new[] { (1L, -1), (3L, 1) })
        {
            var middle = new Point(side / 2 + side * 0.03 * think + x * side * 0.155, side / 2 + side * 0.01 - side * 0.05 * think);
            if (feels is Feeling.Happy or Feeling.Laugh or Feeling.Music) Curve(all, middle, wide, side * 0.1);
            else if (feels is Feeling.Love) Heart(all, middle, wide * 1.05);
            else if (feels is Feeling.Angry or Feeling.Sad) { Scribble(all, new Point(middle.X, middle.Y + side * 0.02), wide, high * 0.72, side * 0.06, seed); var up = (feels is Feeling.Angry ? 1 : -1) * x * side * 0.035; Line(all, new Point(middle.X - wide * 0.6, middle.Y - high * 0.52 + up), new Point(middle.X + wide * 0.6, middle.Y - high * 0.52 - up)); }
            else if (high < side * 0.08) Line(all, new Point(middle.X - wide / 2, middle.Y), new Point(middle.X + wide / 2, middle.Y));
            else Scribble(all, middle, wide, high, side * 0.06, seed);
        }
        eyes.Data = all;
    }

    private static void Line(PathGeometry to, Point a, Point b) => to.Figures.Add(new PathFigure { StartPoint = a, IsFilled = false, Segments = { new LineSegment { Point = b } } });

    private static void Curve(PathGeometry to, Point at, double wide, double high) => to.Figures.Add(new PathFigure { StartPoint = new Point(at.X - wide / 2, at.Y + high * 0.35), IsFilled = false, Segments = { new QuadraticBezierSegment { Point1 = new Point(at.X, at.Y - high), Point2 = new Point(at.X + wide / 2, at.Y + high * 0.35) } } });

    private static void Heart(PathGeometry to, Point at, double wide)
    {
        Point P(double x, double y) => new(at.X + x * wide, at.Y + y * wide);
        for (var k = 1.0; k > 0.25; k -= 0.3)
            to.Figures.Add(new PathFigure { StartPoint = P(0, 0.5 * k), IsFilled = false, IsClosed = true, Segments = { new BezierSegment { Point1 = P(-0.75 * k, 0), Point2 = P(-0.45 * k, -0.6 * k), Point3 = P(0, -0.2 * k) }, new BezierSegment { Point1 = P(0.45 * k, -0.6 * k), Point2 = P(0.75 * k, 0), Point3 = P(0, 0.5 * k) } } });
    }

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
