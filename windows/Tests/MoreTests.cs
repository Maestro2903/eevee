using System.Buffers.Binary;
using System.Text;
using System.Text.Json.Nodes;
using Xunit;

namespace Eevee.Tests;

public class MoreTests
{
    private static async Task<(Assistant It, Still Brain, Prefs Prefs)> Ready()
    {
        var (safe, brain, prefs) = (new Memory(), new Still(), new Prefs());
        safe.Write("claude", "sk-ant-" + new string('a', 40));
        var it = new Assistant(brain, new KeyRing(safe, prefs, new Pretend(_ => (503, ""))), prefs, (wait, act) => { if (wait < TimeSpan.FromSeconds(1)) act(); });
        await it.Launch();
        return (it, brain, prefs);
    }

    [Theory]
    [InlineData("that's not so good", Feeling.Sad)]
    [InlineData("I love this", Feeling.Love)]
    [InlineData("hahaha", Feeling.Laugh)]
    [InlineData("It’s don’t", Feeling.No)]
    [InlineData("play a song", Feeling.Music)]
    [InlineData("good night", Feeling.Sleepy)]
    public void TheEyesFollowWhatIsSaid(string said, Feeling feels) => Assert.Equal(feels, Feelings.In(said));

    [Fact]
    public void NothingIsFeltWithoutASign() => Assert.Null(Feelings.In("seven chairs"));

    [Fact]
    public async Task OtherComputersTakeOnlyAnAddress()
    {
        var (it, brain, _) = await Ready();
        foreach (var bad in new[] { "", "-oProxyCommand=calc", "me@-x", "me@host;calc", "a b", "host:999999", "me@host\nx" }) Assert.False(it.AddComputer("Home", bad), bad);
        Assert.True(it.AddComputer(" Home ", "me@192.168.1.5:22"));
        Assert.False(it.AddComputer("home", "other"));
        Assert.Equal("""[{"name":"Home","address":"me@192.168.1.5:22"}]""", brain.Last("computers")!["items"]!.ToJsonString());
        it.RemoveComputer(it.Computers[0]);
        Assert.Empty(it.Computers);
    }

    [Fact]
    public async Task SearchFindsFilesForWhatIsTypedNow()
    {
        var (it, brain, _) = await Ready();
        it.FindAll("tax");
        Assert.Equal("tax", brain.Last("find")!.Text("query"));
        brain.Say("""{"type":"found","query":"old","items":[{"path":"C:\\old.pdf"}]}""");
        Assert.Empty(it.FoundFiles);
        brain.Say("""{"type":"found","query":"tax","items":[{"path":"C:\\Tax.pdf","name":"Tax.pdf"},{"path":""}]}""");
        Assert.Equal(["C:\\Tax.pdf"], it.FoundFiles);
        it.FindAll("");
        Assert.Empty(it.FoundFiles);
    }

    [Fact]
    public async Task CodingAgentsAreListedAndSetUpOnce()
    {
        var (it, brain, _) = await Ready();
        it.LookForCoders();
        brain.Say("""{"type":"coders","ready":false,"items":[{"id":"codex","name":"Codex","here":true,"get":"https://a.example"},{"id":"x","name":"X","here":true,"get":"file:///c:/x"}]}""");
        Assert.True(it.Coders.Count == 1 && !it.CodersReady);
        it.SetUpCoders(true);
        Assert.True(it.CodersWait && brain.Last("coders_set_up")!.Yes("on"));
        brain.Say("""{"type":"coders","ready":true,"items":[]}""");
        Assert.True(it.CodersReady && !it.CodersWait);
    }

    [Fact]
    public void AFilmIsOfferedOnlyAsGoodAsItIs()
    {
        Assert.Equal(["v0", "v1", "v2", "v3", "v4"], Tier.Offered(1920, 1080, 6_000_000, 30).Select(t => t.Id));
        Assert.Equal("v5", Tier.Offered(3840, 2160, 40_000_000, 60)[^1].Id);
        Assert.Equal(["v0", "v1"], Tier.Offered(640, 360, 900_000, 30).Select(t => t.Id));
        Assert.Equal((426, 240), Tier.Named("v0")!.Fits(1920, 1080));
        Assert.Equal((240, 426), Tier.Named("v0")!.Fits(1080, 1920));
        Assert.Equal(30, Tier.Pace(60, 30));
        Assert.Equal(24, Tier.Pace(24000.0 / 1001, 30));
    }

    private static List<(string Name, int At, int Size)> Boxes(byte[] all, int from, int until)
    {
        List<(string, int, int)> found = [];
        for (var at = from; at < until;)
        {
            var size = (int)BinaryPrimitives.ReadUInt32BigEndian(all.AsSpan(at));
            Assert.InRange(size, 8, until - at);
            found.Add((Encoding.ASCII.GetString(all, at + 4, 4), at, size));
            at += size;
        }
        return found;
    }

    [Fact]
    public void FramesAreTakenApartAndPutIntoAPiece()
    {
        byte[] flow = [0, 0, 0, 1, 0x67, 0x64, 0, 0x1F, 9, 0, 0, 0, 1, 0x68, 1, 2, 0, 0, 1, 0x65, 5, 6, 7, 0, 0, 0];
        var (data, sps, pps, key) = Reel.Framed(flow);
        Assert.True(key && sps!.SequenceEqual(new byte[] { 0x67, 0x64, 0, 0x1F, 9 }) && pps!.SequenceEqual(new byte[] { 0x68, 1, 2 }));
        Assert.Equal([0, 0, 0, 4, 0x65, 5, 6, 7], data);
        var start = new Reel(false, 30_000, 640, 360, 90, sps!, pps!, [], 350_000).Start();
        Assert.Equal(["ftyp", "moov"], Boxes(start, 0, start.Length).Select(b => b.Name));
        var piece = Reel.Piece(3, 288_000, [(data, 1000, true), (data, 1000, false)]);
        var all = Boxes(piece, 0, piece.Length);
        Assert.Equal(["styp", "moof", "mdat"], all.Select(b => b.Name));
        var inside = Boxes(piece, all[1].At + 8, all[1].At + all[1].Size);
        var run = Boxes(piece, inside[1].At + 8, inside[1].At + inside[1].Size).Single(b => b.Name == "trun");
        Assert.Equal(all[2].At + 8 - all[1].At, (int)BinaryPrimitives.ReadUInt32BigEndian(piece.AsSpan(run.At + 16)));
        Assert.Equal(8 + 2 * data.Length, all[2].Size);
    }

    [Fact]
    public void OddFramesDontBreakIt()
    {
        foreach (var odd in new byte[][] { [], [0], [0, 0, 1], [1, 2, 3], [0, 0, 1, 0, 0, 1], [0, 0, 1, 0x65] }) _ = Reel.Framed(odd);
        Assert.Single(Reel.Units([0, 0, 1, 0x65]));
    }
}
