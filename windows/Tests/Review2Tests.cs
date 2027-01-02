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
    public void AFileInADialogIsAskedAboutEvenByItsName()
    {
        var name = new Control("Edit", "Name report.txt", Box: true);
        Assert.IsType<Verdict.Ask>(HandRules.Click(name, "notepad", "double_click"));
        Assert.IsType<Verdict.Ask>(HandRules.Click(name, "notepad", "left_click_drag"));
        Assert.IsType<Verdict.Go>(HandRules.Click(name, "notepad"));
        Assert.IsType<Verdict.No>(HandRules.Click(name, "notepad", "right_click"));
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

public class PlanTests
{
    private static string Token(string aud, string nonce, double until, string iss = ChatGPTPlan.Issuer) => "a." + Proof.Web(System.Text.Encoding.UTF8.GetBytes(new JsonObject { ["iss"] = iss, ["aud"] = aud, ["nonce"] = nonce, ["exp"] = until, ["email"] = "me@mail.example" }.ToJsonString())) + ".c";

    [Fact]
    public void OnlyItsOwnSignInIsBelieved()
    {
        var now = DateTimeOffset.UtcNow;
        var later = now.ToUnixTimeSeconds() + 60.0;
        Assert.Equal("me@mail.example", ChatGPTPlan.Claims(Token("c", "n", later), "c", "n", now).Text("email"));
        foreach (var bad in new[] { Token("x", "n", later), Token("c", "x", later), Token("c", "n", later - 120), Token("c", "n", later, "https://evil.example"), "a.b", "" }) Assert.Throws<SignInProblem>(() => ChatGPTPlan.Claims(bad, "c", "n", now));
    }

    [Fact]
    public async Task ASignInIsTradedKeptAndRenewedOnce()
    {
        var (safe, prefs, brain, asked) = (new Memory(), new Prefs(), new Still(), new List<string>());
        var web = new HttpClient(new Trading(asked));
        var it = new Assistant(brain, new KeyRing(safe, prefs, new Pretend(_ => (503, ""))), prefs, (_, _) => { });
        it.Use(safe, t => new RelaySetup(t, "none", () => null), _ => Task.FromResult(true));
        safe.Write("chatgpt", new ChatGPTPlan("client", "host", "old", "refresh-1", "me@mail.example", DateTimeOffset.UtcNow.AddMinutes(5)).Kept());
        it.Ring.Again();
        Assert.Equal((Service.ChatGPT, "old"), (it.Ring.Mind, it.Ring.ForBrain().Text("mind_key")));
        var plan = await ChatGPTPlan.Of(safe.Read("chatgpt"))!.Renewed(web);
        Assert.Equal(("new", "refresh-2"), (plan.Access, plan.Refresh));
        Assert.Contains("refresh-1", asked.Single());
        Assert.DoesNotContain("refresh", plan.ToString());
        await Assert.ThrowsAsync<Declined>(() => (plan with { Refresh = "gone" }).Renewed(web));
        it.Ring.Forget(Service.ChatGPT);
        Assert.Equal("", safe.Read("chatgpt"));
    }

    private sealed class Full : ISafe
    {
        private readonly Memory inside = new();
        public bool Refuses { get; set; }
        public bool Shut { get; set; }
        public string Read(string name) => Shut ? "" : inside.Read(name);
        public bool Write(string name, string value) => !Refuses && inside.Write(name, value);
    }

    [Fact]
    public void ARenewedSignInOutlivesAFailedSave()
    {
        var safe = new Full();
        var ring = new KeyRing(safe, new Prefs(), new Pretend(_ => (503, "")));
        ChatGPTPlan Plan(string n) => new("client", "host", "access-" + n, "refresh-" + n, "me@mail.example", DateTimeOffset.UtcNow.AddHours(1));
        Assert.True(ring.TakePlan(Plan("1")));
        safe.Refuses = true;
        Assert.False(ring.TakePlan(Plan("x")));
        Assert.True(ring.TakePlan(Plan("2"), true));
        Assert.Equal(("refresh-2", "access-2"), (ring.Plan!.Refresh, ring.Key(Service.ChatGPT)));
        Assert.True(ring.TakePlan(Plan("3"), true));
        ring.SavePlan();
        Assert.Equal("refresh-3", ring.Plan!.Refresh);
        safe.Refuses = false;
        ring.SavePlan();
        Assert.Equal("refresh-3", ChatGPTPlan.Of(safe.Read("chatgpt"))!.Refresh);
        safe.Refuses = true;
        ring.TakePlan(Plan("4"), true);
        safe.Refuses = false;
        safe.Write("chatgpt", Plan("signed in again").Kept());
        ring.SavePlan();
        Assert.Equal("refresh-signed in again", ring.Plan!.Refresh);
        safe.Write("chatgpt", "");
        Assert.Null(ring.Plan);
        Assert.True(ring.TakePlan(Plan("5")));
        (safe.Refuses, safe.Shut) = (true, true);
        Assert.True(ring.TakePlan(Plan("6"), true));
        ring.SavePlan();
        Assert.Equal("refresh-6", ring.Plan!.Refresh);
        (safe.Refuses, safe.Shut) = (false, false);
        ring.SavePlan();
        Assert.Equal("refresh-6", ChatGPTPlan.Of(safe.Read("chatgpt"))!.Refresh);
        safe.Refuses = true;
        ring.TakePlan(Plan("7"), true);
        safe.Refuses = false;
        ring.Forget(Service.ChatGPT);
        Assert.Null(ring.Plan);
    }

    private sealed class Trading(List<string> asked) : HttpMessageHandler
    {
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage r, CancellationToken until)
        {
            var form = await r.Content!.ReadAsStringAsync(until);
            if (form.Contains("gone")) return new HttpResponseMessage(HttpStatusCode.BadRequest) { Content = new StringContent("{\"error\":\"invalid_grant\"}") };
            asked.Add(form);
            return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("{\"access_token\":\"new\",\"refresh_token\":\"refresh-2\",\"expires_in\":3600}") };
        }
    }

    [Theory]
    [InlineData("https://www.instagram.com/x", true)]
    [InlineData("https://m.facebook.com/login", true)]
    [InlineData("https://instagram.com.evil.example/", false)]
    [InlineData("https://evilinstagram.com/", false)]
    [InlineData("http://www.instagram.com/", false)]
    [InlineData("https://www.instagram.com@evil.example/", false)]
    public void InstagramsWindowStaysThere(string address, bool stays) => Assert.Equal(stays, InstagramPage.Belongs(address));
}
