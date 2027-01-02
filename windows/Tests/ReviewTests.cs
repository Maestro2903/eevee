using Xunit;

namespace Eevee.Tests;

public class ReviewTests
{
    private static async Task<(Assistant It, Still Brain, KeyRing Ring, Prefs Prefs)> Ready(params string[] keys)
    {
        var (safe, brain, prefs) = (new Memory(), new Still(), new Prefs());
        foreach (var k in keys) safe.Write(k, "sk-" + new string('a', 40));
        var ring = new KeyRing(safe, prefs, new Pretend(_ => (200, """{"data":[{"id":"some-model","display_name":"Some"}]}""")));
        var it = new Assistant(brain, ring, prefs, (_, _) => { });
        await it.Launch();
        return (it, brain, ring, prefs);
    }

    [Fact]
    public async Task AProviderWithoutAKeyIsNeverChosen()
    {
        var (it, brain, ring, prefs) = await Ready("claude", "deepgram");
        ring.Use(Service.Groq);
        ring.Use(Service.ElevenLabs);
        Assert.True(it.Setup == Setup.Ready && ring.Mind == Service.Claude && ring.Speech == Service.Deepgram && brain.Started == 1);
        prefs.Set("mind", "groq");
        var safe = new Memory();
        safe.Write("claude", "sk-ant-" + new string('a', 40));
        Assert.True(new KeyRing(safe, prefs).CanWrite);
    }

    [Fact]
    public async Task ChoosingAModelNeverRestartsTheBrain()
    {
        var (_, brain, ring, _) = await Ready("claude", "deepgram");
        ring.Choose(Service.Claude, "some-model");
        ring.Choose(Service.Claude, "another");
        Assert.Equal(1, brain.Started);
        Assert.Equal(2, brain.Sent.Count(s => s.Text("type") == "minds"));
        Assert.Equal("another", brain.Last("minds")!.Text("mind_talk"));
        ring.Forget(Service.Deepgram);
        Assert.Equal(2, brain.Started);
    }

    private sealed class Slow : IBrain
    {
        public TaskCompletionSource Up { get; private set; } = new();
        public List<string> Sent { get; } = [];
        public event Action<System.Text.Json.Nodes.JsonObject>? Came { add { } remove { } }
        public event Action? Ended;
        public Task Start(System.Text.Json.Nodes.JsonObject config) => Up.Task;
        public void Stop() { }
        public void Send(string type, System.Text.Json.Nodes.JsonObject? data = null) => Sent.Add(type);
        public void Write(string talk, Action ended) { }
        public ILine Talk(string talk, Call call, Action<byte[]> sound, Action hush, Action ended) => new Still.Line();
        public void Break() { Up = new(); Ended!(); }
    }

    [Fact]
    public async Task WhatIsTypedDuringARestartIsNotLost()
    {
        var (safe, prefs, brain) = (new Memory(), new Prefs(), new Slow());
        safe.Write("claude", "sk-ant-" + new string('a', 40));
        var it = new Assistant(brain, new KeyRing(safe, prefs), prefs, (_, _) => { });
        var first = it.Launch();
        brain.Up.SetResult();
        await first;
        Assert.True(it.Type("hello"));
        brain.Break();
        Assert.False(it.Type("are you there?"));
        Assert.True(it.Setup == Setup.Ready && it.Notice is not null && brain.Sent.Count(s => s == "text") == 1);
        brain.Up.SetResult();
        await CoreTests.Until(() => it.Type("are you there?"), 5);
    }

    [Fact]
    public async Task SmallThingsStayAsTheUserLeftThem()
    {
        var (it, _, ring, _) = await Ready("claude");
        Assert.Equal("boss", it.CallsYou);
        it.CallsYou = "";
        Assert.Equal("", it.CallsYou);
        it.Type("one");
        it.Correct("one");
        var said = Part.None;
        it.Changed += p => said |= p;
        it.NewChat();
        Assert.True(it.Correcting is null && said.HasFlag(Part.Given));
        await ring.Take("sk-ant-" + new string('b', 40), Service.Groq);
        Assert.Equal(Service.Groq, ring.Moved!.Value.From);
    }

    [Fact]
    public void ALongCommandSaysThatItIsLonger()
    {
        Assert.Null(Asking.Longer("dir", 15, 80));
        Assert.Contains("42 lines", Asking.Longer("echo hi" + new string('\n', 41) + "del x", 15, 80));
        Assert.Contains("2000 characters", Asking.Longer(new string('x', 2000), 15, 80));
        Assert.NotNull(Asking.Longer(new string('\u6f22', 700), 15, 80));
        Assert.Null(Asking.Longer(new string('x', 700), 15, 80));
    }
}
