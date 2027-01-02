using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace Eevee;

public class SignInProblem(string why) : Exception(why);

public sealed record Proof(string Secret, string State)
{
    public static string Web(byte[] bytes) => Convert.ToBase64String(bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_');
    public static string Random(int bytes) => Web(RandomNumberGenerator.GetBytes(bytes));
    public static Proof Fresh => new(Random(48), Random(24));
    public string Challenge => Web(SHA256.HashData(Encoding.ASCII.GetBytes(Secret)));

    public static byte[]? Bytes(string web)
    {
        try { return Convert.FromBase64String(web.Replace('-', '+').Replace('_', '/').PadRight((web.Length + 3) / 4 * 4, '=')); } catch (FormatException) { return null; }
    }

    public static string Asks(string at, params (string Name, string Value)[] all) => at + "?" + string.Join("&", all.Select(a => $"{Uri.EscapeDataString(a.Name)}={Uri.EscapeDataString(a.Value)}"));
}

public sealed class Door : IDisposable
{
    private readonly TcpListener listener = new(IPAddress.Loopback, 0) { ExclusiveAddressUse = true };
    private readonly TaskCompletionSource<IReadOnlyDictionary<string, string>> rung = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly CancellationTokenSource closed = new();
    private readonly string path, company;

    public int Port { get; }

    public Door(string path, string company)
    {
        (this.path, this.company) = (path, company);
        try { listener.Start(8); } catch (SocketException) { throw new SignInProblem("This PC didn’t let Eevee wait for the sign-in. Restart Eevee, then try again."); }
        Port = ((IPEndPoint)listener.LocalEndpoint).Port;
        _ = Listen();
    }

    public async Task<IReadOnlyDictionary<string, string>> Ring(CancellationToken until, double secs = 600)
    {
        try { return await rung.Task.WaitAsync(TimeSpan.FromSeconds(secs), until); } catch (TimeoutException) { throw new SignInProblem("The sign-in took too long. Try again."); }
    }

    private async Task Listen()
    {
        try { while (true) _ = Answer(await listener.AcceptTcpClientAsync(closed.Token)); } catch (Exception e) when (e is OperationCanceledException or SocketException or ObjectDisposedException) { }
    }

    private async Task Answer(TcpClient caller)
    {
        using var _ = caller;
        using var patience = CancellationTokenSource.CreateLinkedTokenSource(closed.Token);
        patience.CancelAfter(TimeSpan.FromSeconds(15));
        try
        {
            var stream = caller.GetStream();
            var (said, room) = (new StringBuilder(), new byte[4096]);
            while (said.Length < 16_384 && !said.ToString().Contains('\n'))
            {
                var got = await stream.ReadAsync(room, patience.Token);
                if (got == 0) break;
                said.Append(Encoding.UTF8.GetString(room, 0, got));
            }
            var found = Query(said.ToString(), path);
            var body = found is null ? "Not found" : Page(company, !found.ContainsKey("error") && found.ContainsKey("code"));
            var bytes = Encoding.UTF8.GetBytes(body);
            var head = $"HTTP/1.1 {(found is null ? "404 Not Found" : "200 OK")}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {bytes.Length}\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n";
            await stream.WriteAsync(Encoding.ASCII.GetBytes(head), patience.Token);
            await stream.WriteAsync(bytes, patience.Token);
            if (found is not null) rung.TrySetResult(found);
        }
        catch (Exception e) when (e is IOException or OperationCanceledException or SocketException or ObjectDisposedException) { }
    }

    public static IReadOnlyDictionary<string, string>? Query(string request, string path)
    {
        var first = request.Split('\n', 2)[0].TrimEnd('\r').Split(' ');
        if (first.Length != 3 || first[0] != "GET") return null;
        var parts = first[1].Split('?', 2);
        if (parts[0] != path) return null;
        var all = new Dictionary<string, string>();
        foreach (var one in (parts.Length > 1 ? parts[1] : "").Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            var pair = one.Split('=', 2);
            all.TryAdd(WebUtility.UrlDecode(pair[0]), pair.Length > 1 ? WebUtility.UrlDecode(pair[1]) : "");
        }
        return all;
    }

    private static string Page(string company, bool worked)
    {
        var (title, text) = worked ? ($"Signed in to {company}", "Eevee is finishing on your PC.<br>You can close this tab.") : ("You’re not signed in", $"{company} didn’t let Eevee in, so nothing changed.<br>Go back to Eevee to try again.");
        return $$$"""
            <!doctype html><html lang=en><meta charset=utf-8><meta name=viewport content="width=device-width"><meta name=color-scheme content="light dark"><title>{{{title}}}</title>
            <style>:root{--page:#fff;--ink:#211f26;--soft:#65636d}@media(prefers-color-scheme:dark){:root{--page:#121113;--ink:#eeeef0;--soft:#b5b2bc}}*{box-sizing:border-box;margin:0}body{min-height:100vh;display:grid;place-items:center;padding:48px 24px;background:var(--page);color:var(--ink);font:16px/1.55 "Segoe UI Variable","Segoe UI",system-ui,sans-serif;text-align:center}h1{font-size:28px;line-height:1.2;font-weight:600}p{margin-top:12px;color:var(--soft)}</style>
            <main><h1>{{{title}}}</h1><p>{{{text}}}</p></main></html>
            """;
    }

    public void Dispose() { closed.Cancel(); listener.Stop(); rung.TrySetCanceled(); }
}

public static class OpenRouterSignIn
{
    public static async Task<string> Run(HttpClient web, Action<string> open, CancellationToken until)
    {
        var proof = Proof.Fresh;
        var path = "/callback/" + proof.State;
        using var door = new Door(path, "OpenRouter");
        open(Proof.Asks("https://openrouter.ai/auth", ("callback_url", $"http://localhost:{door.Port}{path}"), ("code_challenge", proof.Challenge), ("code_challenge_method", "S256"), ("key_label", "Eevee")));
        if ((await door.Ring(until)).GetValueOrDefault("code") is not { Length: > 0 } code) throw new SignInProblem("The sign-in was cancelled.");
        try
        {
            using var said = await web.PostAsync("https://openrouter.ai/api/v1/auth/keys", new StringContent(new JsonObject { ["code"] = code, ["code_verifier"] = proof.Secret, ["code_challenge_method"] = "S256" }.ToJsonString(), Encoding.UTF8, "application/json"), until);
            var key = Json.Read(await said.Content.ReadAsStringAsync(until))?.Text("key") ?? "";
            return key.StartsWith("sk-or-", StringComparison.Ordinal) ? key : throw new SignInProblem("OpenRouter didn’t give a key. Try again.");
        }
        catch (HttpRequestException) { throw new SignInProblem("OpenRouter couldn’t be reached. Check your connection, then try again."); }
    }
}

public sealed partial record GoogleAccess(string Client, string Secret, string Refresh, string Lock, string Address)
{
    public const string Making = "https://console.cloud.google.com/auth/overview/personal";
    public const string TurningOn = "https://console.cloud.google.com/flows/enableapi?apiid=gmail.googleapis.com,calendar-json.googleapis.com";
    public static readonly string[] Scopes = ["https://www.googleapis.com/auth/gmail.readonly", "https://www.googleapis.com/auth/gmail.send", "https://www.googleapis.com/auth/calendar.events"];

    public static GoogleAccess? Of(string kept) => Json.Read(kept) is { } o && o.Text("refresh").Length > 0 && Proof.Bytes(o.Text("lock"))?.Length == 32 ? new(o.Text("client"), o.Text("secret"), o.Text("refresh"), o.Text("lock"), o.Text("address")) : null;
    public string Kept() => new JsonObject { ["client"] = Client, ["secret"] = Secret, ["refresh"] = Refresh, ["lock"] = Lock, ["address"] = Address }.ToJsonString();
    public override string ToString() => $"Google {Address}";

    [GeneratedRegex(@"\A[A-Za-z0-9._-]{1,200}\.apps\.googleusercontent\.com\z")] private static partial Regex Whole();
    [GeneratedRegex(@"[A-Za-z0-9_-]{1,200}\.apps\.googleusercontent\.com")] private static partial Regex Some();
    [GeneratedRegex(@"GOCSPX-[A-Za-z0-9_-]{1,100}")] private static partial Regex Hidden();

    public static string? Wrong(string client, string secret)
    {
        if (client.Length == 0 || secret.Length == 0) return "Both codes are needed.";
        if (client.StartsWith("GOCSPX-", StringComparison.Ordinal)) return "That’s the Client secret. It goes in the other box.";
        if (!Whole().IsMatch(client)) return "A Client ID ends in .apps.googleusercontent.com. Copy the whole of it.";
        if (secret.Contains(".apps.googleusercontent.com", StringComparison.Ordinal)) return "That’s the Client ID. It goes in the other box.";
        return secret.Length < 16 || secret.Any(char.IsWhiteSpace) ? "That’s too short for a Client secret. Copy the whole of it." : null;
    }

    public static (string? Client, string? Secret) Codes(string text)
    {
        if (Json.Read(text) is { } file) { var inside = file.Inside("installed") ?? file.Inside("web") ?? file; return (inside.Text("client_id") is { Length: > 0 } c ? c : null, inside.Text("client_secret") is { Length: > 0 } s ? s : null); }
        return (Some().Match(text) is { Success: true } a ? a.Value : null, Hidden().Match(text) is { Success: true } b ? b.Value : null);
    }

    public static async Task<GoogleAccess> SignIn(HttpClient web, string client, string secret, Action<string> open, CancellationToken until)
    {
        var proof = Proof.Fresh;
        var path = "/google/" + Proof.Random(18);
        using var door = new Door(path, "Google");
        var back = $"http://127.0.0.1:{door.Port}{path}";
        open(Proof.Asks("https://accounts.google.com/o/oauth2/v2/auth", ("client_id", client), ("redirect_uri", back), ("response_type", "code"), ("scope", string.Join(" ", Scopes)), ("access_type", "offline"), ("prompt", "consent"), ("state", proof.State), ("code_challenge", proof.Challenge), ("code_challenge_method", "S256")));
        var said = await door.Ring(until);
        if (said.GetValueOrDefault("state") != proof.State) throw new SignInProblem("The answer didn’t belong to this sign-in, so it wasn’t used. Try again.");
        if (said.ContainsKey("error") || said.GetValueOrDefault("code") is not { Length: > 0 } code) throw new SignInProblem("The sign-in was cancelled.");
        try
        {
            using var reply = await web.PostAsync("https://oauth2.googleapis.com/token", new FormUrlEncodedContent(new Dictionary<string, string> { ["grant_type"] = "authorization_code", ["client_id"] = client, ["client_secret"] = secret, ["code"] = code, ["code_verifier"] = proof.Secret, ["redirect_uri"] = back }), until);
            var given = Json.Read(await reply.Content.ReadAsStringAsync(until)) ?? [];
            if (!reply.IsSuccessStatusCode || given.Text("refresh_token") is not { Length: > 0 } refresh) throw new SignInProblem(given.Text("error") == "invalid_client" ? "Google doesn’t know that Client ID and secret. Copy both again." : "Google couldn’t finish the sign-in. Try again.");
            if (Scopes.Except(given.Text("scope").Split(' ')).Any()) throw new SignInProblem("Eevee wasn’t allowed to use everything it needs. Try again and tick every box.");
            return new(client, secret, refresh, Proof.Random(32), "");
        }
        catch (HttpRequestException) { throw new SignInProblem("Google couldn’t be reached. Check your connection, then try again."); }
    }

    public string Sealed()
    {
        var (nonce, open) = (RandomNumberGenerator.GetBytes(12), Encoding.UTF8.GetBytes(new JsonObject { ["client"] = Client, ["secret"] = Secret, ["refresh"] = Refresh }.ToJsonString()));
        var (shut, tag) = (new byte[open.Length], new byte[16]);
        using var box = new AesGcm(Proof.Bytes(Lock) ?? throw new SignInProblem("The lock is broken. Connect Google again."), 16);
        box.Encrypt(nonce, open, shut, tag, "eevee google 1"u8);
        return Proof.Web([.. nonce, .. shut, .. tag]);
    }
}

public sealed class Declined() : SignInProblem("It wasn’t allowed there, so nothing changed.");

public sealed record ChatGPTPlan(string Client, string Host, string Access, string Refresh, string Email, DateTimeOffset Until)
{
    public const string Issuer = "https://auth.openai.com", Needs = "chatgpt.tokens.use.direct", Resource = "https://api.openai.com/v1";
    private const string Tokens = "https://auth.openai.com/api/accounts/oauth/token", Nobody = "dynamic_agent_client";

    public override string ToString() => $"ChatGPT {Email}";
    public static ChatGPTPlan? Of(string kept) => Json.Read(kept) is { } o && o.Text("refresh").Length > 0 ? new(o.Text("client"), o.Text("host"), o.Text("access"), o.Text("refresh"), o.Text("email"), DateTimeOffset.FromUnixTimeSeconds((long)Math.Clamp(o.Number("until") ?? 0, 0, 1e11))) : null;
    public string Kept() => new JsonObject { ["client"] = Client, ["host"] = Host, ["access"] = Access, ["refresh"] = Refresh, ["email"] = Email, ["until"] = Until.ToUnixTimeSeconds() }.ToJsonString();

    public static string Asks(Proof proof, string nonce, string host, string back) => Proof.Asks(Issuer + "/api/accounts/authorize",
        ("client_id", Nobody), ("agent_name_hint", "Eevee"), ("ext_agent_host_id", host), ("response_type", "code"), ("redirect_uri", back), ("scope", $"openid profile email offline_access resource.invoke {Needs}"),
        ("resource", Resource), ("state", proof.State), ("nonce", nonce), ("code_challenge_method", "S256"), ("code_challenge", proof.Challenge));

    public static async Task<ChatGPTPlan> SignIn(HttpClient web, string host, Action<string> open, CancellationToken until)
    {
        var (proof, nonce) = (Proof.Fresh, Proof.Random(24));
        using var door = new Door("/auth/callback", "ChatGPT");
        var back = $"http://127.0.0.1:{door.Port}/auth/callback";
        open(Asks(proof, nonce, host, back));
        var said = await door.Ring(until);
        if (said.GetValueOrDefault("state") != proof.State) throw new SignInProblem("The answer didn’t belong to this sign-in, so it wasn’t used. Try again.");
        if (said.ContainsKey("error") || said.GetValueOrDefault("code") is not { Length: > 0 } code || said.GetValueOrDefault("client_id") is not { Length: > 0 } client || client == Nobody) throw new Declined();
        var given = await Trade(web, new() { ["grant_type"] = "authorization_code", ["client_id"] = client, ["code"] = code, ["code_verifier"] = proof.Secret, ["redirect_uri"] = back, ["resource"] = Resource }, until);
        if (!given.Text("scope").Split(' ').Contains(Needs)) throw new SignInProblem("You’re signed in, but Eevee may not use your plan. Try again and allow it.");
        var who = Claims(given.Text("id_token"), client, nonce, DateTimeOffset.UtcNow);
        return Made(given, client, host, who.Text("email")) ?? throw new SignInProblem("OpenAI’s answer was incomplete. Try again.");
    }

    public async Task<ChatGPTPlan> Renewed(HttpClient web) =>
        Made(Whole(await Trade(web, new() { ["grant_type"] = "refresh_token", ["client_id"] = Client, ["refresh_token"] = Refresh, ["resource"] = Resource }, default)), Client, Host, Email) ?? throw new SignInProblem("OpenAI’s answer was incomplete.");

    public static JsonObject Claims(string token, string client, string nonce, DateTimeOffset now)
    {
        var parts = token.Split('.');
        if (parts.Length == 3 && Proof.Bytes(parts[1]) is { } data && Json.Read(Encoding.UTF8.GetString(data)) is { } said && said.Text("iss") == Issuer && (said.Text("aud") == client || said.Texts("aud").Contains(client))
            && said.Text("nonce") == nonce && said.Number("exp") > now.ToUnixTimeSeconds()) return said;
        throw new SignInProblem("The sign-in couldn’t be checked, so it wasn’t used. Try again.");
    }

    private JsonObject Whole(JsonObject given) { if (given.Text("refresh_token").Length == 0) given["refresh_token"] = Refresh; return given; }

    private static ChatGPTPlan? Made(JsonObject given, string client, string host, string email) => given.Text("access_token") is { Length: > 0 } access && given.Text("refresh_token") is { Length: > 0 } refresh
        ? new(client, host, access, refresh, email, DateTimeOffset.UtcNow.AddSeconds(Math.Clamp(given.Number("expires_in") ?? 3600, 60, 1e7))) : null;

    private static async Task<JsonObject> Trade(HttpClient web, Dictionary<string, string> form, CancellationToken until)
    {
        try
        {
            using var reply = await web.PostAsync(Tokens, new FormUrlEncodedContent(form), until);
            var given = Json.Read(await reply.Content.ReadAsStringAsync(until)) ?? [];
            if (reply.IsSuccessStatusCode) return given;
            throw given.Text("error") == "invalid_grant" ? new Declined() : new SignInProblem("OpenAI couldn’t finish the sign-in. Try again.");
        }
        catch (HttpRequestException) { throw new SignInProblem("OpenAI couldn’t be reached. Check your connection, then try again."); }
    }
}
