using System.Net;
using System.Text;
using System.Text.Json.Nodes;
using Xunit;

namespace Eevee.Tests;

public class BrowsingTests
{
    private sealed class Base : IDisposable
    {
        private readonly HttpListener ear = new();
        public Uri At { get; }
        public List<(string Line, JsonObject Body, string? Key)> Asked { get; } = [];
        public string Socket { get; set; } = "";
        public TaskCompletionSource? Waits { get; set; }
        public int Status { get; set; } = 200;

        public Base()
        {
            var port = 20_000 + Random.Shared.Next(30_000);
            At = new Uri($"http://127.0.0.1:{port}/");
            ear.Prefixes.Add(At.AbsoluteUri);
            ear.Start();
            _ = Task.Run(async () =>
            {
                while (ear.IsListening)
                {
                    HttpListenerContext c;
                    try { c = await ear.GetContextAsync(); } catch (Exception) { return; }
                    var line = $"{c.Request.HttpMethod} {c.Request.Url!.AbsolutePath}";
                    using var reads = new StreamReader(c.Request.InputStream);
                    lock (Asked) Asked.Add((line, Json.Read(reads.ReadToEnd()) ?? [], c.Request.Headers["X-BB-API-Key"]));
                    var reply = Encoding.UTF8.GetBytes(line switch
                    {
                        "POST /v1/sessions" => $$"""{"id":"made-up-session","connectUrl":"{{Socket}}"}""",
                        "GET /v1/sessions/made-up-session/debug" => """{"debuggerFullscreenUrl":"https://evil.example/"}""",
                        "GET /v1/projects" => """[{"id":"p1"}]""",
                        "GET /v1/projects/p1/usage" => """{"browserMinutes":12}""",
                        "POST /v1/contexts" => """{"id":"6B1F0E8A-4C0D-4F62-9C39-EE0EE0EE0EE1"}""",
                        _ => "{}",
                    });
                    if (line == "POST /v1/sessions" && Waits is { } w) await w.Task;
                    c.Response.StatusCode = Status;
                    c.Response.OutputStream.Write(reply);
                    c.Response.Close();
                }
            });
        }

        public void Dispose() => ear.Close();
    }

    [Fact]
    public async Task StoppingWhileItOpensClosesTheBrowserThere()
    {
        using var there = new Base { Socket = "ws://127.0.0.1:9/", Waits = new(TaskCreationOptions.RunContinuationsAsynchronously) };
        using var it = new CloudBrowser("key", there.At);
        var begins = it.Begin("Find a lamp");
        for (var i = 0; i < 200; i++) { lock (there.Asked) if (there.Asked.Count > 0) break; await Task.Delay(10); }
        await it.End();
        there.Waits.SetResult();
        await Assert.ThrowsAsync<SignInProblem>(() => begins);
        Assert.False(it.Opened);
        lock (there.Asked) Assert.Equal("REQUEST_RELEASE", Assert.Single(there.Asked, a => a.Line == "POST /v1/sessions/made-up-session").Body.Text("status"));
    }

    [Fact]
    public void WhichAddressesMayOpen()
    {
        Assert.Equal(new Way.Go(), CloudBrowser.Decide("https://shop.example/a", "GET", true));
        Assert.Equal(new Way.Secure("https://shop.example/a?b=1"), CloudBrowser.Decide("http://shop.example/a?b=1", "GET", true));
        foreach (var bad in new[] { "http://169.254.169.254/latest/meta-data", "https://localhost/", "file:///etc/passwd", "javascript:alert(1)", "http://shop.example:8080/", "https://user:pw@shop.example/", "chrome://settings" }) Assert.IsType<Way.No>(CloudBrowser.Decide(bad, "GET", true));
        Assert.IsType<Way.No>(CloudBrowser.Decide("http://shop.example/", "POST", true));
        Assert.Equal((new Way.No(""), new Way.Go()), (CloudBrowser.Decide("http://10.0.0.1/", "GET", false), CloudBrowser.Decide("about:blank", "GET", false)));
        Assert.Equal(["ap-southeast-1", "eu-central-1", "us-east-1", "us-west-2"], new[] { 5.5, 1, -5, -8 }.Select(CloudBrowser.Region));
        var one = new CloudBrowser("k");
        Assert.Null(one.Trusts("wss://browserbase.com.evil.example/", "wss"));
        Assert.Null(one.Trusts("ws://connect.browserbase.com/", "wss"));
        Assert.NotNull(one.Trusts("wss://connect.browserbase.com/x", "wss"));
    }

    [Fact]
    public async Task TheKeyIsTriedKeptAndLentOnlyWhenAPhoneMayHaveIt()
    {
        using var there = new Base();
        var (safe, prefs) = (new Memory(), new Prefs());
        var place = new BrowsePlace(safe, prefs, there.At) { Cloud = true };
        Assert.Equal("cloud_without_key", place.Spot);
        await Assert.ThrowsAsync<SignInProblem>(place.Hire);
        there.Status = 401;
        await place.Take("wrong");
        Assert.True(place.State is PlaceState.Problem && safe.Read("browserbase").Length == 0);
        there.Status = 200;
        await place.Take("bb_right");
        Assert.Equal(("bb_right", new PlaceState.On(12), "cloud"), (safe.Read("browserbase"), place.State, place.Spot));
        Assert.False((await place.Lent(false)).Has("key"));
        await place.Stay(true);
        Assert.Equal("6B1F0E8A-4C0D-4F62-9C39-EE0EE0EE0EE1", (await place.Lent(true)).Text("context"));
        there.Status = 500;
        await place.Stay(false);
        Assert.True(place.Trouble is not null && prefs.Text("browseContext").Length > 0);
        there.Status = 200;
        await place.Remove();
        Assert.True(safe.Read("browserbase").Length == 0 && !place.Cloud && there.Asked.Exists(a => a.Line.StartsWith("DELETE /v1/contexts/")));
    }

    private sealed class Paper : IPage
    {
        public string Failed { get; set; } = "";
        public string Said { get; set; } = "";
        public bool Opened { get; set; } = true;
        public bool Loading => false;
        public string Live => "";
        public int Turns => 1;
        public JsonObject Thing { get; set; } = [];
        public List<string> Did { get; } = [];
        public Task Begin(string goal) => Task.CompletedTask;
        public Task End() => Task.CompletedTask;
        public Task Go(string url) { Did.Add(url); return Task.CompletedTask; }
        public Task Back() => Task.CompletedTask;
        public Task<string> Seen(int quality) => Task.FromResult("");
        public Task<bool> HandOver(string why) => Task.FromResult(false);
        public void Finish(int turn) { }
        public Task<JsonNode?> Js(string body, JsonObject? given = null)
        {
            if (body == Script.About) return Task.FromResult<JsonNode?>(Thing.DeepClone());
            if (body == Script.Click) Did.Add("clicked " + given!.Text("raw"));
            return Task.FromResult<JsonNode?>(body == Script.Read ? new JsonObject { ["title"] = "ok" } : body == Script.Click ? "ok" : (JsonNode)5);
        }
    }

    [Fact]
    public async Task AButtonThatChangedAfterTheYesIsAskedAboutAgain()
    {
        var paper = new Paper { Thing = new JsonObject { ["kind"] = "button", ["label"] = "Buy now", ["words"] = "Buy now", ["raw"] = "a" } };
        var acts = new Browsing(paper);
        JsonObject Click(string? was) { var c = new JsonObject { ["do"] = "click", ["n"] = 0 }; if (was is not null) c["was"] = was; return c; }
        var ask = (await acts.Act(Click(null), true)).Text("confirm");
        Assert.NotEqual("", ask);
        paper.Thing["raw"] = "b";
        Assert.True((await acts.Act(Click(ask), true)).Has("confirm") && paper.Did.Count == 0);
        Assert.True((await acts.Act(Click(ask), true)).Yes("ok") && paper.Did.SequenceEqual(["clicked b"]));
        Assert.True((await acts.Act(new JsonObject { ["do"] = "go", ["url"] = "http://localhost/" }, true)).Has("problem") && paper.Did.Count == 1);
        Assert.True((await acts.Act(new JsonObject { ["do"] = "hand_over" }, true)).Yes("stopped"));
    }

    [Fact]
    public async Task ItWorksInARealChrome()
    {
        if (Environment.GetEnvironmentVariable("EEVEE_CHROMIUM") is not { Length: > 0 } socket) return;
        using var there = new Base { Socket = socket };
        var page = new CloudBrowser("bb_key", there.At);
        var acts = new Browsing(page);
        Assert.True((await acts.Act(new JsonObject { ["do"] = "begin", ["goal"] = "Reading" })).Yes("ok"));
        Assert.Equal("", page.Live);
        var settings = there.Asked.First(a => a.Line == "POST /v1/sessions").Body.Inside("browserSettings")!;
        Assert.True(settings["solveCaptchas"]!.ToString() == "false" && settings["recordSession"]!.ToString() == "false");
        var seen = await acts.Act(new JsonObject { ["do"] = "go", ["url"] = "http://example.com/" });
        Assert.Contains("Example Domain", seen.ToJsonString());
        Assert.StartsWith("https://", page.Address);
        Assert.True((await acts.Act(new JsonObject { ["do"] = "look" })).Text("image").Length > 1000);
        Assert.True((await acts.Act(new JsonObject { ["do"] = "click", ["n"] = 0 })).ToJsonString() is var clicked && clicked.Contains("ok"), clicked);
        Assert.True((await acts.Act(new JsonObject { ["do"] = "go", ["url"] = "https://127.0.0.1.nip.io/" })).Has("problem"));
        await page.End();
        Assert.Contains(there.Asked, a => a.Line == "POST /v1/sessions/made-up-session" && a.Body.Text("status") == "REQUEST_RELEASE");
    }
}
