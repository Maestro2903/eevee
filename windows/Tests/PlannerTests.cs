using System.Net;
using System.Security.Cryptography;
using System.Text.Json.Nodes;
using Xunit;

namespace Eevee.Tests;

public class PlannerTests
{
    private sealed class World : HttpMessageHandler
    {
        public List<(string How, string Url, string Said)> Asked { get; } = [];
        public string Scopes { get; set; } = string.Join(" ", GoogleAccess.Scopes);
        public string Sealed { get; private set; } = "";
        public string Key { get; private set; } = "";
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage r, CancellationToken until)
        {
            var said = r.Content is null ? "" : await r.Content.ReadAsStringAsync(until);
            var url = r.RequestUri!.ToString();
            lock (Asked) Asked.Add((r.Method.Method, url, said));
            var back = url switch
            {
                "https://oauth2.googleapis.com/token" => said.Contains("the-code") ? new JsonObject { ["refresh_token"] = "refresh", ["scope"] = Scopes }.ToJsonString() : "{}",
                "https://openrouter.ai/api/v1/auth/keys" => """{"key":"sk-or-made-up"}""",
                "https://made-up.workers.dev/google" when r.Method == HttpMethod.Put => Kept(r, said),
                "https://made-up.workers.dev/google" => Json.Read(said)?.Text("do") switch
                {
                    "me" => """{"address":"me@mail.example"}""",
                    "events" => """{"items":[{"id":"1","title":"Standup","start":"2027-03-01T09:00:00Z","end":"2027-03-01T09:30:00Z"},{"id":"2","title":"Holi","start":"2027-03-01","end":"2027-03-02","all_day":true,"can_change":false},{"title":"no id"}]}""",
                    "event_add" => """{"event":{"id":"3","title":"Lunch","start":"2027-03-02T12:00:00Z","end":"2027-03-02T13:00:00Z"}}""",
                    _ => "{}",
                },
                _ => "{}",
            };
            return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(back) };
        }
        private string Kept(HttpRequestMessage r, string said) { Sealed = Json.Read(said)!.Text("sealed"); Key = r.Headers.GetValues("X-Eevee-Key").Single(); return "{}"; }
        public JsonObject Last(string what) { lock (Asked) return Asked.Select(a => Json.Read(a.Said)).OfType<JsonObject>().Last(o => o.Text("do") == what); }
    }

    private static readonly string Client = "123-abc.apps.googleusercontent.com", Secret = "GOCSPX-" + new string('x', 20);

    private static async Task<(Assistant It, Still Brain, Memory Safe, World World, Prefs Prefs)> Ready(Func<string, string>? visits = null, bool google = false, Prefs? prefs = null)
    {
        var (safe, brain, world) = (new Memory(), new Still(), new World());
        prefs ??= new Prefs();
        safe.Write("claude", "sk-ant-" + new string('a', 40));
        if (google) safe.Write("google", new GoogleAccess(Client, Secret, "refresh", Proof.Random(32), "me@mail.example").Kept());
        var file = Path.Combine(Directory.CreateTempSubdirectory("eevee").FullName, "cloud.json");
        File.WriteAllText(file, """{"url":"https://made-up.workers.dev","key":"k","mac":"m"}""");
        var it = new Assistant(brain, new KeyRing(safe, prefs, new Pretend(_ => (503, ""))), prefs, (_, _) => { });
        it.Use(safe, t => new RelaySetup(t, file, () => null), _ => Task.FromResult(true));
        it.Use(url => { if (visits?.Invoke(url) is { Length: > 0 } back) _ = Task.Run(async () => { using var web = new HttpClient(); (await web.GetAsync(back)).Dispose(); }); }, name => Task.FromResult(name == "Paint" ? null : "It isn’t open."), world);
        await it.Launch();
        return (it, brain, safe, world, prefs);
    }

    private static string Part(string url, string name) => Uri.UnescapeDataString(url.Split(name + "=")[1].Split('&')[0]);

    private static async Task<JsonObject> Ask(Still brain, string type, string more)
    {
        var id = Guid.NewGuid().ToString();
        brain.Say($$"""{"type":"{{type}}","id":"{{id}}"{{more}}}""");
        await CoreTests.Until(() => brain.Last("answer")?.Text("id") == id, 5);
        return brain.Last("answer")!;
    }

    [Fact]
    public async Task GoogleIsSignedInSealedAndGivenToTheBrain()
    {
        var (it, brain, safe, world, _) = await Ready(url => $"{Part(url, "redirect_uri")}?state={Part(url, "state")}&code=the-code");
        await it.ConnectGoogle(Client, "");
        Assert.IsType<GoogleState.Failed>(it.GoogleState);
        await it.ConnectGoogle(Client, Secret);
        Assert.True(it.Google is { Address: "me@mail.example" } && it.GoogleState is GoogleState.Idle && it.HasMail && brain.Started == 2);
        Assert.Equal(it.Google, GoogleAccess.Of(safe.Read("google")));
        var (all, key) = (Proof.Bytes(world.Sealed)!, Proof.Bytes(world.Key)!);
        var open = new byte[all.Length - 28];
        using (var box = new AesGcm(key, 16)) box.Decrypt(all[..12], all[12..^16], all[^16..], open, "eevee google 1"u8);
        Assert.Equal("""{"client":"CLIENT","secret":"SECRET","refresh":"refresh"}""".Replace("CLIENT", Client).Replace("SECRET", Secret), System.Text.Encoding.UTF8.GetString(open));
        await it.DisconnectGoogle();
        Assert.True(it.Google is null && safe.Read("google") == "" && world.Asked.Any(a => a.How == "DELETE") && world.Asked[^1].Url.EndsWith("/revoke", StringComparison.Ordinal));
    }

    [Theory]
    [InlineData("?state=another&code=the-code", "didn’t belong")]
    [InlineData("?state=S&error=access_denied", "cancelled")]
    public async Task AStrangeAnswerSignsNobodyIn(string answer, string says)
    {
        var (it, _, safe, world, _) = await Ready(url => Part(url, "redirect_uri") + answer.Replace("state=S", "state=" + Part(url, "state")));
        await it.ConnectGoogle(Client, Secret);
        Assert.Contains(says, Assert.IsType<GoogleState.Failed>(it.GoogleState).Why);
        Assert.True(safe.Read("google") == "" && world.Asked.Count == 0);
    }

    [Fact]
    public async Task EveryBoxHasToBeTickedAndASignInCanBeStopped()
    {
        var (it, _, _, world, _) = await Ready(url => $"{Part(url, "redirect_uri")}?state={Part(url, "state")}&code=the-code");
        world.Scopes = GoogleAccess.Scopes[0];
        await it.ConnectGoogle(Client, Secret);
        Assert.Contains("tick every box", Assert.IsType<GoogleState.Failed>(it.GoogleState).Why);
        var (other, _, _, _, _) = await Ready();
        var waits = other.ConnectGoogle(Client, Secret);
        Assert.IsType<GoogleState.Busy>(other.GoogleState);
        other.StopSignIn();
        await waits.WaitAsync(TimeSpan.FromSeconds(5));
        Assert.IsType<GoogleState.Idle>(other.GoogleState);
    }

    [Fact]
    public async Task OpenRouterGivesItsKey()
    {
        var (it, _, _, world, _) = await Ready(url => Part(url, "callback_url") + "?code=abc");
        await it.SignInToOpenRouter();
        Assert.Contains(world.Asked, a => a.Said.Contains("\"code\":\"abc\""));
        Assert.NotNull(it.Ring.State(Service.OpenRouter));
    }

    [Fact]
    public void TheDoorTakesOnlyItsOwnPath()
    {
        Assert.Equal("a b", Door.Query("GET /google?code=a+b&code=c HTTP/1.1\r\n", "/google")!["code"]);
        foreach (var odd in new[] { "POST /google?code=a HTTP/1.1", "GET /other?code=a HTTP/1.1", "GET /google/../x HTTP/1.1", "GET", "" }) Assert.Null(Door.Query(odd, "/google"));
        Assert.Equal((Client, Secret), GoogleAccess.Codes($"Client ID {Client}\nClient secret {Secret}"));
        Assert.Equal(("c", "s"), GoogleAccess.Codes("""{"installed":{"client_id":"c","client_secret":"s"}}"""));
    }

    [Fact]
    public async Task TheCalendarIsReadChangedAndAddedTo()
    {
        var (it, brain, _, world, _) = await Ready(google: true);
        var seen = await Ask(brain, "calendar", ""","first_day":"2027-03-01","days":1""");
        var plans = seen.Objects("plans");
        Assert.True(plans.Count == 2 && plans[1].Text("id") == "google:1" && plans[0].Text("cannot_be_changed") == "true" && it.Cards["agenda"].Data.Objects("items").Count == 2);
        Assert.Contains("can’t change", (await Ask(brain, "change_event", ""","event":"google:2","fields":{"start":"2027-03-01"}""")).Text("error"));
        Assert.Contains("no event", (await Ask(brain, "find_event", ""","event":"google:9" """)).Text("error"));
        var fields = (await Ask(brain, "find_event", ""","event":"google:1" """)).Inside("fields")!;
        Assert.Equal("30", fields.Text("minutes"));
        Assert.True((await Ask(brain, "change_event", $$""","event":"google:1","fields":{"start":"{{fields.Text("start").Replace(' ', 'T')}}","title":"Stand-up"}""")).Yes("changed"));
        Assert.Equal("""{"do":"event_edit","id":"1","title":"Stand-up"}""", world.Last("event_edit").ToJsonString());
        Assert.Equal("google:3", (await Ask(brain, "add_event", ""","title":"Lunch","start":"2027-03-02T12:00","minutes":60""")).Inside("added")!.Text("id"));
        var card = it.Cards.Values.Single(c => c.Kind == "added");
        await it.UndoAdded(card.Id, card.Data.Text("undo"));
        Assert.True(world.Last("event_delete").Text("id") == "3" && !it.Cards.ContainsKey(card.Id));
        Assert.Equal(1, (await Ask(brain, "delete_events", ""","events":["google:1"]""")).Whole("deleted"));
    }

    [Fact]
    public void AnEventIsChangedByItsFields()
    {
        var day = new Plan("1", "Trip", Plan.Date("2027-03-01")!.Value, Plan.Date("2027-03-04"), true, "", [], true, false);
        Assert.Equal((Plan.Date("2027-03-10"), Plan.Date("2027-03-13"), true), (day.With(new() { ["start"] = "2027-03-10" }) is var d ? d.Start : null, d.End, d.AllDay));
        var hour = new Plan("1", "Call", Plan.Date("2027-03-01T10:00")!.Value, Plan.Date("2027-03-01T10:45"), false, "", ["a@b.c"], true, false).With(new() { ["start"] = "2027-03-01 15:00", ["guests"] = "" });
        Assert.True(hour.End == Plan.Date("2027-03-01T15:45") && hour.Guests.Count == 0);
        Assert.Throws<SignInProblem>(() => day.With(new() { ["start"] = "tomorrow" }));
    }

    [Fact]
    public async Task TimersAndRemindersRingAndAreKept()
    {
        var (it, brain, _, _, prefs) = await Ready();
        var (at, rang) = (DateTime.UtcNow, new List<(string, bool)>());
        it.Now = () => at;
        it.Rings += (r, late) => rang.Add((r.Title, late));
        Assert.Equal("No", (await Ask(brain, "calendar", ""","first_day":"2027-03-01" """)).Text("google_calendar")[..2]);
        Assert.Equal(300, (await Ask(brain, "timer", ""","action":"start","seconds":300,"label":"Pasta" """)).Inside("started")!.Whole("seconds_left"));
        Assert.Contains("one second", (await Ask(brain, "timer", ""","action":"start","seconds":0""")).Text("error"));
        Assert.Contains("needs a time", (await Ask(brain, "add_reminder", ""","title":"Water the plants" """)).Text("error"));
        Assert.Contains("passed", (await Ask(brain, "add_reminder", ""","title":"Water","due":"2020-01-01T10:00" """)).Text("error"));
        Assert.Equal("Water the plants", (await Ask(brain, "add_reminder", $$""","title":"Water the plants","due":"{{DateTime.Now.AddDays(2):yyyy-MM-ddTHH:mm}}" """)).Inside("added")!.Text("title"));
        it.Tick();
        Assert.Empty(rang);
        at = at.AddSeconds(301);
        it.Tick();
        Assert.Equal([("Pasta", false)], rang);
        Assert.True(it.Cards.Values.Single(c => c.Kind == "timer").Data.Yes("rang") && it.Ringers.Count == 1);
        var (again, _, _, _, _) = await Ready(prefs: prefs);
        Assert.Equal("Water the plants", Assert.Single(again.Ringers).Title);
        again.Now = () => at.AddDays(4);
        again.Rings += (r, late) => rang.Add((r.Title, late));
        again.Tick();
        Assert.True(rang[^1] == ("Water the plants", true) && !prefs.Has("reminders"));
        Assert.Contains("isn’t open", (await Ask(brain, "quit_app", ""","name":"Word" """)).Text("error"));
        Assert.Equal("Paint", (await Ask(brain, "quit_app", ""","name":"Paint" """)).Text("quit"));
    }
}
