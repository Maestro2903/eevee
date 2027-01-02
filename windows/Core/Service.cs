using System.Text.RegularExpressions;

namespace Eevee;

public sealed partial record Service(string Id, string Name, string About, string Steps, string Page, string? Billing, string Address, string Usual)
{
    private const string Token = "https://dash.cloudflare.com/profile/api-tokens?permissionGroupKeys=%5B%7B%22key%22%3A%22workers_scripts%22%2C%22type%22%3A%22edit%22%7D%2C%7B%22key%22%3A%22account_settings%22%2C%22type%22%3A%22read%22%7D%5D&accountId=*&zoneId=all&name=Eevee";

    public static readonly Service Claude = new("claude", "Claude", "Eevee was made for it, and only Claude can click and type in your apps.", "Sign in, choose Create Key, and copy it. Add a few dollars of credit under Billing, or it can’t answer.", "https://platform.claude.com/settings/keys", "https://platform.claude.com/settings/billing", "https://api.anthropic.com/v1", "claude-haiku-5-5");
    public static readonly Service OpenRouter = new("openrouter", "OpenRouter", "One account for Claude, GPT, Gemini and hundreds more. Some are free.", "Sign in, choose Create Key, and copy it. Add a little credit there, unless you choose a free model.", "https://openrouter.ai/settings/keys", "https://openrouter.ai/settings/credits", "https://openrouter.ai/api/v1", "anthropic/claude-haiku-5.5");
    public static readonly Service ChatGPT = new("chatgpt", "ChatGPT plan", "Uses the ChatGPT plan you already pay for. This is new at OpenAI and may change.", "Sign in and allow Eevee to use your plan. You can set a limit, or stop it, in ChatGPT’s own settings.", "https://chatgpt.com/settings/usage", "https://chatgpt.com/settings/usage", "https://api.openai.com/v1", "gpt-6.2-sol");
    public static readonly Service OpenAI = new("openai", "OpenAI", "GPT models, paid by use.", "Sign in, choose Create new secret key, and copy it. It needs credit of its own. A ChatGPT plan doesn’t pay for it.", "https://platform.openai.com/api-keys", "https://platform.openai.com/settings/organization/billing", "https://api.openai.com/v1", "gpt-6-luna");
    public static readonly Service Gemini = new("gemini", "Gemini", "Google’s models. There’s a free tier with limits.", "Sign in with Google, choose Create API key, and copy it.", "https://aistudio.google.com/apikey", "https://aistudio.google.com/billing", "https://generativelanguage.googleapis.com/v1beta/openai", "gemini-3.5-flash-lite");
    public static readonly Service Nvidia = new("nvidia", "NVIDIA", "Open models, free to try. It can’t search the web.", "Sign up, choose Generate API Key, and copy it.", "https://build.nvidia.com/settings/api-keys", null, "https://integrate.api.nvidia.com/v1", "nvidia/nemotron-3.5-super-vl-120b-a12b");
    public static readonly Service Groq = new("groq", "Groq", "Open models, very fast. It can’t see pictures or your screen, and its free plan is too small for Eevee.", "Sign up, choose Create API Key, and copy it.", "https://console.groq.com/keys", "https://console.groq.com/settings/billing", "https://api.groq.com/openai/v1", "openai/gpt-oss-120b");
    public static readonly Service OpenCode = new("opencode", "OpenCode", "GPT, Claude, Gemini and open models on one bill, paid by use. It can’t search the web.", "Sign in, add credit under Billing, then create an API key and copy it.", "https://opencode.ai/console", "https://opencode.ai/console", "https://opencode.ai/inference/openai/v1", "claude-haiku-5-5");
    public static readonly Service Own = new("own", "Your own address", "Ollama, LM Studio, or any service that speaks OpenAI’s format. It can’t search the web.", "Start the server first, then put its address here. For Ollama that’s http://localhost:11434/v1.", "https://docs.ollama.com/api/openai-compatibility", null, "", "");
    public static readonly Service Deepgram = new("deepgram", "Deepgram", "Hears you, and gives Eevee its voice.", "Sign up, choose Create a New API Key, and copy it. New accounts come with free credit.", "https://console.deepgram.com/project/default/keys", "https://console.deepgram.com/project/default/billing", "", "");
    public static readonly Service ElevenLabs = new("elevenlabs", "ElevenLabs", "Hears you, and speaks in any voice from your ElevenLabs account.", "Sign up, choose Create Key, and copy it. Allow Text to Speech, Speech to Text and reading Voices.", "https://elevenlabs.io/app/settings/api-keys", "https://elevenlabs.io/app/subscription", "", "");
    public static readonly Service ThisPC = new("mac", "This PC", "Hears you in English and speaks without a key. Free, and the sound never leaves your PC.", "", "https://support.microsoft.com/windows", null, "", "");
    public static readonly Service Cloudflare = new("cloudflare", "Cloudflare", "Keeps your keys, locked, and joins your phone to this PC. Free.", "Everything is filled in already. Choose Continue to summary, then Create Token, and copy it.", Token, null, "", "");

    public static readonly IReadOnlyList<Service> Minds = [Claude, OpenRouter, ChatGPT, OpenAI, Gemini, Nvidia, Groq, OpenCode, Own];
    public static readonly IReadOnlyList<Service> Speakers = [Deepgram, ElevenLabs, ThisPC];
    public static IEnumerable<Service> All => [.. Minds, .. Speakers, Cloudflare];

    public bool TakesKey => this != ThisPC && this != ChatGPT;
    public bool Thinks => Minds.Contains(this);
    public bool Speaks => Speakers.Contains(this);
    public static Service? Of(string id) => All.FirstOrDefault(s => s.Id == id);
    public bool Equals(Service? other) => other?.Id == Id;
    public override int GetHashCode() => Id.GetHashCode();

    [GeneratedRegex("^sk_[0-9a-f]{40,64}$")] private static partial Regex Eleven { get; }
    [GeneratedRegex("^[0-9a-f]{40}$")] private static partial Regex Deep { get; }
    [GeneratedRegex(@"^((127|10)(\.\d{1,3}){3}|192\.168(\.\d{1,3}){2}|172\.(1[6-9]|2\d|3[01])(\.\d{1,3}){2})$")] private static partial Regex Near { get; }

    public static Service? Whose(string key)
    {
        bool Begins(string with) => key.StartsWith(with, StringComparison.Ordinal);
        if (Begins("sk-ant-")) return Claude;
        if (Begins("sk-or-")) return OpenRouter;
        if (Eleven.IsMatch(key)) return ElevenLabs;
        if (Begins("sk-")) return OpenAI;
        if (Begins("AIza")) return Gemini;
        if (Begins("nvapi-")) return Nvidia;
        if (Begins("gsk_")) return Groq;
        if (Begins("cfut_") || Begins("cfat_")) return Cloudflare;
        return Deep.IsMatch(key) ? Deepgram : null;
    }

    public static string? Mistake(string key, Service meant)
    {
        if (key.Length == 0) return "There’s no key yet. Copy it first, then paste it here.";
        if (key.StartsWith("cfk_", StringComparison.Ordinal)) return "That’s your Global API Key, which can do anything on your account. Eevee needs a token that can’t. Use the button to make one.";
        if (key.StartsWith("sk-ant-admin", StringComparison.Ordinal)) return "That’s an admin key, which can’t talk to Claude. Make an ordinary one.";
        if (key.StartsWith("sk-ant-oat", StringComparison.Ordinal)) return "That’s from a Claude Pro or Max plan. Anthropic doesn’t let other apps use those, so make an API key with the button.";
        if (key.Any(c => char.IsWhiteSpace(c) || c > 126) || key.Length is < 20 or > 400) return "That doesn’t look like a key. Copy the whole of it, and nothing else.";
        if (Whose(key) is { } whose && whose != meant && !(meant == OpenCode && whose == OpenAI)) return $"That’s a {whose.Name} key, and this needs a {meant.Name} one.";
        return meant == Claude && Whose(key) != Claude ? "That isn’t a Claude key. Those begin with sk-ant-." : null;
    }

    public static string Hint(string key) => key.Length > 12 ? "…" + key[^4..] : "";

    public static Uri? SafeAddress(string text)
    {
        if (!Uri.TryCreate(text.Trim(), UriKind.Absolute, out var url) || url.Host.Length == 0 || url.UserInfo.Length > 0 || url.Query.Length > 0 || url.Fragment.Length > 0) return null;
        if (url.Scheme == "https") return url;
        var host = url.Host.ToLowerInvariant();
        return url.Scheme == "http" && (host is "localhost" or "[::1]" || host.EndsWith(".local", StringComparison.Ordinal) || Near.IsMatch(host)) ? url : null;
    }
}
