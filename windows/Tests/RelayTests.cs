using System.Net;
using System.Text.Json.Nodes;
using Xunit;

namespace Eevee.Tests;

public class RelayTests
{
    private sealed class Cloudflare : HttpMessageHandler
    {
        public Dictionary<string, string> Accounts { get; set; } = new() { ["a1"] = "Personal" };
        public string? Subdomain { get; set; } = "made-up";
        public Dictionary<string, string> Scripts { get; } = [];
        public HashSet<string> Secrets { get; } = [];
        public string Token { get; } = "cfut_" + new string('x', 40);
        public bool MayWrite { get; set; } = true;
        public int Waits { get; set; } = 2;
        public List<(string Method, string Path, string Auth, string Body)> Asked { get; } = [];

        public string? Owner { get; set; }
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage r, CancellationToken until)
        {
            var body = r.Content is null ? "" : await r.Content.ReadAsStringAsync(until);
            var (path, auth) = (r.RequestUri!.Host + r.RequestUri.AbsolutePath, r.Headers.Authorization?.ToString() ?? "");
            Asked.Add((r.Method.Method, path, auth, body));
            var (status, said) = Reply(r.Method.Method, path, auth, body);
            return new HttpResponseMessage((HttpStatusCode)status) { Content = new StringContent(said.ToJsonString()) };
        }

        private (int, JsonObject) Reply(string method, string whole, string auth, string body)
        {
            (int, JsonObject) Ok(JsonNode result) => (200, new JsonObject { ["success"] = true, ["errors"] = new JsonArray(), ["result"] = result });
            (int, JsonObject) No(int status, int code, string text) => (status, new JsonObject { ["success"] = false, ["errors"] = new JsonArray(new JsonObject { ["code"] = code, ["message"] = text }) });
            if (whole.EndsWith("workers.dev/health", StringComparison.Ordinal)) return (200, new JsonObject { ["service"] = "eevee-link", ["version"] = 8 });
            if (whole.EndsWith("workers.dev/link", StringComparison.Ordinal) && Owner is { } owner && auth != "Bearer " + owner) return (401, []);
            if (whole.EndsWith("workers.dev/link", StringComparison.Ordinal)) return (--Waits < 0 ? 426 : 404, []);
            if (auth != "Bearer " + Token) return No(400, 6003, "Invalid request headers");
            var path = whole.Replace("api.cloudflare.com/client/v4/", "");
            if (path == "accounts") return Ok(new JsonArray([.. Accounts.Select(a => (JsonNode)new JsonObject { ["id"] = a.Key, ["name"] = a.Value })]));
            if (path == "user/tokens/verify") return Ok(new JsonObject { ["status"] = "active" });
            if (!MayWrite) return No(403, 10000, "Authentication error");
            if (path.EndsWith("/workers/scripts", StringComparison.Ordinal)) return Ok(path.Contains("a1") ? new JsonArray([.. Scripts.Select(s => (JsonNode)new JsonObject { ["id"] = s.Key, ["migration_tag"] = s.Value })]) : new JsonArray());
            if (path.EndsWith("/workers/subdomain", StringComparison.Ordinal))
            {
                if (method == "PUT") Subdomain = Json.Read(body)!.Text("subdomain");
                return Subdomain is null ? No(404, 10007, "You do not have a workers.dev subdomain") : Ok(new JsonObject { ["subdomain"] = Subdomain });
            }
            if (path.EndsWith("/eevee-pc/subdomain", StringComparison.Ordinal)) return Ok(new JsonObject { ["enabled"] = true });
            if (path.EndsWith("/secrets", StringComparison.Ordinal)) { Secrets.Add(Json.Read(body)!.Text("name")); return Ok(new JsonObject()); }
            if (path.Contains("/secrets/")) return Secrets.Remove(path.Split('/')[^1]) ? Ok(new JsonObject()) : No(404, 10056, "Secret not found");
            if (!path.EndsWith("/scripts/eevee-pc", StringComparison.Ordinal)) return No(404, 7003, "No route");
            var steps = Meta(body).Inside("migrations");
            if (steps is not null && steps.Text("old_tag") != Scripts.GetValueOrDefault("eevee-pc", "")) return No(412, 10079, "Migration tag precondition failed");
            if (steps is null && Scripts.GetValueOrDefault("eevee-pc") != "v5") return No(400, 10061, "Cannot create binding for class 'Link'");
            if (steps is not null) Scripts["eevee-pc"] = steps.Text("new_tag");
            return Ok(new JsonObject());
        }

        public static JsonObject Meta(string body) => Json.Read(body[body.IndexOf('{')..body.IndexOf("\r\n--", body.IndexOf('{'), StringComparison.Ordinal)])!;
    }

    private static (RelaySetup Setup, string File) Set(Cloudflare there, string? token = null, string? file = null)
    {
        file ??= Path.Combine(Directory.CreateTempSubdirectory("eevee").FullName, "data", "cloud.json");
        return (new RelaySetup(token ?? there.Token, file, () => "export default {}"u8.ToArray(), there, TimeSpan.FromMilliseconds(5)), file);
    }

    [Fact]
    public async Task ANewAccountGetsTheRelay()
    {
        var there = new Cloudflare { Subdomain = null };
        var (setup, file) = Set(there);
        var steps = new List<RelayStep>();
        await setup.Run(null, steps.Add);
        Assert.Equal([RelayStep.Account, RelayStep.Upload, RelayStep.Start], steps);
        var relay = Relay.Read(file)!;
        Assert.True(relay.Url == $"https://eevee-pc.{there.Subdomain}.workers.dev" && there.Subdomain!.StartsWith("eevee-"));
        Assert.True(relay.Key.Length == 64 && relay.Mac.Length == 64 && relay.Key != relay.Mac && !relay.Agents);
        var sent = there.Asked.First(a => a.Method == "PUT" && a.Path.EndsWith("/eevee-pc")).Body;
        var secrets = Cloudflare.Meta(sent).Objects("bindings").Where(b => b.Text("type") == "secret_text").ToDictionary(b => b.Text("name"), b => b.Text("text"));
        Assert.Equal(new() { ["LINK_KEY"] = relay.Key, ["MAC_KEY"] = relay.Mac }, secrets);
        Assert.Contains("name=\"index.js\"; filename=\"index.js\"", sent);
        Assert.Contains("\r\n\r\nexport default {}\r\n", sent);
        Assert.Equal("Bearer " + relay.Mac, there.Asked[^1].Auth);
        Assert.All(there.Asked.Where(a => a.Auth.Contains("cfut_")), a => Assert.StartsWith("api.cloudflare.com/", a.Path));
        Assert.DoesNotContain("cfut_", await File.ReadAllTextAsync(file));
    }

    [Fact]
    public async Task AnUpdateKeepsPhonesPaired()
    {
        var there = new Cloudflare();
        var (first, file) = Set(there);
        await first.Run(null, _ => { });
        var before = Relay.Read(file);
        there.Asked.Clear();
        await Set(there, file: file).Setup.Run(null, _ => { });
        Assert.Equal(before, Relay.Read(file));
        Assert.Null(Cloudflare.Meta(there.Asked.First(a => a.Method == "PUT").Body).Inside("migrations"));
        there.Scripts["eevee-pc"] = "v1";
        there.Asked.Clear();
        await Set(there, file: file).Setup.Run(null, _ => { });
        var steps = Cloudflare.Meta(there.Asked.First(a => a.Method == "PUT").Body).Inside("migrations")!;
        Assert.Equal("""{"new_tag":"v5","steps":[{"new_sqlite_classes":["Jobs"]},{"new_sqlite_classes":["Google"]},{"new_sqlite_classes":["Keys"]},{"new_sqlite_classes":["Chats"]}],"old_tag":"v1"}""", steps.ToJsonString());
    }

    [Fact]
    public async Task ItSaysWhatIsWrongWithAToken()
    {
        var there = new Cloudflare();
        Assert.True((await Assert.ThrowsAsync<RelayFailure>(() => Set(there, "cfut_wrong").Setup.Run(null, _ => { }))).Refused);
        Assert.True(await Set(there, "cfut_wrong").Setup.IsDead() && !await Set(there).Setup.IsDead());
        there.MayWrite = false;
        Assert.Contains("isn’t allowed", (await Assert.ThrowsAsync<RelayFailure>(() => Set(there).Setup.Run(null, _ => { }))).Message);
        there.Accounts = [];
        Assert.Contains("can’t see", (await Assert.ThrowsAsync<RelayFailure>(() => Set(there).Setup.Run(null, _ => { }))).Message);
        Assert.Equal(RelayFailure.Incomplete.Message, (await Assert.ThrowsAsync<RelayFailure>(() => new RelaySetup(there.Token, "x", () => null, there).Run(null, _ => { }))).Message);
    }

    [Fact]
    public async Task ItAsksWhichAccountOnlyWhenItCannotTell()
    {
        var there = new Cloudflare { Accounts = new() { ["a1"] = "Personal", ["a2"] = "The studio" } };
        Assert.Equal(2, (await Assert.ThrowsAsync<RelayFailure>(() => Set(there).Setup.Run(null, _ => { }))).Several.Count);
        Assert.DoesNotContain(there.Asked, a => a.Method == "PUT");
        await Set(there).Setup.Run(new CloudAccount("a1", ""), _ => { });
        there.Asked.Clear();
        Assert.True((await Assert.ThrowsAsync<RelayFailure>(() => Set(there).Setup.Run(null, _ => { }))).Taken);
        Assert.DoesNotContain(there.Asked, a => a.Method == "PUT");
        await Set(there).Setup.Run(null, _ => { }, true);
        Assert.Contains("/a1/", there.Asked.First(a => a.Method == "PUT").Path);
        var file = Path.Combine(Directory.CreateTempSubdirectory("eevee").FullName, "cloud.json");
        new Relay("https://eevee-pc.my-old-account.workers.dev", new string('k', 64), new string('m', 64), false, null).Write(file);
        there.Owner = "another PC’s key";
        there.Asked.Clear();
        Assert.True((await Assert.ThrowsAsync<RelayFailure>(() => Set(there, file: file).Setup.Run(new CloudAccount("a1", ""), _ => { }))).Taken, "a relay on another account doesn’t make this one ours");
        Assert.DoesNotContain(there.Asked, a => a.Method == "PUT");
    }

    [Fact]
    public async Task CloudAgentsGoOnAndOff()
    {
        var there = new Cloudflare();
        var (setup, file) = Set(there);
        await setup.Run(null, _ => { });
        await setup.Agents("claude", "sk-ant-made-up", "");
        Assert.True(there.Secrets.SetEquals(["ANTHROPIC_API_KEY"]) && Relay.Read(file) is { Agents: true, Mind: "claude" });
        there.Asked.Clear();
        await setup.Agents("gemini", "made-up", "gemini-4-neon");
        Assert.True(there.Secrets.SetEquals(["AGENT"]) && Relay.Read(file)!.Mind == "gemini" && there.Asked.Any(a => a.Path.EndsWith("/scripts/eevee-pc") && a.Method == "PUT"));
        Assert.Equal("""{"key":"made-up","lead":"gemini-4-neon","mind":"gemini"}""", Json.Read(there.Asked.First(a => a.Path.EndsWith("/secrets")).Body)!.Text("text"));
        await setup.Agents(null, "", "");
        await setup.Agents(null, "", "");
        Assert.True(there.Secrets.Count == 0 && Relay.Read(file) is { Agents: false, Mind: null });
    }

    [Fact]
    public void TheRelaysVersionIsTheOneThatShips()
    {
        var at = AppContext.BaseDirectory;
        while (at is not null && !File.Exists(Path.Combine(at, "cloud", "src", "index.ts"))) at = Path.GetDirectoryName(at);
        Assert.NotNull(at);
        Assert.Contains($"version: {RelaySetup.Version}", File.ReadAllText(Path.Combine(at, "cloud", "src", "index.ts")));
    }
}
