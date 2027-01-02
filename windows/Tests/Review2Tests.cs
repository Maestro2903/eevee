using System.Net;
using System.Text.Json.Nodes;
using Xunit;

namespace Eevee.Tests;

public class Review2Tests
{
    private sealed class Later { public List<(TimeSpan After, Action Act)> All { get; } = []; public void Add(TimeSpan t, Action a) => All.Add((t, a)); public void Run(double most = 1e9) { var now = All.Where(a => a.After.TotalSeconds <= most).ToList(); All.RemoveAll(now.Contains); foreach (var (_, act) in now) act(); } }

    private static (Assistant It, Still Brain, Memory Safe, Prefs Prefs, Later Later) Made(Prefs? prefs = null, Memory? safe = null)
    {
        var (brain, later) = (new Still(), new Later());
        prefs ??= new Prefs();
        safe ??= new Memory();
        if (safe.Read("claude").Length == 0) safe.Write("claude", "sk-ant-" + new string('a', 40));
        var it = new Assistant(brain, new KeyRing(safe, prefs, new Pretend(_ => (503, ""))), prefs, later.Add);
        it.Use(safe, t => new RelaySetup(t, "none", () => null), _ => Task.FromResult(true));
        return (it, brain, safe, prefs, later);
    }

    [Fact]
    public async Task WhatWasAskedBeforeARestartDoesNotStayBusy()
    {
        var (it, brain, _, _, later) = Made();
        await it.Launch();
        it.DraftRoutine("every friday");
        it.FindSongs("m83");
        it.ConnectMail("me@mail.example", "x");
        it.LoadMail("a");
        brain.Break();
        later.Run(10);
        await CoreTests.Until(() => brain.Started == 2 && !it.Drafting, 5);
        Assert.False(it.Drafting || it.Seeking || it.MailBusy || it.Mail.Loading);
        it.DraftRoutine("every friday");
        later.Run();
        Assert.True(!it.Drafting && it.RoutineProblem!.Contains("too long"));
    }

    [Fact]
    public async Task AnAnsweredCardGoesAwayByItself()
    {
        var (it, brain, _, _, later) = Made();
        await it.Launch();
        it.InWindow = () => false;
        brain.Say("""{"type":"card","id":"a","kind":"approval","data":{"verb":"send","status":"waiting"}}""");
        Assert.True(it.Shown);
        brain.Say("""{"type":"card","id":"a","kind":"approval","data":{"verb":"send","status":"done"}}""");
        later.Run(6);
        Assert.False(it.Shown);
        brain.Say("""{"type":"card","id":"r","kind":"reply","data":{"name":"Meera","moods":["nice"]}}""");
        Assert.Equal(["r"], it.Floating);
    }

    [Fact]
    public async Task NewsAsksHowQuietItIsAndOnlyThenListens()
    {
        var (it, brain, _, _, later) = Made();
        await it.Launch();
        it.Quiet = () => "locked";
        brain.Say("""{"type":"news_state","id":"n"}""");
        await CoreTests.Until(() => brain.Last("answer")?.Text("id") == "n", 5);
        Assert.Equal("locked", brain.Last("answer")!.Text("state"));
        var wave = new byte[44 + 32000];
        wave[0] = (byte)'R';
        BitConverter.GetBytes(32000u).CopyTo(wave, 28);
        Assert.Equal(1, Assistant.WaveSeconds(Convert.ToBase64String(wave)));
        brain.Say($$"""{"type":"news","line":"From Meera.","listen":true,"audio":"{{Convert.ToBase64String(wave)}}"}""");
        Assert.Contains(later.All, a => Math.Abs(a.After.TotalSeconds - 1.5) < 0.01);
    }

    private sealed class Away : HttpMessageHandler { public int Status { get; set; } protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage r, CancellationToken until) => Status == 0 ? throw new HttpRequestException("away") : Task.FromResult(new HttpResponseMessage((HttpStatusCode)Status) { Content = new StringContent("{}") }); }

    private static (Assistant It, Still Brain, Memory Safe, Prefs Prefs, Vault Vault) Locked(int status)
    {
        var (safe, prefs, brain) = (new Memory(), new Prefs(), new Still());
        prefs.Set("keysInCloud", true);
        (prefs as Prefs).Set("ownAddress", "http://localhost:11434/v1");
        prefs.Set("model.own", "llama");
        prefs.Set("mind", "claude");
        var v = new Vault(safe, prefs, () => new Relay("https://made-up.example", "k", "m", false, null), new Away { Status = status });
        var it = new Assistant(brain, new KeyRing(v, prefs, new Pretend(_ => (503, ""))), prefs, (_, _) => { }, a => a());
        it.Use(v, t => new RelaySetup(t, "none", () => null), _ => Task.FromResult(true));
        it.Use(v);
        return (it, brain, safe, prefs, v);
    }

    [Fact]
    public async Task TheChosenAIStaysAndNothingIsWrittenWhileTheKeysAreAway()
    {
        var (it, brain, safe, prefs, _) = Locked(0);
        Assert.Equal("claude", prefs.Text("mind"));
        await it.Launch();
        Assert.True(it.KeysAway);
        it.AddPlugs([Plug.At("Linear", "https://mcp.linear.app/mcp")]);
        Assert.True(safe.Read("plugs") == "" && it.Plugs.Count == 0 && brain.Last("plugs") is null);
        Assert.Equal(1, brain.Started);
        brain.Break();
        await it.Retry();
        Assert.Equal(2, brain.Started);
    }

    [Fact]
    public async Task ARefusedRelayCanBeLeft()
    {
        var (it, _, safe, prefs, v) = Locked(401);
        await it.Launch();
        Assert.True(it.Setup == Setup.Failed && v is { On: true, IsOpen: false });
        v.StartAgain();
        await CoreTests.Until(() => it.Setup != Setup.Failed, 5);
        Assert.False(v.On || prefs.Yes("keysInCloud"));
    }

    [Fact]
    public async Task TheSignInsDoorWaitsForItsOwnCaller()
    {
        using var door = new Door("/google/abc", "Google");
        using var web = new HttpClient();
        Assert.Equal(HttpStatusCode.NotFound, (await web.GetAsync($"http://127.0.0.1:{door.Port}/google?code=x")).StatusCode);
        var rings = door.Ring(default, 5);
        Assert.False(rings.IsCompleted);
        (await web.GetAsync($"http://127.0.0.1:{door.Port}/google/abc?code=y")).Dispose();
        Assert.Equal("y", (await rings)["code"]);
        Assert.DoesNotContain("secret", new Relay("https://a", "secret", "secret", true, null).ToString());
    }
}

public class NearTests
{
    [Fact]
    public void ThisPCTalksUntilThereIsAKeyForAVoice()
    {
        var (safe, prefs) = (new Memory(), new Prefs());
        var ring = new KeyRing(safe, prefs, new Pretend(_ => (503, "")));
        Assert.Equal((Service.Deepgram, false), (ring.Speech, ring.Works(ring.Speech)));
        ring.HearsHere = true;
        Assert.Equal((Service.ThisPC, true, "mac"), (ring.Speech, ring.Works(ring.Speech), ring.ForBrain().Text("speech")));
        safe.Write("mac", "something of the vault's");
        ring.Forget(Service.ThisPC);
        ring.Refused(Service.ThisPC);
        ring.Keep(Service.ThisPC);
        Assert.Equal(("something of the vault's", "", true), (safe.Read("mac"), ring.Key(Service.ThisPC), ring.Works(Service.ThisPC)));
        safe.Write("deepgram", new string('a', 40));
        ring.Again();
        Assert.Equal(Service.Deepgram, ring.Speech);
        ring.Use(Service.ThisPC);
        ring.Again();
        Assert.Equal(Service.ThisPC, ring.Speech);
    }
}
