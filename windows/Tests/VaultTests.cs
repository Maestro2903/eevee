using System.Net;
using System.Text.Json.Nodes;
using Xunit;

namespace Eevee.Tests;

public class VaultTests
{
    private sealed class Cloud : HttpMessageHandler
    {
        public Dictionary<string, (string Sealed, int Turn)> Boxes { get; } = [];
        public bool Away { get; set; }
        public int Version { get; set; } = 10;
        public Action? Before { get; set; }
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage r, CancellationToken until)
        {
            var said = r.Content is null ? null : Json.Read(await r.Content.ReadAsStringAsync(until));
            if (Away) throw new HttpRequestException("away");
            lock (Boxes)
            {
                var path = r.RequestUri!.AbsolutePath;
                if (path == "/health") return Say(200, new JsonObject { ["version"] = Version });
                Assert.Equal("Bearer m", r.Headers.Authorization!.ToString());
                var box = path["/keys/".Length..];
                if (r.Method == HttpMethod.Delete) { Boxes.Clear(); return Say(200, []); }
                if (r.Method == HttpMethod.Put)
                {
                    var before = Before; Before = null; before?.Invoke();
                    var turn = Boxes.TryGetValue(box, out var now) ? now.Turn : 0;
                    if (turn != said!.Whole("was")) return Say(409, []);
                    Boxes[box] = (said!.Text("sealed"), turn + 1);
                    return Say(200, new JsonObject { ["turn"] = turn + 1 });
                }
                return Boxes.TryGetValue(box, out var one) ? Say(200, new JsonObject { ["sealed"] = one.Sealed, ["turn"] = one.Turn }) : Say(404, []);
            }
        }
        private static HttpResponseMessage Say(int status, JsonObject o) => new((HttpStatusCode)status) { Content = new StringContent(o.ToJsonString()) };
    }

    private static Vault Made(Memory safe, Prefs prefs, Cloud cloud, bool relay = true) => new(safe, prefs, () => relay ? new Relay("https://made-up.example", "k", "m", false, null) : null, cloud) { Retry = TimeSpan.FromMilliseconds(20) };

    [Fact]
    public async Task EveryKeyMovesLockedAndComesBack()
    {
        var (safe, prefs, cloud) = (new Memory(), new Prefs(), new Cloud());
        safe.Write("claude", "ai-key");
        safe.Write("mail", "pw");
        safe.Write("cloudflare", "token");
        var v = Made(safe, prefs, cloud);
        await v.AsWished();
        Assert.True(v is { On: true, IsOpen: true, State: VaultState.Still }, v.Why);
        Assert.Equal(("", "", "token", "ai-key", "pw"), (safe.Read("claude"), safe.Read("mail"), safe.Read("cloudflare"), v.Read("claude"), v.Read("mail")));
        Assert.Equal("""{"anthropic":"ai-key"}""", new JsonObject(Sealing.Open(cloud.Boxes["ai"].Sealed, v.LockForPhones)!.Select(p => KeyValuePair.Create(p.Key, (JsonNode?)p.Value))).ToJsonString());
        Assert.Null(Sealing.Open(cloud.Boxes["mac"].Sealed, v.LockForPhones));
        v.Write("openai", "second");
        await v.Saved();
        Assert.Equal(("", "second"), (safe.Read("openai"), v.Read("openai")));
        var next = Made(safe, prefs, cloud);
        Assert.Equal("", next.Read("claude"));
        await next.Open();
        Assert.Equal(("ai-key", "second", "pw"), (next.Read("claude"), next.Read("openai"), next.Read("mail")));
        next.Write("openai", "");
        await next.Saved();
        Assert.Equal(("", ""), (next.Read("openai"), safe.Read("openai")));
    }

    [Fact]
    public async Task AKeyGivenWhileAwayIsNeverLost()
    {
        var (safe, prefs, cloud) = (new Memory(), new Prefs(), new Cloud());
        safe.Write("claude", "one");
        var v = Made(safe, prefs, cloud);
        await v.TurnOn();
        cloud.Away = true;
        v.Write("gemini", "new");
        v.Write("claude", "");
        await Task.Delay(60);
        Assert.Equal("new", safe.Read("gemini"));
        var next = Made(safe, prefs, cloud);
        Assert.True((await Assert.ThrowsAsync<VaultTrouble>(next.Open)).Away);
        cloud.Away = false;
        await v.Saved();
        await next.Open();
        await next.Saved();
        Assert.Equal(("new", ""), (next.Read("gemini"), next.Read("claude")));
        Assert.Equal("", safe.Read("gemini"));
    }

    [Fact]
    public async Task AChangeElsewhereIsJoined()
    {
        var (safe, prefs, cloud) = (new Memory(), new Prefs(), new Cloud());
        safe.Write("claude", "one");
        var v = Made(safe, prefs, cloud);
        await v.TurnOn();
        cloud.Before = () => cloud.Boxes["ai"] = (Sealing.Seal(new Dictionary<string, string> { ["anthropic"] = "one", ["groq"] = "theirs" }, v.LockForPhones), 7);
        v.Write("openai", "mine");
        await v.Saved();
        Assert.Equal(("one", "theirs", "mine"), (v.Read("claude"), v.Read("groq"), v.Read("openai")));
        Assert.Equal(3, Sealing.Open(cloud.Boxes["ai"].Sealed, v.LockForPhones)!.Count);
    }

    [Fact]
    public async Task OthersKeysAnOldRelayAndNoRelay()
    {
        var (safe, prefs, cloud) = (new Memory(), new Prefs(), new Cloud());
        safe.Write("claude", "one");
        cloud.Boxes["ai"] = (Sealing.Seal(new Dictionary<string, string> { ["anthropic"] = "x" }, Proof.Random(32)), 3);
        var v = Made(safe, prefs, cloud);
        cloud.Version = 3;
        await v.TurnOn();
        Assert.Equal(VaultState.Old, v.State);
        cloud.Version = 10;
        await v.TurnOn();
        Assert.True(v is { State: VaultState.Others, On: false } && safe.Read("claude") == "one");
        await v.TurnOn(true);
        Assert.True(v.On && v.Read("claude") == "one");
        var none = Made(new Memory(), new Prefs(), cloud, false);
        await none.TurnOn();
        Assert.Equal(VaultState.Failed, none.State);
    }

    [Fact]
    public async Task EeveeStartsWithoutItsKeysAndGoesOnWhenTheyAreBack()
    {
        var (safe, prefs, cloud, brain, later) = (new Memory(), new Prefs(), new Cloud(), new Still(), new List<Action>());
        safe.Write("claude", "sk-ant-" + new string('a', 40));
        await Made(safe, prefs, cloud).TurnOn();
        var v = Made(safe, prefs, cloud);
        cloud.Away = true;
        var it = new Assistant(brain, new KeyRing(v, prefs, new Pretend(_ => (503, ""))), prefs, (_, act) => later.Add(act), act => act());
        it.Use(v, t => new RelaySetup(t, "none", () => null), _ => Task.FromResult(true));
        it.Use(v);
        await it.Launch();
        Assert.True(it.KeysAway && it.Setup == Setup.Ready && brain.Config!.Yes("away") && !it.Type("hello") && it.Notice!.Contains("can’t be reached"));
        cloud.Away = false;
        foreach (var act in later.ToList()) act();
        await CoreTests.Until(() => !it.KeysAway && brain.Started == 2, 5);
        Assert.True(it.Ring.CanWrite && brain.Config!.Text("vault_key").Length == 43);
    }

    [Fact]
    public async Task TakingOverNeverLosesAKey()
    {
        var (safe, prefs, cloud) = (new Memory(), new Prefs(), new Cloud());
        safe.Write("claude", "ai-key");
        var v = Made(safe, prefs, cloud);
        await v.TurnOn();
        await Made(new Memory(), new Prefs(), cloud).TurnOn(true);
        var theirs = cloud.Boxes["ai"].Sealed;
        await v.RelayChanged();
        Assert.Equal(theirs, cloud.Boxes["ai"].Sealed);
        v.MayReplace();
        cloud.Away = true;
        await v.RelayChanged();
        Assert.True(!v.On && safe.Read("claude") == "ai-key", "broken off halfway, the keys are back on the PC");
        cloud.Away = false;
        var next = Made(safe, prefs, cloud);
        await next.AsWished();
        Assert.True(next.On && safe.Read("claude") == "" && next.Read("claude") == "ai-key" && cloud.Boxes["ai"].Sealed != theirs);
    }

    [Fact]
    public async Task SetupGoesOnWhereItIsNeeded()
    {
        Assert.Equal([SetupStep.Cloud, SetupStep.Mind, SetupStep.Voice, SetupStep.More], [Assistant.FirstStep(false, true, true), Assistant.FirstStep(true, false, true), Assistant.FirstStep(true, true, false), Assistant.FirstStep(true, true, true)]);
        var (safe, prefs, cloud, brain) = (new Memory(), new Prefs(), new Cloud(), new Still());
        var v = Made(safe, prefs, cloud);
        var it = new Assistant(brain, new KeyRing(v, prefs, new Pretend(_ => (503, ""))), prefs, (_, _) => { }, act => act());
        it.Use(v, t => new RelaySetup(t, "none", () => null), _ => Task.FromResult(true));
        it.Use(v);
        await it.Launch();
        Assert.True(it is { Introducing: true, Setup: Setup.NeedsKeys, Step: SetupStep.Cloud } && brain.Started == 0);
        await v.TurnOn();
        Assert.True(it is { OnCloudflare: true, Step: SetupStep.Cloud } && cloud.Boxes.Count == 2, "an empty PC starts there, and the page waits for Continue");
        it.Step = SetupStep.Mind;
        v.Write("claude", "sk-ant-" + new string('a', 40));
        await v.Saved();
        it.Ring.Again();
        await it.Launch();
        Assert.True(it is { Introducing: true, Setup: Setup.Ready, Step: SetupStep.Mind } && safe.Read("claude") == "");
        it.EndSetup();
        await it.Launch();
        Assert.True(it is { Introducing: false, Setup: Setup.Ready });
        it.Introduce(SetupStep.Cloud);
        Assert.Equal(SetupStep.Cloud, it.Step);
        it.Introduce();
        Assert.Equal(SetupStep.Cloud, it.Step);
    }
}
