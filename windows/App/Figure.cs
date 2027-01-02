namespace Eevee;

internal enum Shape { Round, Cloud, Diamond, Flower }

internal static class Body
{
    public static readonly (string Name, uint Of)[] Colours = [("Black", 0xFF0F0F11), ("Lavender", 0xFFCFB2F0), ("Butter", 0xFFF6BC46), ("Mint", 0xFF4CC38F), ("Sky", 0xFF59A8F7), ("Cream", 0xFFF3EEE4)];
    public static Shape Shape { get; private set; } = Shape.Flower;
    public static int Colour { get; private set; } = 1;
    public static uint Ink => Colour == 0 ? 0xFFF7F3F0 : 0xFF000000;
    public static event Action? Changed;
    public static void Be(Shape shape, int colour) { (Shape, Colour) = (shape, Math.Clamp(colour, 0, Colours.Length - 1)); Changed?.Invoke(); }
}

internal readonly record struct Pose(double Turn, double Open, double Think, Feeling? Feels, double X, double Y, double Tilt);

internal sealed class Mover
{
    private const double Rests = 30;
    public const int Fast = 33, Slow = 100;
    private double at, blinkAt = 2, think, turn, felt, began;
    private Phase phase;
    private Feeling? feels;

    public void Be(Phase now, Feeling? feeling, double time)
    {
        if (phase != now) (phase, began, blinkAt) = (now, time, time + 2);
        if (feels != feeling) (feels, felt, began) = (feeling, time, time);
    }

    public (Pose Now, int Wait) Step(double time, bool turns)
    {
        var gone = Math.Clamp(time - at, 0, 0.12);
        at = time;
        if (turns) turn = (turn + gone * 4) % 360;
        var wants = phase is Phase.Thinking or Phase.Working ? 1.0 : 0;
        think = Math.Abs(wants - think) < 0.01 ? wants : think + (wants - think) * (1 - Math.Exp(-gone * 9));
        if (time > blinkAt + 0.13) blinkAt = time + 2.6 + Random.Shared.NextDouble() * 3;
        var blinks = time >= blinkAt && feels is null;
        var (x, y, tilt) = Lean(feels, time - felt);
        var pose = new Pose(turn, blinks ? 0.12 : 1, think, feels, x, y, tilt);
        if (blinks || think != wants || Moves(feels, time - felt)) return (pose, Fast);
        if (feels is null && phase == Phase.Asleep && time - began > Rests) return (pose, 0);
        var until = feels is null ? (int)Math.Ceiling(Math.Max(0, blinkAt - time) * 1000) + 1 : 1000;
        return (pose, Math.Clamp(turns ? Slow : until, 15, Math.Max(15, until)));
    }

    public static Pose Still(Phase phase, Feeling? feels) => new(0, 1, phase is Phase.Thinking or Phase.Working ? 1 : 0, feels, 0, 0, feels is Feeling.Curious ? 9 : 0);

    private static bool Moves(Feeling? feels, double t) => feels is Feeling.Laugh or Feeling.Love or Feeling.Music or Feeling.Sleepy || feels is Feeling.Happy or Feeling.Yes or Feeling.No && t < 5;

    private static (double X, double Y, double Tilt) Lean(Feeling? feels, double t) => feels switch
    {
        Feeling.Happy => (0, 0.05 * Math.Sin(t * 9) * Math.Exp(-t * 1.2), 0),
        Feeling.Laugh => (0, 0.05 * Math.Sin(t * 21), 3 * Math.Sin(t * 10)),
        Feeling.Love => (0, 0.04 * Math.Sin(t * 7.5), 0),
        Feeling.Music => (0, 0.04 * Math.Sin(t * 13), 9 * Math.Sin(t * 6.5)),
        Feeling.Yes => (0, 0.09 * Math.Sin(t * 11) * Math.Exp(-t * 1.5), 0),
        Feeling.No => (0.1 * Math.Sin(t * 13) * Math.Exp(-t * 1.3), 0, 0),
        Feeling.Curious => (0, 0, 9),
        Feeling.Sleepy => (0, 0, 4 * Math.Sin(t * 1.3)),
        _ => (0, 0, 0),
    };
}

internal static class Figure
{
    public const double Pen = 0.06;
    public static bool Turns(Shape shape) => shape is Shape.Flower or Shape.Round;

    private static readonly (double X, double Y, double R)[] Puffs = [(-0.44, -0.24, 0.44), (-0.15, -0.28, 0.44), (0.15, -0.28, 0.44), (0.44, -0.24, 0.44), (-0.40, 0.10, 0.37), (0.44, 0.06, 0.36), (0.04, 0.26, 0.50)];

    public static (double X, double Y)[] Outline(Shape shape)
    {
        var edge = new (double X, double Y)[181];
        for (var i = 0; i <= 180; i++)
        {
            var a = i / 180.0 * 2 * Math.PI;
            var (s, c) = (Math.Sin(a), Math.Cos(a));
            var far = shape switch
            {
                Shape.Flower => (0.91 + 0.065 * Math.Cos(8 * a + Math.PI)) / 1.06,
                Shape.Diamond => 0.86 / Math.Pow(Math.Pow(Math.Abs(s), 1.35) + Math.Pow(Math.Abs(c), 1.35), 1 / 1.35),
                Shape.Cloud => Puffs.Max(p => { var (along, off) = (p.X * s + p.Y * c, p.X * p.X + p.Y * p.Y); var inside = along * along - off + p.R * p.R; return inside < 0 ? 0 : along + Math.Sqrt(inside); }),
                _ => 0.86,
            };
            edge[i] = (0.5 + far / 2 * s, 0.5 - far / 2 * c);
        }
        return edge;
    }

    public static List<(double X, double Y)[]> Eyes(Pose p)
    {
        var all = new List<(double X, double Y)[]>();
        var (wide, high) = (0.21 - 0.01 * p.Think, (0.23 - 0.08 * p.Think) * p.Open);
        (wide, high) = p.Feels switch { Feeling.Surprised => (wide * 1.1, high * 1.3), Feeling.Curious => (wide * 1.1, high * 1.15), Feeling.Sleepy => (wide * 1.08, high * 0.34), Feeling.Sad => (wide, high * 0.9), _ => (wide, high) };
        foreach (var (seed, side) in new[] { (1L, -1), (3L, 1) })
        {
            var (x, y) = (0.5 + 0.03 * p.Think + side * 0.155, 0.51 - 0.05 * p.Think);
            if (p.Feels is Feeling.Happy or Feeling.Laugh or Feeling.Music) all.Add(Curve(t => ((1 - t) * (1 - t) * (x - wide / 2) + 2 * t * (1 - t) * x + t * t * (x + wide / 2), ((1 - t) * (1 - t) + t * t) * (y + 0.035) + 2 * t * (1 - t) * (y - 0.1))));
            else if (p.Feels is Feeling.Love) Heart(all, x, y, wide * 1.05);
            else if (p.Feels is Feeling.Angry or Feeling.Sad)
            {
                Scribble(all, x, y + 0.02, wide, high * 0.72, seed);
                var up = (p.Feels is Feeling.Angry ? 1 : -1) * side * 0.035;
                all.Add([(x - wide * 0.6, y - high * 0.52 + up), (x + wide * 0.6, y - high * 0.52 - up)]);
            }
            else if (high < 0.08) all.Add([(x - wide / 2, y), (x + wide / 2, y)]);
            else Scribble(all, x, y, wide, high, seed);
        }
        return all;
    }

    private static (double X, double Y)[] Curve(Func<double, (double X, double Y)> at, int steps = 16) => [.. Enumerable.Range(0, steps + 1).Select(i => at(i / (double)steps))];

    private static void Heart(List<(double X, double Y)[]> to, double x, double y, double wide)
    {
        for (var k = 1.0; k > 0.25; k -= 0.3)
        {
            var size = k * wide;
            (double X, double Y) Half(double t, int side)
            {
                var (a, b, c, d) = ((1 - t) * (1 - t) * (1 - t), 3 * t * (1 - t) * (1 - t), 3 * t * t * (1 - t), t * t * t);
                return (x + side * size * (b * 0.75 + c * 0.45), y + size * (a * 0.5 - c * 0.6 - d * 0.2));
            }
            to.Add([.. Curve(t => Half(t, -1)), .. Curve(t => Half(1 - t, 1))]);
        }
    }

    private static void Scribble(List<(double X, double Y)[]> to, double x, double y, double wide, double high, long seed)
    {
        var random = (ulong)(seed * -0x61c8864680b583ebL) | 1;
        double Wobble() { random ^= random << 13; random ^= random >> 7; random ^= random << 17; return random % 2000 / 1000.0 - 1; }
        var (hw, hh) = (wide / 2 - Pen * 0.55, high / 2 - Pen * 0.55);
        if (hw <= 0 || hh <= 0) return;
        var (ax, ay) = (Math.Cos(0.98), -Math.Sin(0.98));
        var far = hw * Math.Abs(ay) + hh * Math.Abs(ax);
        var count = Math.Max(2, (int)Math.Round(2 * far / (Pen * 0.72)));
        for (var i = 0; i <= count; i++)
        {
            var (b1, b2) = (Wobble(), Wobble());
            var off = -far + 2 * far * i / count;
            var (ox, oy) = (-ay * off, ax * off);
            var (dx, dy, px, py) = (ax / hw, ay / hh, ox / hw, oy / hh);
            var (a, b) = (dx * dx + dy * dy, dx * px + dy * py);
            var inside = b * b - a * (px * px + py * py - 1);
            if (inside <= 0) continue;
            var (from, end) = ((-b - Math.Sqrt(inside)) / a, (-b + Math.Sqrt(inside)) / a);
            var give = Math.Min(Pen * 0.42, (end - from) * 0.2);
            (from, end) = (from + give * b1, end + give * b2);
            to.Add([(x + ox + ax * from, y + oy + ay * from), (x + ox + ax * end, y + oy + ay * end)]);
        }
    }
}

internal sealed class Pane(int size, double body)
{
    private const int Lines = 4;
    private readonly float[] cover = new float[size * size], ink = new float[size * size], sweep = new float[size + 2];
    private readonly List<(double X, int Way)>[] hits = [.. Enumerable.Range(0, size * Lines).Select(_ => new List<(double, int)>())];
    public int Size => size;
    public uint[] Bits { get; } = new uint[size * size];

    private (double X, double Y) Put((double X, double Y) at, double turn, Pose p)
    {
        var a = (turn + p.Tilt) * Math.PI / 180;
        var (x, y) = ((at.X - 0.5) * body, (at.Y - 0.5) * body);
        return (x * Math.Cos(a) - y * Math.Sin(a) + size / 2.0 + p.X * body, x * Math.Sin(a) + y * Math.Cos(a) + size / 2.0 + p.Y * body);
    }

    public void Draw((double X, double Y)[] outline, Pose p, uint petals, uint eyes)
    {
        Array.Clear(ink);
        Fill([.. outline.Select(o => Put(o, p.Turn, p))]);
        foreach (var line in Figure.Eyes(p))
            for (var i = 1; i < line.Length; i++) Stroke(Put(line[i - 1], 0, p), Put(line[i], 0, p), body * Figure.Pen / 2);
        for (var i = 0; i < Bits.Length; i++)
        {
            var (b, e) = (cover[i], ink[i]);
            var all = e + b * (1 - e);
            if (all <= 0) { Bits[i] = 0; continue; }
            uint One(int shift) => (uint)((((eyes >> shift) & 255) * e + ((petals >> shift) & 255) * b * (1 - e)) + 0.5f);
            Bits[i] = (uint)(all * 255 + 0.5f) << 24 | One(16) << 16 | One(8) << 8 | One(0);
        }
    }

    private void Fill((double X, double Y)[] edge)
    {
        foreach (var h in hits) h.Clear();
        for (var i = 0; i < edge.Length; i++)
        {
            var (a, b) = (edge[i], edge[(i + 1) % edge.Length]);
            if (a.Y == b.Y) continue;
            var way = a.Y < b.Y ? 1 : -1;
            if (way < 0) (a, b) = (b, a);
            var (first, last) = (Math.Max(0, (int)Math.Ceiling(a.Y * Lines - 0.5)), Math.Min(hits.Length - 1, (int)Math.Ceiling(b.Y * Lines - 0.5) - 1));
            for (var l = first; l <= last; l++) hits[l].Add((a.X + ((l + 0.5) / Lines - a.Y) * (b.X - a.X) / (b.Y - a.Y), way));
        }
        for (var y = 0; y < size; y++)
        {
            Array.Clear(sweep);
            for (var l = y * Lines; l < (y + 1) * Lines; l++)
            {
                hits[l].Sort((a, b) => a.X.CompareTo(b.X));
                var wound = 0;
                for (var i = 0; i + 1 < hits[l].Count; i++) if ((wound += hits[l][i].Way) != 0) Span(hits[l][i].X, hits[l][i + 1].X);
            }
            var sum = 0f;
            for (var x = 0; x < size; x++) cover[y * size + x] = Math.Clamp((sum += sweep[x]) / Lines, 0, 1);
        }
    }

    private void Span(double from, double to) { Edge(from, 1); Edge(to, -1); }

    private void Edge(double at, float way)
    {
        var x = Math.Clamp(at, 0, size);
        var cell = (int)x;
        var part = (float)(x - cell);
        sweep[cell] += way * (1 - part);
        sweep[cell + 1] += way * part;
    }

    private void Stroke((double X, double Y) a, (double X, double Y) b, double round)
    {
        var (dx, dy) = (b.X - a.X, b.Y - a.Y);
        var long2 = dx * dx + dy * dy;
        var (l, r) = (Math.Max(0, (int)(Math.Min(a.X, b.X) - round - 1)), Math.Min(size - 1, (int)(Math.Max(a.X, b.X) + round + 1)));
        var (t, u) = (Math.Max(0, (int)(Math.Min(a.Y, b.Y) - round - 1)), Math.Min(size - 1, (int)(Math.Max(a.Y, b.Y) + round + 1)));
        for (var y = t; y <= u; y++)
            for (var x = l; x <= r; x++)
            {
                var (px, py) = (x + 0.5 - a.X, y + 0.5 - a.Y);
                var k = long2 > 0 ? Math.Clamp((px * dx + py * dy) / long2, 0, 1) : 0;
                var near = (float)Math.Clamp(round + 0.5 - Math.Sqrt((px - k * dx) * (px - k * dx) + (py - k * dy) * (py - k * dy)), 0, 1);
                ref var was = ref ink[y * size + x];
                if (near > was) was = near;
            }
    }
}
