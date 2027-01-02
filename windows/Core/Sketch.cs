using System.Text.Json.Nodes;

namespace Eevee;

public enum MarkKind { Point, Circle, Box, Underline, Arrow, Step }

public sealed record Mark(MarkKind Kind, double X1, double Y1, double X2, double Y2, string Label, int Number)
{
    public double Left => Math.Min(X1, X2);
    public double Top => Math.Min(Y1, Y2);
    public double Wide => Math.Abs(X2 - X1);
    public double High => Math.Abs(Y2 - Y1);

    public static IReadOnlyList<Mark> Of(JsonObject e, Func<int, int, (double X, double Y)?> place)
    {
        List<Mark> all = [];
        foreach (var m in e.Objects("marks").Take(12))
        {
            if (!Enum.TryParse<MarkKind>(m.Text("kind"), true, out var kind) || m["box"] is not JsonArray { Count: 4 } box) continue;
            int? At(int i) => box[i] is JsonValue v && v.TryGetValue<double>(out var d) && double.IsFinite(d) && Math.Abs(d) < 1e6 ? (int)d : null;
            if (At(0) is not { } a || At(1) is not { } b || At(2) is not { } c || At(3) is not { } d || place(a, b) is not { } from || place(c, d) is not { } to) continue;
            var label = m.Text("label");
            all.Add(new Mark(kind, from.X, from.Y, to.X, to.Y, label.Length > 60 ? label[..60] : label, kind == MarkKind.Step ? all.Count(x => x.Kind == MarkKind.Step) + 1 : 0));
        }
        return all;
    }

    public IReadOnlyList<IReadOnlyList<(double X, double Y)>> Strokes()
    {
        var (mx, my) = (Left + Wide / 2, Top + High / 2);
        switch (Kind)
        {
            case MarkKind.Circle:
                var (a, b) = (Math.Max(Wide / 2 * 1.14 + 11, 30), Math.Max(High / 2 * 1.14 + 11, 30));
                return [[.. Enumerable.Range(0, 73).Select(i => { var t = i / 72.0; var (turn, grow) = (-2.2 + t * (2 * Math.PI + 0.42), 0.965 + t * 0.06); return (mx + Math.Cos(turn) * a * grow, my + Math.Sin(turn) * b * grow); })]];
            case MarkKind.Underline: return [[(Left - 3, Top + High + 4), (Left + Wide + 3, Top + High + 5)]];
            case MarkKind.Arrow:
                var (dx, dy) = (X2 - X1, Y2 - Y1);
                var far = Math.Max(1, Math.Sqrt(dx * dx + dy * dy));
                var bow = Math.Min(46, far * 0.16);
                var (cx, cy) = ((X1 + X2) / 2 + dy / far * bow, (Y1 + Y2) / 2 - dx / far * bow);
                var (back, head) = (Math.Atan2(cy - Y2, cx - X2), Math.Clamp(far * 0.14, 11, 20));
                return [[.. Enumerable.Range(0, 25).Select(i => { var t = i / 24.0; return ((1 - t) * (1 - t) * X1 + 2 * t * (1 - t) * cx + t * t * X2, (1 - t) * (1 - t) * Y1 + 2 * t * (1 - t) * cy + t * t * Y2); })],
                    [(X2 + Math.Cos(back + 0.5) * head, Y2 + Math.Sin(back + 0.5) * head), (X2, Y2), (X2 + Math.Cos(back - 0.5) * head, Y2 + Math.Sin(back - 0.5) * head)]];
            default:
                var gap = Kind == MarkKind.Point ? 5 : 7;
                var (l, t0, r, d) = (Left - gap, Top - gap, Left + Wide + gap, Top + High + gap);
                var round = Math.Min(Kind == MarkKind.Point ? 10 : 14, Math.Min(r - l, d - t0) / 2.2);
                List<(double, double)> line = [];
                foreach (var (x, y, start) in new[] { (r - round, t0 + round, -Math.PI / 2), (r - round, d - round, 0.0), (l + round, d - round, Math.PI / 2), (l + round, t0 + round, Math.PI) })
                    for (var i = 0; i <= 8; i++) line.Add((x + Math.Cos(start + i * Math.PI / 16) * round, y + Math.Sin(start + i * Math.PI / 16) * round));
                line.Add(line[0]);
                return [line];
        }
    }

    public static (double X, double Y, double W, double H)? Area(IReadOnlyList<(double X, double Y)> ink, double wide, double high)
    {
        if (ink.Count == 0) return null;
        var (l, t, r, b) = (ink.Min(p => p.X), ink.Min(p => p.Y), ink.Max(p => p.X), ink.Max(p => p.Y));
        var (dx, dy) = r - l < 24 && b - t < 24 ? (170, 110) : (Math.Max(14, (r - l) * 0.08), Math.Max(14, (b - t) * 0.08));
        (l, t, r, b) = (Math.Max(0, Math.Floor(l - dx)), Math.Max(0, Math.Floor(t - dy)), Math.Min(wide, Math.Ceiling(r + dx)), Math.Min(high, Math.Ceiling(b + dy)));
        return r - l < 4 || b - t < 4 ? null : (l, t, r - l, b - t);
    }
}

public sealed class Canvas(int wide, int high)
{
    public int Wide => wide;
    public int High => high;
    public byte[] Bits { get; } = new byte[checked(wide * high * 4)];

    public void Clear(byte alpha = 0) { if (alpha == 0) Array.Clear(Bits); else for (var i = 0; i < Bits.Length; i += 4) (Bits[i], Bits[i + 1], Bits[i + 2], Bits[i + 3]) = (0, 0, 0, alpha); }

    private void Put(int x, int y, double cover, uint colour)
    {
        var a = Math.Clamp(cover, 0, 1) * (colour >> 24) / 255;
        if (a <= 0) return;
        var i = (y * wide + x) * 4;
        for (var c = 0; c < 3; c++) Bits[i + c] = (byte)Math.Round((colour >> c * 8 & 255) * a + Bits[i + c] * (1 - a));
        Bits[i + 3] = (byte)Math.Round(255 * a + Bits[i + 3] * (1 - a));
    }

    public void Dot(int x, int y, double cover, uint colour) => Put(x, y, cover, colour);

    public void Stroke(IReadOnlyList<(double X, double Y)> line, double thick, uint colour)
    {
        if (line.Count == 0) return;
        var half = thick / 2;
        Dictionary<int, double> covers = [];
        for (var n = 0; n < Math.Max(1, line.Count - 1); n++)
        {
            var (a, b) = (line[n], line[Math.Min(n + 1, line.Count - 1)]);
            var (dx, dy) = (b.X - a.X, b.Y - a.Y);
            var far = dx * dx + dy * dy;
            for (var y = Math.Max(0, (int)(Math.Min(a.Y, b.Y) - half - 1)); y <= Math.Min(high - 1, (int)(Math.Max(a.Y, b.Y) + half + 1)); y++)
                for (var x = Math.Max(0, (int)(Math.Min(a.X, b.X) - half - 1)); x <= Math.Min(wide - 1, (int)(Math.Max(a.X, b.X) + half + 1)); x++)
                {
                    var (px, py) = (x + 0.5 - a.X, y + 0.5 - a.Y);
                    var t = far == 0 ? 0 : Math.Clamp((px * dx + py * dy) / far, 0, 1);
                    var (ox, oy) = (px - t * dx, py - t * dy);
                    var cover = half + 0.5 - Math.Sqrt(ox * ox + oy * oy);
                    if (cover <= 0) continue;
                    var at = y * wide + x;
                    covers[at] = Math.Max(covers.GetValueOrDefault(at), Math.Min(1, cover));
                }
        }
        foreach (var (at, cover) in covers) Put(at % wide, at / wide, cover, colour);
    }

    public void Pill(double l, double t, double w, double h, double round, uint colour)
    {
        for (var y = Math.Max(0, (int)t - 1); y <= Math.Min(high - 1, (int)(t + h) + 1); y++)
            for (var x = Math.Max(0, (int)l - 1); x <= Math.Min(wide - 1, (int)(l + w) + 1); x++)
            {
                var (dx, dy) = (Math.Abs(x + 0.5 - l - w / 2) - w / 2 + round, Math.Abs(y + 0.5 - t - h / 2) - h / 2 + round);
                var far = Math.Sqrt(Math.Pow(Math.Max(dx, 0), 2) + Math.Pow(Math.Max(dy, 0), 2)) + Math.Min(Math.Max(dx, dy), 0) - round;
                Put(x, y, 0.5 - far, colour);
            }
    }

    public static IReadOnlyList<(double X, double Y)> Part(IReadOnlyList<(double X, double Y)> line, double share)
    {
        if (share >= 1 || line.Count < 2) return line;
        var whole = line.Zip(line.Skip(1)).Sum(p => Math.Sqrt(Math.Pow(p.Second.X - p.First.X, 2) + Math.Pow(p.Second.Y - p.First.Y, 2)));
        var left = whole * Math.Max(0, share);
        List<(double, double)> part = [line[0]];
        for (var i = 1; i < line.Count && left > 0; i++)
        {
            var (dx, dy) = (line[i].X - line[i - 1].X, line[i].Y - line[i - 1].Y);
            var far = Math.Sqrt(dx * dx + dy * dy);
            var t = far == 0 ? 1 : Math.Min(1, left / far);
            part.Add((line[i - 1].X + dx * t, line[i - 1].Y + dy * t));
            left -= far;
        }
        return part;
    }
}
