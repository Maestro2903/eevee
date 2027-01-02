using System.Text.Json.Nodes;
using Xunit;

namespace Eevee.Tests;

public class SketchTests
{
    [Fact]
    public void OnlySoundMarksAreDrawn()
    {
        var e = (JsonObject)JsonNode.Parse("""{"marks":[{"kind":"circle","box":[10,20,30,40],"label":"A"},{"kind":"step","box":[1,2,3,4]},{"kind":"step","box":[5,6,7,8]},{"kind":"bomb","box":[1,2,3,4]},{"kind":"box","box":[1,2,3]},{"kind":"box","box":[1,2,3,1e300]},{"kind":"box","box":[1,2,900,4]}]}""")!;
        var all = Mark.Of(e, (x, y) => x > 800 ? null : (x / 2.0, y / 2.0));
        Assert.Equal([(MarkKind.Circle, 5.0, 0), (MarkKind.Step, 0.5, 1), (MarkKind.Step, 2.5, 2)], all.Select(m => (m.Kind, m.X1, m.Number)));
        foreach (var kind in Enum.GetValues<MarkKind>()) Assert.All(new Mark(kind, 5, 5, 5, 5, "", 0).Strokes().SelectMany(s => s), p => Assert.True(double.IsFinite(p.X) && double.IsFinite(p.Y)));
    }

    [Fact]
    public void WhatWasCircledIsWhatIsLookedAt()
    {
        Assert.Null(Mark.Area([], 100, 100));
        Assert.Equal((330.0, 290.0, 340.0, 220.0), Mark.Area([(500, 400)], 1920, 1080));
        Assert.Equal((0.0, 0.0, 314.0, 214.0), Mark.Area([(5, 5), (300, 200)], 1920, 214)!.Value with { W = 314, H = 214 });
    }

    [Fact]
    public void LinesAreSmoothAndStayInside()
    {
        var c = new Canvas(40, 20);
        c.Stroke([(-5, 10), (50, 10)], 4, 0xFFFFFFFF);
        byte At(int x, int y) => c.Bits[(y * 40 + x) * 4 + 3];
        Assert.Equal((255, 255, 0, 0), (At(20, 9), At(20, 10), At(20, 5), At(20, 14)));
        c.Clear();
        c.Pill(5, 5, 20, 10, 5, 0x80FFFFFF);
        Assert.InRange(At(15, 10), 127, 129);
        Assert.True(At(5, 5) < 40 && c.Bits[(10 * 40 + 15) * 4] <= At(15, 10));
        Assert.Equal([(0.0, 0.0), (5.0, 0.0)], Canvas.Part([(0, 0), (10, 0)], 0.5));
    }
}
