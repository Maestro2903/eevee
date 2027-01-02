using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;

namespace Eevee;

public sealed record Relay(string Url, string Key, string Mac, bool Agents, string? Mind)
{
    public override string ToString() => $"Relay {Url} {Agents} {Mind}";

    public static Relay? Read(string file)
    {
        try { return Json.Read(File.ReadAllText(file)) is { } o && o.Text("url").Length > 0 ? new(o.Text("url"), o.Text("key"), o.Text("mac"), o.Yes("agents"), o.Text("mind") is { Length: > 0 } m ? m : null) : null; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
    }

    public void Write(string file)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(file)!);
        var all = new JsonObject { ["url"] = Url, ["key"] = Key, ["mac"] = Mac, ["agents"] = Agents };
        if (Mind is not null) all["mind"] = Mind;
        var part = $"{file}.{Guid.NewGuid():N}";
        File.WriteAllText(part, all.ToJsonString());
        File.Move(part, file, true);
    }
}

public enum RelayStep { Account, Upload, Start }
public sealed record CloudAccount(string Id, string Name);

public sealed class RelayFailure(string why, IReadOnlyList<CloudAccount>? several = null, bool refused = false, bool lacks = false, bool taken = false) : Exception(why)
{
    public bool Lacks { get; } = lacks;
    public bool Taken { get; } = taken;
    public IReadOnlyList<CloudAccount> Several { get; } = several ?? [];
    public bool Refused { get; } = refused;
    public static RelayFailure No => new("Cloudflare doesn’t know this token. Copy the whole of it, or make a new one.", refused: true);
    public static RelayFailure CantSee => new("This token can’t see an account. Make it with the button, which fills in what’s needed.", lacks: true);
    public static RelayFailure CantChange => new("This token isn’t allowed to put anything on your account. Make it with the button, which fills in what’s needed.", lacks: true);
    public static RelayFailure Silent => new("The relay is there, but doesn’t answer yet. A new address can take a few minutes. Try again soon.");
    public static RelayFailure Incomplete => new("This copy of Eevee came without the relay. Download it again.");
    public static RelayFailure Left => new("It’s switched, but your Claude key may still be on Cloudflare. Turn cloud agents off and on again to take it away.");
    public static RelayFailure Said(string text) => new("Cloudflare said: " + text);
}

public sealed class RelaySetup(string token, string kept, Func<byte[]?> code, HttpMessageHandler? through = null, TimeSpan? pause = null)
{
    public const int Version = 10, AnyMind = 9;
    public const string Script = "eevee-pc";
    private static readonly (string Tag, string Class)[] Tags = [("v1", "Link"), ("v2", "Jobs"), ("v3", "Google"), ("v4", "Keys"), ("v5", "Chats")];
    private readonly HttpClient http = new(through ?? new SocketsHttpHandler { AllowAutoRedirect = false }, through is null) { Timeout = TimeSpan.FromSeconds(60) };

    private static string Fresh() => Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(32));
    public Relay? Kept => Relay.Read(kept);

    public async Task Run(CloudAccount? chosen, Action<RelayStep> progress, bool take = false, CancellationToken until = default)
    {
        var relayCode = code() ?? throw RelayFailure.Incomplete;
        progress(RelayStep.Account);
        var place = await Account(chosen, until);
        var name = await Address(place, until);
        progress(RelayStep.Upload);
        var relay = Kept ?? new Relay("", "", "", false, null);
        if (relay.Key.Length < 32) relay = relay with { Key = Fresh() };
        if (relay.Mac.Length < 32 || relay.Mac == relay.Key) relay = relay with { Mac = Fresh() };
        var there = await Scripts(place, until);
        var url = $"https://{Script}.{name}.workers.dev";
        if (!take && there.ContainsKey(Script) && (await IsMine(url) is var ours && Kept?.Url == url ? ours == false : ours != true)) throw new RelayFailure("Another PC already uses Eevee on this Cloudflare account.", taken: true);
        await Upload(relayCode, place, there.GetValueOrDefault(Script), relay, until);
        await Call("POST", $"accounts/{place}/workers/scripts/{Script}/subdomain", new JsonObject { ["enabled"] = true, ["previews_enabled"] = false }, until);
        relay = relay with { Url = url };
        if (!there.ContainsKey(Script)) relay = relay with { Agents = false, Mind = null };
        relay.Write(kept);
        progress(RelayStep.Start);
        for (var i = 0; i < 60; i++)
        {
            if (await Status(relay, until) == 426) return;
            await Task.Delay(pause ?? TimeSpan.FromSeconds(2), until);
        }
        throw RelayFailure.Silent;
    }

    private async Task<int> Status(Relay relay, CancellationToken until)
    {
        try
        {
            using var ask = new HttpRequestMessage(HttpMethod.Get, relay.Url + "/link?role=mac") { Headers = { Authorization = new AuthenticationHeaderValue("Bearer", relay.Mac) } };
            using var late = CancellationTokenSource.CreateLinkedTokenSource(until);
            late.CancelAfter(TimeSpan.FromSeconds(10));
            using var reply = await http.SendAsync(ask, late.Token);
            return (int)reply.StatusCode;
        }
        catch (Exception e) when (e is HttpRequestException || e is OperationCanceledException && !until.IsCancellationRequested) { return 0; }
    }

    public async Task<bool?> IsMine(string? at = null) => Kept is not { } relay ? null : await Status(at is null ? relay : relay with { Url = at }, default) switch { 426 => true, 401 => false, _ => null };

    public async Task<int?> Asked()
    {
        if (Kept is not { } relay) return null;
        try
        {
            using var late = new CancellationTokenSource(TimeSpan.FromSeconds(10));
            return Json.Read(await http.GetStringAsync(relay.Url + "/health", late.Token)) is { } o && o.Text("service") == "eevee-link" ? o.Whole("version") ?? 1 : null;
        }
        catch (Exception e) when (e is HttpRequestException or OperationCanceledException) { return null; }
    }

    public async Task<bool> IsDead()
    {
        try
        {
            using var ask = new HttpRequestMessage(HttpMethod.Get, "https://api.cloudflare.com/client/v4/" + (token.StartsWith("cfat_", StringComparison.Ordinal) ? "accounts" : "user/tokens/verify")) { Headers = { Authorization = new AuthenticationHeaderValue("Bearer", token) } };
            using var reply = await http.SendAsync(ask);
            if (Json.Read(await reply.Content.ReadAsStringAsync()) is not { } made || !made.Has("success")) return false;
            if (made.Yes("success")) return made.Inside("result")?.Text("status") is "disabled" or "expired";
            return made.Objects("errors").Any(e => e.Whole("code") is 1000 or 6003 or 6111 or 9109);
        }
        catch (Exception e) when (e is HttpRequestException or OperationCanceledException) { return false; }
    }

    public async Task Agents(string? mind, string key, string lead, CloudAccount? chosen = null, CancellationToken until = default)
    {
        if (Kept is null) throw RelayFailure.Silent;
        if (mind is not null and not "claude" && (await Asked() ?? throw RelayFailure.Silent) < AnyMind) await Run(chosen, _ => { }, until: until);
        var relay = Kept ?? throw RelayFailure.Silent;
        var path = $"accounts/{await Account(chosen, until)}/workers/scripts/{Script}/secrets";
        Task Put(string name, string text) => Call("PUT", path, new JsonObject { ["name"] = name, ["text"] = text, ["type"] = "secret_text" }, until);
        async Task Drop(string name) { try { await Call("DELETE", path + "/" + name, null, until); } catch (RelayFailure e) when (e.Message.Contains("10056", StringComparison.Ordinal)) { } }
        if (mind is null)
        {
            await Drop("ANTHROPIC_API_KEY");
            await Drop("AGENT");
            (relay with { Agents = false, Mind = null }).Write(kept);
            return;
        }
        var now = relay with { Agents = true, Mind = mind };
        if (mind == "claude")
        {
            await Put("ANTHROPIC_API_KEY", key);
            if (!relay.Agents || relay.Mind is null) now.Write(kept);
            await Drop("AGENT");
            now.Write(kept);
            return;
        }
        await Put("AGENT", new JsonObject { ["key"] = key, ["lead"] = lead, ["mind"] = mind }.ToJsonString());
        now.Write(kept);
        try { await Drop("ANTHROPIC_API_KEY"); } catch (RelayFailure) { throw RelayFailure.Left; }
    }

    private async Task<string> Account(CloudAccount? chosen, CancellationToken until)
    {
        var all = (await Call("GET", "accounts?per_page=50", null, until) as JsonArray ?? []).OfType<JsonObject>().Where(a => a.Text("id").Length > 0).Select(a => new CloudAccount(a.Text("id"), a.Text("name") is { Length: > 0 } n ? n : a.Text("id"))).ToList();
        if (chosen is not null) return all.Any(a => a.Id == chosen.Id) ? chosen.Id : throw RelayFailure.CantSee;
        if (all.Count == 0) throw RelayFailure.CantSee;
        if (all.Count == 1) return all[0].Id;
        var with = new List<CloudAccount>();
        foreach (var one in all) try { if ((await Scripts(one.Id, until)).ContainsKey(Script)) with.Add(one); } catch (RelayFailure) { }
        const string Which = "This token can see more than one account. Choose where the relay goes.";
        if (with.Count > 1 && Kept is { Url.Length: > 0 } relay)
        {
            foreach (var one in with) try { if (relay.Url == $"https://{Script}.{await Address(one.Id, until)}.workers.dev") return one.Id; } catch (RelayFailure) { }
            throw new RelayFailure(Which, with);
        }
        return with.Count > 0 ? with[0].Id : throw new RelayFailure(Which, all);
    }

    private async Task<Dictionary<string, string>> Scripts(string account, CancellationToken until) =>
        (await Call("GET", $"accounts/{account}/workers/scripts", null, until) as JsonArray ?? []).OfType<JsonObject>().Where(s => s.Text("id").Length > 0).GroupBy(s => s.Text("id")).ToDictionary(g => g.Key, g => g.First().Text("migration_tag"));

    private async Task<string> Address(string account, CancellationToken until)
    {
        var path = $"accounts/{account}/workers/subdomain";
        try { if ((await Call("GET", path, null, until) as JsonObject)?.Text("subdomain") is { Length: > 0 } name) return name; } catch (RelayFailure e) when (e.Message.Contains("10007", StringComparison.Ordinal)) { }
        return (await Call("PUT", path, new JsonObject { ["subdomain"] = "eevee-" + Fresh()[..10] }, until) as JsonObject)?.Text("subdomain") is { Length: > 0 } made ? made : throw RelayFailure.Said("no address for Workers. Open Workers in your Cloudflare dashboard once, then try again.");
    }

    public static JsonObject Metadata(string? tag, Relay relay)
    {
        var bindings = new JsonArray([.. Tags.Select(t => (JsonNode)new JsonObject { ["type"] = "durable_object_namespace", ["name"] = t.Class.ToUpperInvariant(), ["class_name"] = t.Class }),
            new JsonObject { ["type"] = "secret_text", ["name"] = "LINK_KEY", ["text"] = relay.Key }, new JsonObject { ["type"] = "secret_text", ["name"] = "MAC_KEY", ["text"] = relay.Mac }]);
        var all = new JsonObject { ["main_module"] = "index.js", ["compatibility_date"] = "2026-12-01", ["observability"] = new JsonObject { ["enabled"] = false }, ["bindings"] = bindings, ["keep_bindings"] = new JsonArray("secret_text") };
        var done = Array.FindIndex(Tags, t => t.Tag == tag) + 1;
        if (done == Tags.Length) return all;
        var steps = new JsonObject { ["new_tag"] = Tags[^1].Tag, ["steps"] = new JsonArray([.. Tags[done..].Select(t => (JsonNode)new JsonObject { ["new_sqlite_classes"] = new JsonArray(t.Class) })]) };
        if (done > 0) steps["old_tag"] = tag;
        all["migrations"] = steps;
        return all;
    }

    private async Task Upload(byte[] relayCode, string account, string? tag, Relay relay, CancellationToken until)
    {
        var form = new MultipartFormDataContent("eevee-" + Guid.NewGuid());
        form.Add(new StringContent(Metadata(tag, relay).ToJsonString(), Encoding.UTF8, "application/json"), "\"metadata\"");
        form.Add(new ByteArrayContent(relayCode) { Headers = { ContentType = new MediaTypeHeaderValue("application/javascript+module") } }, "\"index.js\"", "\"index.js\"");
        await Send("PUT", $"accounts/{account}/workers/scripts/{Script}", form, until);
    }

    private Task<JsonNode?> Call(string method, string path, JsonObject? body, CancellationToken until) => Send(method, path, body is null ? null : new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json"), until);

    private async Task<JsonNode?> Send(string method, string path, HttpContent? body, CancellationToken until)
    {
        int status;
        JsonObject? made;
        try
        {
            using var ask = new HttpRequestMessage(new HttpMethod(method), "https://api.cloudflare.com/client/v4/" + path) { Content = body, Headers = { Authorization = new AuthenticationHeaderValue("Bearer", token) } };
            using var reply = await http.SendAsync(ask, until);
            (status, made) = ((int)reply.StatusCode, Json.Read(await reply.Content.ReadAsStringAsync(until)));
        }
        catch (Exception e) when (e is HttpRequestException || e is OperationCanceledException && !until.IsCancellationRequested) { throw RelayFailure.Said("nothing. Check your connection, then try again."); }
        if (made?.Yes("success") == true) return made["result"];
        if (made?.Has("success") != true) throw RelayFailure.Said($"error {status}. Try again in a moment.");
        var errors = made.Objects("errors").Select(e => (Code: e.Whole("code") ?? 0, Text: e.Text("message"))).ToList();
        if (status == 401 || errors.Any(e => e.Code is 6003 or 6111 or 9109 or 1000 or 1001)) throw RelayFailure.No;
        if (status == 403 || errors.Any(e => e.Code == 10000)) throw RelayFailure.CantChange;
        throw RelayFailure.Said(errors.Count > 0 ? $"{errors[0].Text} ({errors[0].Code})" : $"error {status}");
    }
}
