using System.Net.Http.Headers;
using System.Text;
using System.Text.Json.Nodes;

namespace Eevee;

public enum Checked { Works, Refused, NoCredit, NotAllowed, Unreachable }

public sealed class KeyCheck(HttpMessageHandler? through = null)
{
    private const string UsualVoice = "EXAVITQu4vr4xnSDxMaL";
    private readonly HttpClient http = new(through ?? new SocketsHttpHandler { AllowAutoRedirect = false }) { Timeout = TimeSpan.FromSeconds(20) };

    public async Task<Checked> Check(Service service, string key)
    {
        if (service == Service.Cloudflare || service == Service.Own) return Checked.Works;
        var hi = new JsonArray(new JsonObject { ["role"] = "user", ["content"] = "Hi" });
        var (url, body) = service.Id switch
        {
            "claude" => ("https://api.anthropic.com/v1/messages", new JsonObject { ["model"] = service.Usual, ["max_tokens"] = 1, ["thinking"] = new JsonObject { ["type"] = "disabled" }, ["messages"] = hi }),
            "deepgram" => ("https://api.deepgram.com/v1/speak?model=aura-2-thalia-en&encoding=linear16&sample_rate=8000", new JsonObject { ["text"] = "Hi" }),
            "elevenlabs" => ($"https://api.elevenlabs.io/v1/text-to-speech/{UsualVoice}?output_format=pcm_16000", new JsonObject { ["text"] = "Hi", ["model_id"] = "eleven_flash_v2_5" }),
            "openai" => (service.Address + "/responses", new JsonObject { ["model"] = service.Usual, ["input"] = "Hi", ["max_output_tokens"] = 16, ["store"] = false }),
            _ => (service.Address + "/chat/completions", new JsonObject { ["model"] = service.Usual, ["max_tokens"] = 16, ["messages"] = hi }),
        };
        using var ask = new HttpRequestMessage(HttpMethod.Post, url) { Content = new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json") };
        Sign(ask, service, key);
        try
        {
            using var reply = await http.SendAsync(ask);
            var said = await reply.Content.ReadAsByteArrayAsync();
            return Meaning((int)reply.StatusCode, Encoding.UTF8.GetString(said, 0, Math.Min(said.Length, 2000)));
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or IOException) { return Checked.Unreachable; }
    }

    public static void Sign(HttpRequestMessage ask, Service service, string key)
    {
        switch (service.Id)
        {
            case "claude": ask.Headers.Add("x-api-key", key); ask.Headers.Add("anthropic-version", "2023-06-01"); break;
            case "deepgram": ask.Headers.Authorization = new AuthenticationHeaderValue("Token", key); break;
            case "elevenlabs": ask.Headers.Add("xi-api-key", key); break;
            default: if (key.Length > 0) ask.Headers.Authorization = new AuthenticationHeaderValue("Bearer", key); break;
        }
    }

    public static Checked Meaning(int code, string body)
    {
        var said = body.ToLowerInvariant();
        bool Has(string what) => said.Contains(what, StringComparison.Ordinal);
        if (code is >= 200 and < 300) return Checked.Works;
        if (code == 402 || Has("insufficient_quota") || Has("quota_exceeded") || Has("insufficient credits")) return Checked.NoCredit;
        if (code == 429) return Checked.Works;
        if (Has("credit balance") || Has("insufficient") && Has("credit") || Has("payment_required")) return Checked.NoCredit;
        return code switch
        {
            401 => Checked.Refused,
            403 => Checked.NotAllowed,
            400 => Has("api key") || Has("x-api-key") || Has("api_key") || Has("credentials") ? Checked.Refused : Checked.Works,
            _ => Checked.Unreachable,
        };
    }

    public static string? Words(Checked found, Service service) => found switch
    {
        Checked.Refused => $"{service.Name} doesn’t know this key. It may be cut off, or deleted. Make a new one and paste it.",
        Checked.NoCredit => $"The key is right, but there’s no credit on your {service.Name} account. Add some, then check again.",
        Checked.NotAllowed => "This key isn’t allowed to do what Eevee needs. Make one with the usual permissions.",
        Checked.Unreachable => $"{service.Name} couldn’t be reached. Check your connection, then try again.",
        _ => null,
    };
}
